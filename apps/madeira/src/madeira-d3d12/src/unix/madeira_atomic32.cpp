/* iOS 16 has buffer atomics, but no Metal texture atomics. Lower scalar
 * int/uint buffer UAVs, verified integer structured UAVs and bounded R32 2D UAVs
 * to raw buffers, preserving addresses, operations and returned values.
 * Other structured layouts and 64-bit atomics retain their original path. */
#include <cstdint>
#include <cstring>
#include <cstdlib>
#include <cstdio>
#include <map>
#include <vector>
#include "llvm/Bitcode/BitcodeReader.h"
#include "llvm/Bitcode/BitcodeWriter.h"
#include "llvm/IR/Constants.h"
#include "llvm/IR/IRBuilder.h"
#include "llvm/IR/Instructions.h"
#include "llvm/IR/LLVMContext.h"
#include "llvm/IR/Metadata.h"
#include "llvm/IR/Module.h"
#include "llvm/IR/Verifier.h"
#include "llvm/Support/Error.h"
#include "llvm/Support/MemoryBuffer.h"
#include "llvm/Support/raw_ostream.h"
using namespace llvm;
namespace {
uint32_t rd32(const uint8_t *p) { uint32_t v; memcpy(&v, p, 4); return v; }
void wr32(uint8_t *p, uint32_t v) { memcpy(p, &v, 4); }
bool integer(Metadata *p, uint64_t &v) {
  auto *m = dyn_cast_or_null<ConstantAsMetadata>(p);
  auto *c = m ? dyn_cast<ConstantInt>(m->getValue()) : nullptr;
  if (!c) return false;
  v = c->getZExtValue(); return true;
}
bool value_int(Value *p, uint64_t v) {
  auto *c = dyn_cast<ConstantInt>(p); return c && c->getZExtValue() == v;
}
unsigned coordinate(CallInst *c) {
  auto *f = c->getCalledFunction();
  if (!f || c->arg_size() != 7 || !c->getType()->isIntegerTy(32)) return 0;
  if (f->getName() == "dx.op.atomicBinOp.i32" && value_int(c->getArgOperand(0), 78)) return 3;
  if (f->getName() == "dx.op.atomicCompareExchange.i32" && value_int(c->getArgOperand(0), 79)) return 2;
  return 0;
}
struct Target {
  uint32_t space, lower;
  bool texture, coherent, structured, pair;
  uint32_t stride;
  std::vector<CallInst *> handles, atomics, stores, loads;
};
// Reuses the buffer-backed image representation used by MoltenVK and the
// padded-row addressing used by SPIRV-Cross. The runtime provides a 256-byte
// immutable header: width, height, row bytes, pixel-data offset. Texture and
// buffer accesses address the same allocation, with no stale shadow copy.
// References are pinned in docs/IOS16_PORT.md (reuse audit).
struct Address { Value *offset, *valid, *wide = nullptr; };
Address address(Module &m, IRBuilder<> &ir, Value *h, Value *x, Value *y, bool texture, uint32_t stride = 4, bool pair = false) {
  auto *i32 = ir.getInt32Ty();
  if (!texture) {
    if (!y) return {ir.CreateShl(x, 2), ir.CreateICmpULT(x, ir.getInt32(0x40000000))};
    Value *offset = ir.CreateAdd(ir.CreateMul(ir.CreateZExt(x,ir.getInt64Ty()),ir.getInt64(stride)),
                                ir.CreateZExt(y,ir.getInt64Ty()));
    Value *valid = ir.CreateAnd(ir.CreateICmpULE(y,ir.getInt32(stride - 4)),
                               ir.CreateICmpULE(offset,ir.getInt64(0xfffffffc)));
    return {ir.CreateTrunc(offset,i32),valid};
  }
  auto *ret = StructType::getTypeByName(m.getContext(), "dx.types.ResRet.i32");
  if (!ret) ret = StructType::create(m.getContext(), {i32,i32,i32,i32,i32}, "dx.types.ResRet.i32");
  auto load = m.getOrInsertFunction("dx.op.rawBufferLoad.i32", FunctionType::get(ret,
      {i32,h->getType(),i32,i32,ir.getInt8Ty(),i32}, false));
  auto *header = ir.CreateCall(load, {ir.getInt32(139),h,ir.getInt32(0),UndefValue::get(i32),ir.getInt8(15),ir.getInt32(4)});
  Value *width = ir.CreateExtractValue(header,0), *height = ir.CreateExtractValue(header,1);
  Value *pitch = ir.CreateExtractValue(header,2), *base = ir.CreateExtractValue(header,3);
  // Coherent RG views have a 256-byte header. Its last word is the
  // physical texel size, unlike the scalar path where it is the data offset.
  Value *wide = pair ? ir.CreateICmpEQ(base,ir.getInt32(8)) : nullptr;
  Value *step = pair ? ir.CreateZExt(base,ir.getInt64Ty()) : (Value*)ir.getInt64(4);
  if (pair) base=ir.getInt32(256);
  Value *offset = ir.CreateAdd(ir.CreateZExt(base,ir.getInt64Ty()),
      ir.CreateAdd(ir.CreateMul(ir.CreateZExt(y,ir.getInt64Ty()),ir.CreateZExt(pitch,ir.getInt64Ty())),
                   ir.CreateMul(ir.CreateZExt(x,ir.getInt64Ty()),step)));
  Value *valid = ir.CreateAnd(ir.CreateICmpULT(x,width),ir.CreateICmpULT(y,height));
  valid = ir.CreateAnd(valid,ir.CreateICmpULE(offset,ir.getInt64(0xfffffffc)));
  return {ir.CreateTrunc(offset,i32),valid,wide};
}
int lower(Module &m, std::map<uint32_t, Target> &targets, unsigned &count) {
  // Texture backing requirements are enforced by the compute dispatcher.
  // Other stages must retain the converter path until they have equivalent
  // resource validation rather than consuming the compute-only fallback.
  auto *model = m.getNamedMetadata("dx.shaderModel");
  auto *stage = model && model->getNumOperands() == 1 && model->getOperand(0)->getNumOperands() ?
      dyn_cast<MDString>(model->getOperand(0)->getOperand(0).get()) : nullptr;
  bool compute = stage && stage->getString() == "cs";
  auto *resources = m.getNamedMetadata("dx.resources");
  if (!resources || resources->getNumOperands() != 1) return 0;
  auto *top = dyn_cast<MDTuple>(resources->getOperand(0));
  if (!top || top->getNumOperands() != 4) return 0;
  auto *uavs = dyn_cast_or_null<MDTuple>(top->getOperand(1).get());
  if (!uavs) return 0;
  for (const auto &operand : uavs->operands()) {
    auto *u = dyn_cast_or_null<MDTuple>(operand.get());
    if (!u || u->getNumOperands() != 11) return 0;
    uint64_t id, shape, space, lo, n, coherent, counter, rov;
    if (!integer(u->getOperand(0), id) || !integer(u->getOperand(6), shape) || (shape != 10 && shape != 2 && shape != 12) ||
        !integer(u->getOperand(3), space) || !integer(u->getOperand(4), lo) ||
        !integer(u->getOperand(5), n) || n != 1 ||
        !integer(u->getOperand(7), coherent) ||
        !integer(u->getOperand(8), counter) || counter ||
        !integer(u->getOperand(9), rov) || rov) continue;
    auto *properties = dyn_cast_or_null<MDTuple>(u->getOperand(10).get());
    uint64_t tag, component;
    if (!properties || properties->getNumOperands() != 2 ||
        !integer(properties->getOperand(0), tag) ||
        !integer(properties->getOperand(1), component)) continue;
    // Accept only layouts whose scalar member offsets are known exactly:
    // one 32-bit integer or an unpacked struct of three 32-bit integers.
    // Other layouts retain their original path.
    bool pair = shape == 2 && coherent && tag == 0 && component == 9;
    if (!pair && (shape == 12 ? (tag != 1 || (component != 4 && component != 12)) :
                     (tag != 0 || (component != 4 && component != 5)))) continue;
    auto *mdtype = dyn_cast_or_null<ConstantAsMetadata>(u->getOperand(1).get());
    auto *pointer = mdtype ? dyn_cast<PointerType>(mdtype->getValue()->getType()) : nullptr;
    auto *element = pointer && !pointer->isOpaque() ? dyn_cast<StructType>(pointer->getNonOpaquePointerElementType()) : nullptr;
    if (!element || element->getNumElements() != 1) continue;
    bool scalar = element->getElementType(0)->isIntegerTy(32);
    auto *members = dyn_cast<StructType>(element->getElementType(0));
    bool three_ints = members && !members->isOpaque() && !members->isPacked() &&
        members->getNumElements() == 3 && members->getElementType(0)->isIntegerTy(32) &&
        members->getElementType(1)->isIntegerTy(32) && members->getElementType(2)->isIntegerTy(32);
    auto *v = dyn_cast<FixedVectorType>(element->getElementType(0));
    if (pair ? !(v && v->getNumElements()==2 && v->getElementType()->isFloatTy()) :
        shape == 12 ? !(component == 4 ? scalar : three_ints) : !scalar) continue;
    if (shape == 2 && (!compute || space != 0 || lo >= 32)) continue; // bounded compute validation mask
    targets.emplace((uint32_t)id, Target{(uint32_t)space, (uint32_t)lo, shape == 2, coherent != 0, shape == 12, pair,
        shape == 12 ? (uint32_t)component : 4u, {}, {}, {}, {}});
  }
  for (Function &f : m) for (BasicBlock &b : f) for (Instruction &i : b) {
    auto *c = dyn_cast<CallInst>(&i); auto *fn = c ? c->getCalledFunction() : nullptr;
    if (!fn || fn->getName() != "dx.op.createHandle" || c->arg_size() != 5 ||
        !value_int(c->getArgOperand(0), 57) || !value_int(c->getArgOperand(1), 1)) continue;
    auto *id = dyn_cast<ConstantInt>(c->getArgOperand(2));
    auto it = id ? targets.find((uint32_t)id->getZExtValue()) : targets.end();
    if (it != targets.end()) it->second.handles.push_back(c);
  }
  for (auto it = targets.begin(); it != targets.end();) {
    bool safe = !it->second.handles.empty();
    for (CallInst *h : it->second.handles) for (User *u : h->users()) {
      auto *a = dyn_cast<CallInst>(u); unsigned at = a ? coordinate(a) : 0;
      bool pair = it->second.pair;
      bool texture = it->second.texture;
      bool structured = it->second.structured;
      auto member_offset = [&](Value *v) {
        auto *offset = dyn_cast<ConstantInt>(v);
        return offset && offset->getType()->isIntegerTy(32) &&
            offset->getZExtValue() <= it->second.stride - 4 && !(offset->getZExtValue() & 3);
      };
      bool load = a && a->arg_size() >= 2 && a->getCalledFunction() && a->getArgOperand(1) == h &&
          ((!texture && a->getCalledFunction()->getName() == "dx.op.bufferLoad.i32" && a->arg_size() == 4 &&
            value_int(a->getArgOperand(0),68) &&
            (structured ? member_offset(a->getArgOperand(3)) : isa<UndefValue>(a->getArgOperand(3)))) ||
           (texture && a->getCalledFunction()->getName() == (pair ? "dx.op.textureLoad.f32" : "dx.op.textureLoad.i32") && a->arg_size() == 9 &&
            value_int(a->getArgOperand(0),66) && (isa<UndefValue>(a->getArgOperand(2)) || value_int(a->getArgOperand(2),0)) &&
            isa<UndefValue>(a->getArgOperand(5)) &&
            (isa<UndefValue>(a->getArgOperand(6)) || value_int(a->getArgOperand(6),0)) &&
            (isa<UndefValue>(a->getArgOperand(7)) || value_int(a->getArgOperand(7),0)) &&
            (isa<UndefValue>(a->getArgOperand(8)) || value_int(a->getArgOperand(8),0))));
      if (load) {
        // A scalar typed load only promises x. Raw loads may expose adjacent
        // words, so accept only consumers of x, not replicated y/z/w or status.
        bool scalar = true;
        for (User *use : a->users()) {
          auto *extract = dyn_cast<ExtractValueInst>(use);
          if (!extract || extract->getNumIndices() != 1 || *extract->idx_begin() > (pair ? 1u : 0u) ||
              (pair ? !extract->getType()->isFloatTy() : !extract->getType()->isIntegerTy(32))) { scalar = false; break; }
        }
        if (scalar) { it->second.loads.push_back(a); continue; }
      }
      if (a && a->arg_size() >= 2 && a->getCalledFunction() && a->getArgOperand(1) == h &&
          ((!texture && a->getCalledFunction()->getName() == "dx.op.bufferStore.i32" && a->arg_size() == 9 &&
            value_int(a->getArgOperand(0),69) &&
            (structured ? member_offset(a->getArgOperand(3)) : isa<UndefValue>(a->getArgOperand(3)))) ||
           (texture && a->getCalledFunction()->getName() == (pair ? "dx.op.textureStore.f32" : "dx.op.textureStore.i32") && a->arg_size() == 10 &&
            value_int(a->getArgOperand(0),67) && isa<UndefValue>(a->getArgOperand(4))))) {
        unsigned value = texture ? 5 : 4;
        auto *mask = dyn_cast<ConstantInt>(a->getArgOperand(texture ? 9 : 8));
        if (mask && (mask->getZExtValue() & 1) && mask->getZExtValue() <= 15 &&
            (!structured || it->second.stride == 4 || mask->getZExtValue() == 1) &&
            (pair ? ((mask->getZExtValue()&3)==3 && a->getArgOperand(value)->getType()->isFloatTy() &&
                     a->getArgOperand(value+1)->getType()->isFloatTy()) :
                    a->getArgOperand(value)->getType()->isIntegerTy(32))) {
          it->second.stores.push_back(a); continue;
        }
      }
      if (pair || !at || a->getArgOperand(1) != h || !a->getArgOperand(at)->getType()->isIntegerTy(32) ||
          (texture ? !a->getArgOperand(at + 1)->getType()->isIntegerTy(32) :
           structured ? !member_offset(a->getArgOperand(at + 1)) : !isa<UndefValue>(a->getArgOperand(at + 1))) ||
          !isa<UndefValue>(a->getArgOperand(at + 2))) {
        safe = false; break;
      }
      it->second.atomics.push_back(a);
    }
    // Coherent scalar accesses need the shared-buffer path even without
    // atomics. Preserve coherent metadata and barriers; other atomic-free
    // resources retain their original representation.
    bool coherent_texture_access = it->second.coherent &&
        (!it->second.loads.empty() || !it->second.stores.empty());
    if (!safe || (it->second.atomics.empty() && !coherent_texture_access)) it = targets.erase(it); else ++it;
  }
  if (targets.empty()) return 0;
  auto &ctx = m.getContext(); auto *i32 = Type::getInt32Ty(ctx);
  // Preserve the original workgroup barriers and globallycoherent bit.
  // Read/write the exact RG16F or RG32F representation, including rounding.
  for (auto &t : targets) if (t.second.pair) {
    for (bool write : {false,true}) for (CallInst *a : write ? t.second.stores : t.second.loads) {
      IRBuilder<> ir(a);
      auto *h = a->getArgOperand(1);
      unsigned xy = write ? 2 : 3;
      auto pos = address(m,ir,h,a->getArgOperand(xy),a->getArgOperand(xy+1),true,4,true);
      BasicBlock *source = a->getParent();
      BasicBlock *join = source->splitBasicBlock(a,"rg.end");
      source->getTerminator()->eraseFromParent();
      auto *op = BasicBlock::Create(ctx,"rg.valid",source->getParent(),join);
      IRBuilder<>(source).CreateCondBr(pos.valid,op,join);
      ir.SetInsertPoint(op);
      auto *fp = ir.getFloatTy();
      auto *ud = UndefValue::get(i32);
      auto *off2 = ir.CreateAdd(pos.offset,ir.getInt32(4));
      if (write) {
        auto half = m.getOrInsertFunction("dx.op.legacyF32ToF16", FunctionType::get(i32,{i32,fp},false));
        auto store = m.getOrInsertFunction("dx.op.bufferStore.i32",FunctionType::get(ir.getVoidTy(),
          {i32,h->getType(),i32,i32,i32,i32,i32,i32,ir.getInt8Ty()},false));
        auto *x = a->getArgOperand(5), *y = a->getArgOperand(6);
        auto *packed = ir.CreateOr(ir.CreateAnd(ir.CreateCall(half,{ir.getInt32(130),x}),ir.getInt32(65535)),
            ir.CreateShl(ir.CreateCall(half,{ir.getInt32(130),y}),16));
        auto *lo = ir.CreateSelect(pos.wide,ir.CreateBitCast(x,i32),packed);
        ir.CreateCall(store,{ir.getInt32(69),h,pos.offset,ud,lo,ud,ud,ud,ir.getInt8(1)});
        auto *hi = BasicBlock::Create(ctx,"rg.y",source->getParent(),join);
        ir.CreateCondBr(pos.wide,hi,join); ir.SetInsertPoint(hi);
        ir.CreateCall(store,{ir.getInt32(69),h,off2,ud,ir.CreateBitCast(y,i32),ud,ud,ud,ir.getInt8(1)});
        ir.CreateBr(join);
      } else {
        auto half = m.getOrInsertFunction("dx.op.legacyF16ToF32", FunctionType::get(fp,{i32,i32},false));
        auto *rr = StructType::getTypeByName(ctx,"dx.types.ResRet.i32");
        auto load = m.getOrInsertFunction("dx.op.rawBufferLoad.i32",FunctionType::get(rr,
          {i32,h->getType(),i32,i32,ir.getInt8Ty(),i32},false));
        auto word = [&](Value *off){return ir.CreateExtractValue(ir.CreateCall(load,
          {ir.getInt32(139),h,off,ud,ir.getInt8(1),ir.getInt32(4)}),0);};
        auto *lo = word(pos.offset), *hi = word(ir.CreateSelect(pos.wide,off2,pos.offset));
        Value *v[2];
        v[0]=ir.CreateSelect(pos.wide,ir.CreateBitCast(lo,fp),ir.CreateCall(half,{ir.getInt32(131),ir.CreateAnd(lo,ir.getInt32(65535))}));
        v[1]=ir.CreateSelect(pos.wide,ir.CreateBitCast(hi,fp),ir.CreateCall(half,{ir.getInt32(131),ir.CreateLShr(lo,16)}));
        ir.CreateBr(join);
        for(unsigned lane=0;lane<2;lane++) {
          auto *p=PHINode::Create(fp,2,"rg.component",&*join->getFirstInsertionPt());
          p->addIncoming(v[lane],op);p->addIncoming(ConstantFP::get(fp,0.0),source);v[lane]=p;
        }
        while(!a->use_empty()){
          auto *x=cast<ExtractValueInst>(*a->user_begin());
          x->replaceAllUsesWith(v[*x->idx_begin()]);x->eraseFromParent();
        }
      }
      a->eraseFromParent();
    }
    t.second.loads.clear();t.second.stores.clear();
  }
  for (auto &t : targets) for (CallInst *a : t.second.loads) {
    IRBuilder<> ir(a);
    auto pos = address(m,ir,a->getArgOperand(1),a->getArgOperand(t.second.texture ? 3 : 2),
        t.second.texture ? a->getArgOperand(4) : t.second.structured ? a->getArgOperand(3) : nullptr,
        t.second.texture,t.second.stride);
    Value *scaled = pos.offset, *valid = pos.valid;
    auto raw_load = m.getOrInsertFunction("dx.op.rawBufferLoad.i32", FunctionType::get(a->getType(),
        {i32, a->getArgOperand(1)->getType(), i32, i32, ir.getInt8Ty(), i32}, false));
    auto *loaded = ir.CreateCall(raw_load, {ir.getInt32(139), a->getArgOperand(1), scaled,
        UndefValue::get(i32), ir.getInt8(1), ir.getInt32(4)});
    BasicBlock *source = loaded->getParent();
    BasicBlock *execute = source->splitBasicBlock(loaded, "load.valid");
    BasicBlock *continuation = execute->splitBasicBlock(a, "load.continue");
    source->getTerminator()->eraseFromParent();
    IRBuilder<>(source).CreateCondBr(valid, execute, continuation);
    auto *result = PHINode::Create(a->getType(), 2, "load.result", &*continuation->getFirstInsertionPt());
    result->addIncoming(loaded, execute); result->addIncoming(Constant::getNullValue(a->getType()), source);
    a->replaceAllUsesWith(result); a->eraseFromParent();
  }
  for (auto &t : targets) for (CallInst *a : t.second.atomics) {
    unsigned at = coordinate(a); IRBuilder<> ir(a); Value *index = a->getArgOperand(at);
    /* Skip indices that cannot fit in a raw byte offset, returning zero as a
     * typed out-of-range atomic does. A sentinel offset could itself wrap
     * inside a bounds check. Normal offsets retain the converter's checks. */
    auto pos = address(m,ir,a->getArgOperand(1),index,
        (t.second.texture || t.second.structured) ? a->getArgOperand(at+1) : nullptr,t.second.texture,t.second.stride);
    Value *scaled = pos.offset, *valid = pos.valid;
    a->setArgOperand(at, scaled);
    a->setArgOperand(at+1,UndefValue::get(i32));
    BasicBlock *source = a->getParent();
    BasicBlock *execute = source->splitBasicBlock(a, "atomic.valid");
    BasicBlock *continuation = execute->splitBasicBlock(a->getNextNode(), "atomic.continue");
    source->getTerminator()->eraseFromParent();
    IRBuilder<>(source).CreateCondBr(valid, execute, continuation);
    auto *result = PHINode::Create(i32, 2, "atomic.result", &*continuation->getFirstInsertionPt());
    a->replaceAllUsesWith(result);
    result->addIncoming(a, execute); result->addIncoming(ConstantInt::get(i32, 0), source);
    ++count;
  }
  for (auto &t : targets) for (CallInst *a : t.second.stores) {
    IRBuilder<> ir(a); Value *index = a->getArgOperand(2);
    auto pos = address(m,ir,a->getArgOperand(1),index,
        (t.second.texture || t.second.structured) ? a->getArgOperand(3) : nullptr,t.second.texture,t.second.stride);
    Value *scaled = pos.offset, *valid = pos.valid;
    if (t.second.texture) {
      auto store = m.getOrInsertFunction("dx.op.bufferStore.i32",FunctionType::get(ir.getVoidTy(),
          {i32,a->getArgOperand(1)->getType(),i32,i32,i32,i32,i32,i32,ir.getInt8Ty()},false));
      auto *replacement = ir.CreateCall(store,{ir.getInt32(69),a->getArgOperand(1),index,UndefValue::get(i32),
          a->getArgOperand(5),UndefValue::get(i32),UndefValue::get(i32),UndefValue::get(i32),ir.getInt8(1)});
      a->eraseFromParent(); a = replacement;
    }
    a->setArgOperand(2, scaled);
    if (t.second.structured) a->setArgOperand(3, UndefValue::get(i32));
    // Scalar typed stores use only x; raw stores interpret all mask bits.
    a->setArgOperand(8, ir.getInt8(1));
    for (unsigned i = 5; i < 8; ++i) a->setArgOperand(i, UndefValue::get(i32));
    BasicBlock *source = a->getParent();
    BasicBlock *execute = source->splitBasicBlock(a, "store.valid");
    BasicBlock *continuation = execute->splitBasicBlock(a->getNextNode(), "store.continue");
    source->getTerminator()->eraseFromParent();
    IRBuilder<>(source).CreateCondBr(valid, execute, continuation);
  }
  auto *raw = StructType::getTypeByName(ctx, "class.RWByteAddressBuffer");
  if (!raw) raw = StructType::create(ctx, {i32}, "class.RWByteAddressBuffer");
  std::vector<Metadata *> entries;
  for (const auto &operand : uavs->operands()) {
    auto *u = cast<MDTuple>(operand.get()); uint64_t id = 0; integer(u->getOperand(0), id);
    std::vector<Metadata *> fields(u->op_begin(), u->op_end());
    if (targets.count((uint32_t)id)) {
      fields[1] = ConstantAsMetadata::get(UndefValue::get(PointerType::get(raw, 0)));
      fields[6] = ConstantAsMetadata::get(ConstantInt::get(i32, 11));
      fields[10] = nullptr;
    }
    entries.push_back(MDTuple::get(ctx, fields));
  }
  std::vector<Metadata *> fields(top->op_begin(), top->op_end());
  fields[1] = MDTuple::get(ctx, entries); auto *replacement = MDTuple::get(ctx, fields);
  resources->setOperand(0, replacement);
  if (auto *eps = m.getNamedMetadata("dx.entryPoints"))
    for (unsigned i = 0; i < eps->getNumOperands(); ++i) {
      auto *ep = eps->getOperand(i); if (ep->getNumOperands() < 4) return -1;
      std::vector<Metadata *> e(ep->op_begin(), ep->op_end()); e[3] = replacement;
      eps->setOperand(i, MDTuple::get(ctx, e));
    }
  return verifyModule(m, &errs()) ? -1 : 1;
}
}

extern "C" int madeira_atomic32_rewrite(const void *input, size_t len, void **out,
    size_t *out_len, char *note, size_t note_cap, uint32_t *texture_mask, uint32_t *pair_mask) {
  if (pair_mask) *pair_mask = 0;
  if (texture_mask) *texture_mask = 0;
  *out = nullptr; *out_len = 0; if (note_cap) note[0] = 0;
  const auto *d = (const uint8_t *)input;
  if (len < 32 || memcmp(d, "DXBC", 4)) return 0;
  uint32_t np = rd32(d + 28); if (np > 128 || 32ull + 4ull * np > len) return -1;
  const uint8_t *dxil = nullptr; uint32_t dxil_size = 0;
  for (uint32_t i = 0; i < np; ++i) {
    uint32_t o = rd32(d + 32 + 4 * i);
    if (o > len - 8) return -1;
    uint32_t n = rd32(d + o + 4); if (n > len - o - 8) return -1;
    if (!memcmp(d + o, "DXIL", 4)) { dxil = d + o + 8; dxil_size = n; }
  }
  if (!dxil || dxil_size < 24) return 0;
  uint32_t off = rd32(dxil + 16), size = rd32(dxil + 20);
  if (8ull + off + size > dxil_size) return -1;
  LLVMContext ctx; ctx.setOpaquePointers(false);
  auto buffer = MemoryBuffer::getMemBuffer(StringRef((const char *)dxil + 8 + off, size), "dxil", false);
  auto module = parseBitcodeFile(buffer->getMemBufferRef(), ctx);
  if (!module) { consumeError(module.takeError()); return -1; }
  std::map<uint32_t, Target> targets; unsigned count = 0;
  int changed = lower(**module, targets, count); if (changed <= 0) return changed;
  uint32_t mask = 0; for (auto &t : targets) if (t.second.texture) mask |= 1u << t.second.lower;
  if (texture_mask) *texture_mask = mask;
  if (pair_mask) for (auto &t : targets)
    if (t.second.pair) *pair_mask |= 1u << t.second.lower;
  SmallVector<char, 0> bitcode; { raw_svector_ostream s(bitcode); WriteBitcodeToFile(**module, s); }
  while (bitcode.size() & 3) bitcode.push_back(0);
  std::vector<std::pair<uint32_t, std::vector<uint8_t>>> parts;
  for (uint32_t i = 0; i < np; ++i) {
    uint32_t o = rd32(d + 32 + 4 * i), n = rd32(d + o + 4), tag = rd32(d + o);
    if (!memcmp(d + o, "HASH", 4) || !memcmp(d + o, "ILDB", 4) || !memcmp(d + o, "STAT", 4)) continue;
    std::vector<uint8_t> p(d + o + 8, d + o + 8 + n);
    if (!memcmp(d + o, "DXIL", 4)) {
      p.resize(24 + bitcode.size()); memcpy(p.data(), dxil, 16);
      wr32(p.data() + 4, (uint32_t)(p.size() / 4)); wr32(p.data() + 16, 16);
      wr32(p.data() + 20, (uint32_t)bitcode.size()); memcpy(p.data() + 24, bitcode.data(), bitcode.size());
    } else if (!memcmp(d + o, "PSV0", 4) && n >= 4) {
      size_t at = 4ull + rd32(p.data());
      if (at + 8 <= p.size()) {
        uint32_t entries = rd32(p.data() + at), stride = rd32(p.data() + at + 4);
        if (stride >= 16 && at + 8ull + (uint64_t)entries * stride <= p.size())
          for (uint32_t j = 0; j < entries; ++j) {
            auto *r = p.data() + at + 8 + (size_t)j * stride;
            for (auto &t : targets)
              if ((rd32(r) == 6 || (rd32(r) == 8 && t.second.structured)) &&
                  rd32(r + 4) == t.second.space && rd32(r + 8) == t.second.lower) {
                wr32(r, 7); if (stride >= 24) wr32(r + 16, 11);
              }
          }
      }
    }
    parts.push_back({tag, std::move(p)});
  }
  size_t total = 32 + 4 * parts.size(); for (auto &p : parts) total += 8 + p.second.size();
  if (total > UINT32_MAX) return -1;
  auto *result = (uint8_t *)malloc(total); if (!result) return -1;
  memcpy(result, d, 24); memset(result + 4, 0, 16);
  wr32(result + 24, (uint32_t)total); wr32(result + 28, (uint32_t)parts.size());
  size_t at = 32 + 4 * parts.size();
  for (unsigned i = 0; i < parts.size(); ++i) {
    wr32(result + 32 + 4 * i, (uint32_t)at); wr32(result + at, parts[i].first);
    wr32(result + at + 4, (uint32_t)parts[i].second.size());
    memcpy(result + at + 8, parts[i].second.data(), parts[i].second.size()); at += 8 + parts[i].second.size();
  }
  *out = result; *out_len = total;
  unsigned stores = 0, loads = 0;
  for (auto &t : targets) { stores += t.second.stores.size(); loads += t.second.loads.size(); }
  if (note_cap) snprintf(note, note_cap, "lowered %u scalar typed-buffer atomic(s), %u load(s) and %u store(s) across %u UAV(s)", count, loads, stores, (unsigned)targets.size());
  return 1;
}

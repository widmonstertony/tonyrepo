/* Fold a strictly verified, resource-free triangle passthrough GS into its
 * VS output signature. The sole allowed semantic change is a scalar uint
 * varying becoming SV_RenderTargetArrayIndex. No geometry is discarded. */
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <map>
#include <set>
#include <vector>
#include "llvm/Bitcode/BitcodeReader.h"
#include "llvm/Bitcode/BitcodeWriter.h"
#include "llvm/IR/Constants.h"
#include "llvm/IR/Instructions.h"
#include "llvm/IR/Module.h"
#include "llvm/IR/Verifier.h"
#include "llvm/Support/MemoryBuffer.h"
#include "llvm/Support/raw_ostream.h"
using namespace llvm;
namespace {
uint32_t r32(const void *p) { uint32_t v; memcpy(&v,p,4); return v; }
void w32(void *p,uint32_t v) { memcpy(p,&v,4); }
struct Part { uint32_t tag; std::vector<uint8_t> bytes; };
bool parts(const void *data,size_t size,std::vector<Part> &out) {
  auto *p=(const uint8_t *)data;
  if (!p || size<32 || size>(1u<<20) || memcmp(p,"DXBC",4) || r32(p+24)!=size) return false;
  uint32_t n=r32(p+28); if(n>32 || n>(size-32)/4) return false;
  std::vector<std::pair<size_t,size_t>> spans;
  for(uint32_t i=0;i<n;++i) {
    size_t o=r32(p+32+4*i); if(o<32+4*n || o>size-8) return false;
    size_t z=r32(p+o+4); if(z>size-o-8) return false;
    for(auto x:spans) if(o<x.second && o+8+z>x.first) return false;
    spans.emplace_back(o,o+8+z);
    for(auto &x:out) if(x.tag==r32(p+o)) return false;
    out.push_back({r32(p+o),{p+o+8,p+o+8+z}});
  } return true;
}
std::vector<uint8_t> *part(std::vector<Part> &p,const char *name) {
  for(auto &x:p) if(x.tag==r32(name)) return &x.bytes; return nullptr;
}
std::unique_ptr<Module> module(std::vector<Part>&p,LLVMContext&c) {
  auto *v=part(p,"DXIL"); if(!v || v->size()<24) return nullptr;
  size_t start=8+(size_t)r32(v->data()+16),len=r32(v->data()+20);
  if(start>v->size() || len>v->size()-start) return nullptr;
  auto m=parseBitcodeFile(MemoryBufferRef(StringRef((char*)v->data()+start,len),"geometry"),c);
  if(!m) { consumeError(m.takeError()); return nullptr; } return std::move(*m);
}
bool integer(Metadata *m,unsigned &v) {
  auto *a=dyn_cast_or_null<ConstantAsMetadata>(m); auto *i=a?dyn_cast<ConstantInt>(a->getValue()):nullptr;
  if(!i || i->getValue().getActiveBits()>32) return false; v=(unsigned)i->getZExtValue(); return true;
}
bool number(Value *v,unsigned &n) {
  auto *i=dyn_cast<ConstantInt>(v); if(!i || i->getValue().getActiveBits()>32) return false;
  n=(unsigned)i->getZExtValue(); return true;
}
MDNode *entry(Module &m,const char *kind) {
  auto *sm=m.getNamedMetadata("dx.shaderModel"),*ep=m.getNamedMetadata("dx.entryPoints");
  if(!sm || sm->getNumOperands()!=1 || !ep || ep->getNumOperands()!=1) return nullptr;
  auto *s=dyn_cast_or_null<MDString>(sm->getOperand(0)->getOperand(0));
  if(!s || s->getString()!=kind || ep->getOperand(0)->getNumOperands()!=5) return nullptr;
  return ep->getOperand(0);
}
MDNode *signature(MDNode *ep,unsigned index) {
  auto *s=dyn_cast_or_null<MDNode>(ep->getOperand(2));
  return s && s->getNumOperands()==3 ? dyn_cast_or_null<MDNode>(s->getOperand(index)) : nullptr;
}
bool same(Metadata *a,Metadata *b) {
  if(a==b) return true;
  auto *x=dyn_cast_or_null<MDNode>(a),*y=dyn_cast_or_null<MDNode>(b);
  if(!x || !y || x->getNumOperands()!=y->getNumOperands()) return false;
  for(unsigned i=0;i<x->getNumOperands();++i) if(!same(x->getOperand(i),y->getOperand(i))) return false;
  return true;
}
bool psv(std::vector<uint8_t>&p,unsigned id) {
  if(p.size()<44) return false;
  uint32_t runtime=r32(p.data()); if(runtime!=36 || p[28]!=1 || p[29] || id>=p[33]) return false;
  size_t o=4+runtime; uint32_t resources=r32(p.data()+o);o+=4;
  if(resources) { if(o+4>p.size()) return false; uint32_t stride=r32(p.data()+o);o+=4;
    if(stride<16 || resources>(p.size()-o)/stride) return false; o+=(size_t)resources*stride; }
  if(o+4>p.size()) return false; uint32_t strings=r32(p.data()+o);o+=4;
  if(strings>p.size()-o) return false; o+=strings;
  if(o+4>p.size()) return false; uint32_t indexes=r32(p.data()+o);o+=4;
  if(indexes>(p.size()-o)/4) return false; size_t idx=o; o+=(size_t)indexes*4;
  if(o+4>p.size()) return false; uint32_t stride=r32(p.data()+o);o+=4;
  if(stride!=16 || (unsigned)p[32]+p[33]>(p.size()-o)/stride) return false;
  size_t e=o+((unsigned)p[32]+id)*stride;
  if(p[e+8]!=1 || p[e+11]!=0 || p[e+12]!=1 || p[e+13]!=1 || r32(p.data()+e+4)>=indexes) return false;
  // System-value signatures use an empty name; keep all dependency tables.
  unsigned zero=0;while(zero<indexes && r32(p.data()+idx+4*zero)) ++zero;
  if(zero==indexes) return false;
  w32(p.data()+e,0); w32(p.data()+e+4,zero);p[e+11]=4;
  return true;
}
}
extern "C" int madeira_dxil_disassemble(const void *data, size_t size, void *output,
                                        size_t capacity, size_t *required) {
  *required=0;
  std::vector<Part> p;LLVMContext c;c.setOpaquePointers(false);
  if(!parts(data,size,p)) return 0;
  auto m=module(p,c);if(!m || verifyModule(*m,&errs())) return 0;
  std::string text;raw_string_ostream stream(text);m->print(stream,nullptr);stream.flush();
  if(text.empty() || text.size()>(8u<<20)) return 0;
  *required=text.size()+1;
  if(!output || capacity<*required) return 2;
  memcpy(output,text.c_str(),*required);return 1;
}
extern "C" int madeira_geometry_passthrough_rewrite(const void *vs,size_t vn,const void *gs,size_t gn,
                                                     void **out,size_t *len) {
  *out=nullptr;*len=0;
  std::vector<Part> vp,gp; LLVMContext c;c.setOpaquePointers(false);
  if(!parts(vs,vn,vp) || !parts(gs,gn,gp)) return 0;
  auto v=module(vp,c),g=module(gp,c); if(!v || !g) return 0;
  if(verifyModule(*g,&errs())) return 0;
  auto *ve=entry(*v,"vs"),*ge=entry(*g,"gs");if(!ve || !ge || ge->getOperand(3)) return 0;
  auto *vi=signature(ve,1),*gi=signature(ge,0),*go=signature(ge,1);
  if(!vi || !gi || !go || vi->getNumOperands()!=gi->getNumOperands() ||
     gi->getNumOperands()!=go->getNumOperands() || gi->getNumOperands()>16) return 0;
  auto *props=dyn_cast_or_null<MDNode>(ge->getOperand(4));unsigned tag;
  if(!props || props->getNumOperands()!=2 || !integer(props->getOperand(0),tag) || tag!=1) return 0;
  auto *info=dyn_cast_or_null<MDNode>(props->getOperand(1)); unsigned expect[]={3,3,1,5,1};
  if(!info || info->getNumOperands()!=5) return 0;
  for(unsigned i=0;i<5;++i) { unsigned n;if(!integer(info->getOperand(i),n) || n!=expect[i]) return 0; }
  int changed=-1; std::set<std::pair<unsigned,unsigned>> fields;
  for(unsigned i=0;i<gi->getNumOperands();++i) {
    auto *a=dyn_cast_or_null<MDNode>(gi->getOperand(i)),*b=dyn_cast_or_null<MDNode>(go->getOperand(i));
    if(!a || !b || a->getNumOperands()!=11 || b->getNumOperands()!=11 || !same(vi->getOperand(i),a)) return 0;
    unsigned id,rows,cols; if(!integer(a->getOperand(0),id) || id!=i ||
      !integer(a->getOperand(6),rows) || rows!=1 || !integer(a->getOperand(7),cols) || cols>4 || !cols) return 0;
    for(unsigned j=0;j<cols;++j) fields.emplace(i,j);
    if(same(a,b)) continue;
    unsigned component,kind,interp;auto *name=dyn_cast_or_null<MDString>(b->getOperand(1));
    if(changed>=0 || cols!=1 || !integer(a->getOperand(2),component) || component!=5 ||
       !integer(a->getOperand(3),kind) || kind!=0 || !integer(b->getOperand(3),kind) || kind!=4 ||
       !integer(a->getOperand(5),interp) || interp!=1 || !name || name->getString()!="SV_RenderTargetArrayIndex") return 0;
    for(unsigned j:{0u,2u,5u,6u,7u,8u,9u,10u}) if(!same(a->getOperand(j),b->getOperand(j))) return 0;
    auto *indices=dyn_cast_or_null<MDNode>(b->getOperand(4));unsigned index;
    if(!indices || indices->getNumOperands()!=1 || !integer(indices->getOperand(0),index) || index) return 0;
    changed=(int)i;
  }
  if(changed<0) return 0;
  auto *fm=dyn_cast_or_null<ValueAsMetadata>(ge->getOperand(0));auto *f=fm?dyn_cast<Function>(fm->getValue()):nullptr;
  if(!f || f->size()!=1) return 0;
  unsigned emitted=0; std::set<std::pair<unsigned,unsigned>> stores;
  for(auto &ins:f->front()) {
    if(isa<ReturnInst>(ins)) { if(emitted!=3 || !stores.empty()) return 0; continue; }
    auto *call=dyn_cast<CallInst>(&ins);auto *callee=call?call->getCalledFunction():nullptr;
    if(!callee) return 0;StringRef name=callee->getName();
    if(name.startswith("dx.op.loadInput.")) {
      unsigned op,id,row,col,vertex;
      if(call->arg_size()!=5 || !number(call->getArgOperand(0),op) || op!=4 ||
         !number(call->getArgOperand(1),id) || !number(call->getArgOperand(2),row) || row ||
         !number(call->getArgOperand(3),col) || !number(call->getArgOperand(4),vertex) || vertex>2 || !fields.count({id,col})) return 0;
    } else if(name.startswith("dx.op.storeOutput.")) {
      if(call->arg_size()!=5) return 0;
      unsigned op,id,row,col,source,vertex;auto *load=dyn_cast<CallInst>(call->getArgOperand(4));
      if(!number(call->getArgOperand(0),op) || op!=5 ||
         !number(call->getArgOperand(1),id) || !number(call->getArgOperand(2),row) || row ||
         !number(call->getArgOperand(3),col) || !fields.count({id,col}) || !stores.emplace(id,col).second ||
         !load || !load->getCalledFunction() || !load->getCalledFunction()->getName().startswith("dx.op.loadInput.") ||
         !number(load->getArgOperand(1),source) || source!=id || !number(load->getArgOperand(3),source) || source!=col ||
         !number(load->getArgOperand(4),vertex) || vertex!=emitted) return 0;
    } else if(name=="dx.op.emitStream") {
      unsigned op,stream; if(call->arg_size()!=2 || !number(call->getArgOperand(0),op) || op!=97 ||
        !number(call->getArgOperand(1),stream) || stream || stores!=fields || emitted>=3) return 0;
      ++emitted;stores.clear();
    } else return 0;
  }
  if(emitted!=3) return 0;
  auto *sig=dyn_cast<MDNode>(ve->getOperand(2));
  SmallVector<Metadata*,16> output;for(unsigned i=0;i<vi->getNumOperands();++i) output.push_back(go->getOperand(i));
  Metadata *signatureValues[]={sig->getOperand(0),MDNode::get(c,output),sig->getOperand(2)};
  SmallVector<Metadata*,5> entryValues; for(unsigned i=0;i<5;++i) entryValues.push_back(i==2?MDNode::get(c,signatureValues):ve->getOperand(i).get());
  v->getNamedMetadata("dx.entryPoints")->setOperand(0,MDNode::get(c,entryValues));
  if(verifyModule(*v,&errs())) return 0;
  auto *ps=part(vp,"PSV0"),*os=part(gp,"OSG1"),*dx=part(vp,"DXIL");
  if(!ps || !os || !dx || !psv(*ps,(unsigned)changed)) return 0;
  auto *flags=part(vp,"SFI0");if(!flags || flags->size()!=8) return 0;
  w32(flags->data(),r32(flags->data()) | 0x2000u); // VS array-layer output requires this feature.
  SmallVector<char,0> bc;{raw_svector_ostream stream(bc);WriteBitcodeToFile(*v,stream);}while(bc.size()%4)bc.push_back(0);
  dx->resize(24+bc.size());w32(dx->data()+4,dx->size()/4);w32(dx->data()+16,16);w32(dx->data()+20,bc.size());memcpy(dx->data()+24,bc.data(),bc.size());
  auto *oldos=part(vp,"OSG1"); if(!oldos) return 0;*oldos=*os;
  std::vector<Part> final;
  for(auto &p:vp) if(p.tag!=r32("HASH") && p.tag!=r32("ILDB") && p.tag!=r32("STAT")) final.push_back(std::move(p));
  size_t total=32+4*final.size();for(auto &p:final) total+=8+p.bytes.size();
  auto *b=(uint8_t*)calloc(1,total);if(!b) return -1;
  memcpy(b,vs,24);memset(b+4,0,16);w32(b+24,total);w32(b+28,final.size());size_t offset=32+4*final.size();
  for(unsigned i=0;i<final.size();++i) { auto &p=final[i];w32(b+32+4*i,offset);w32(b+offset,p.tag);w32(b+offset+4,p.bytes.size());memcpy(b+offset+8,p.bytes.data(),p.bytes.size());offset+=8+p.bytes.size(); }
  *out=b;*len=total;return 1;
}
// A six-face depth GS can be expanded into six hardware instances. Keep
// the original vertex calculations and let the clipper reject off-face
// triangles. This specialization excludes UAVs and arbitrary geometry.
#include "llvm/IR/IRBuilder.h"
namespace {
using Bytes = std::vector<uint8_t>;
struct CubePSV {
  Bytes resource,strings,indices,inputs,outputs;
  bool read(const Bytes &b) {
    if(b.size()<44 || r32(b.data())!=36 || b[29] || b[34]) return false;
    size_t o=40;
    auto take=[&](Bytes &z,unsigned stride){
      if(o+4>b.size())return false;
      unsigned n=r32(&b[o]);o+=4;
      if(stride==16 && n){if(o+4>b.size()||r32(&b[o])!=16)return false;o+=4;}
      if(n>(b.size()-o)/stride)return false;
      z.assign(b.begin()+o,b.begin()+o+n*stride);o+=n*stride;return true;
    };
    if(!take(resource,16)||!take(strings,1)||!take(indices,4)||o+4>b.size()||r32(&b[o])!=16)return false;
    o+=4;
    if(o+16*(b[32]+b[33])>b.size())return false;
    inputs.assign(b.begin()+o,b.begin()+o+b[32]*16);o+=b[32]*16;
    outputs.assign(b.begin()+o,b.begin()+o+b[33]*16);return true;
  }
};
void append32(Bytes &b,uint32_t x) {size_t n=b.size();b.resize(n+4);w32(&b[n],x);}
bool cubeHeaders(std::vector<Part>&vp,std::vector<Part>&gp,bool shadow,bool add) {
  auto *in=part(vp,"ISG1"),*vs=part(vp,"PSV0"),*gs=part(gp,"PSV0");
  CubePSV a,b;
  if(!in||!vs||!gs||!a.read(*vs)||!b.read(*gs)||(*vs)[35]>=32||(*gs)[36]>32||!(*gs)[36])return false;
  if(shadow){
    if(b.resource.size()!=16 || r32(b.resource.data())!=2 || r32(b.resource.data()+4)||r32(b.resource.data()+8)||r32(b.resource.data()+12))return false;
    w32(b.resource.data()+4,87);
    a.resource.insert(a.resource.end(),b.resource.begin(),b.resource.end());
  }
  if(add){
    // ISG1 flattens matrix rows. PSV0 counts the logical elements.
    if(in->size()<8)return false;
    unsigned n=r32(in->data()),reg=(*vs)[35],off=8+32*n;
    if(n<(*vs)[32]||n>128)return false;
    if(in->size()<off||r32(&(*in)[4])!=8)return false;
    for(unsigned i=0;i<n;++i){auto *z=&(*in)[12+i*32];if(r32(z)>=in->size())return false;w32(z,r32(z)+32);}
    in->insert(in->begin()+off,32,0);
    w32(in->data(),n+1);w32(&(*in)[off+4],in->size());w32(&(*in)[off+12],8);
    w32(&(*in)[off+16],1);w32(&(*in)[off+20],reg);w32(&(*in)[off+24],0x101);
    const char name[]="SV_InstanceID";in->insert(in->end(),name,name+sizeof name);
    while(in->size()%4)in->push_back(0);
    append32(a.inputs,0);append32(a.inputs,a.indices.size()/4);append32(a.indices,0);
    append32(a.inputs,0x02410001|(reg<<8));append32(a.inputs,1);
    (*vs)[32]++;(*vs)[35]++;
  }
  for(size_t i=0;i<b.outputs.size();i+=16){
    auto *z=b.outputs.data()+i;
    if(r32(z)>=b.strings.size()||r32(z+4)>=b.indices.size()/4)return false;
    if(r32(z))w32(z,r32(z)+a.strings.size());
    w32(z+4,r32(z+4)+a.indices.size()/4);
  }
  a.strings.insert(a.strings.end(),b.strings.begin(),b.strings.end());
  a.indices.insert(a.indices.end(),b.indices.begin(),b.indices.end());
  vs->resize(40);(*vs)[4]=1;(*vs)[33]=(*gs)[33];(*vs)[36]=(*gs)[36];
  auto push=[&](Bytes &x){vs->insert(vs->end(),x.begin(),x.end());};
  append32(*vs,a.resource.size()/16);if(!a.resource.empty()){append32(*vs,16);push(a.resource);}
  append32(*vs,a.strings.size());push(a.strings);append32(*vs,a.indices.size()/4);push(a.indices);
  append32(*vs,16);push(a.inputs);push(b.outputs);
  unsigned words=((*gs)[36]+7)/8;
  for(unsigned k=0;k<(*vs)[35]*4u;++k)for(unsigned j=0;j<words;++j){
    unsigned bits=std::min(32u,4u*(*gs)[36]-32*j);append32(*vs,~0u>>(32-bits));
  }
  return true;
}
Function *cubeFunction(MDNode *ep) {
  auto *fm=dyn_cast_or_null<ValueAsMetadata>(ep->getOperand(0));
  return fm?dyn_cast<Function>(fm->getValue()):nullptr;
}
MDNode *cubeChild(MDNode *m,unsigned i) {
  return m&&i<m->getNumOperands()?dyn_cast_or_null<MDNode>(m->getOperand(i)):nullptr;
}
bool cubeInt(MDNode *m,unsigned i,unsigned &v){
  return m&&i<m->getNumOperands()&&integer(m->getOperand(i),v);
}
StringRef cubeName(MDNode *m) {
  auto *s=m&&m->getNumOperands()>1?dyn_cast_or_null<MDString>(m->getOperand(1)):nullptr;
  return s?s->getString():StringRef();
}
MDNode *replaceField(MDNode *m,unsigned i,Metadata *next) {
  SmallVector<Metadata*,16> fields;
  for(auto &x:m->operands())fields.push_back(x.get());
  fields[i]=next;return MDNode::get(m->getContext(),fields);
}
}
extern "C" int madeira_cube_rewrite(const void *vs,size_t vn,const void *gs,size_t gn,void **out,size_t *len) {
  *out=nullptr;*len=0;
  std::vector<Part> vp,gp; LLVMContext c;c.setOpaquePointers(false);
  if(!parts(vs,vn,vp)||!parts(gs,gn,gp))return 0;
  auto v=module(vp,c),g=module(gp,c);
  if(!v||!g||verifyModule(*v,&errs())||verifyModule(*g,&errs()))return 0;
  auto *ve=entry(*v,"vs"),*ge=entry(*g,"gs");if(!ve||!ge)return 0;
  auto *vf=cubeFunction(ve),*gf=cubeFunction(ge);
  if(!vf||!gf||vf->empty()||gf->empty())return 0;
  bool shadow=gf->getName()=="MainOnePassPointLightGS";
  if(!shadow&&gf->getName()!="CopyCubeDepthGS")return 0;
  auto *info=cubeChild(cubeChild(ge,4),1);unsigned expect[]={3,18,1,5,1};
  for(unsigned i=0;i<5;i++){unsigned k;if(!cubeInt(info,i,k)||k!=expect[i])return 0;}
  auto *vi=signature(ve,0),*vo=signature(ve,1),*gi=signature(ge,0),*go=signature(ge,1);
  if(!vi||!vo||!gi||!go||gi->getNumOperands()!=vo->getNumOperands()||go->getNumOperands()>32)return 0;
  for(unsigned i=0;i<gi->getNumOperands();i++){
    auto *s=cubeChild(gi,i),*t=cubeChild(vo,i);
    if(!s||!t||s->getNumOperands()!=11||t->getNumOperands()!=11)return 0;
    for(unsigned j:{0u,1u,2u,3u,4u,6u,7u,8u,9u})if(!same(s->getOperand(j),t->getOperand(j)))return 0;
  }
  unsigned iid=vi->getNumOperands(),pos=99,layer=99;
  for(unsigned i=0;i<vi->getNumOperands();i++){
    unsigned k;if(!cubeInt(cubeChild(vi,i),3,k))return 0;if(k==2)iid=i;
  }
  for(unsigned i=0;i<go->getNumOperands();i++){
    unsigned k;if(!cubeInt(cubeChild(go,i),3,k))return 0;if(k==3)pos=i;if(k==4)layer=i;
  }
  if(pos==99||layer==99)return 0;
  // Pack row and column within a signature element, keeping matrix rows distinct.
  using Field=std::pair<unsigned,unsigned>;
  std::map<Field,Field> forward;
  std::set<Field> faceOut;
  unsigned emit=0,cut=0,rows=0,first=0,mask=0;bool hasLayer=false;
  for(auto &bb:*gf)for(auto &i:bb)if(auto *call=dyn_cast<CallInst>(&i)){
    Function *fn=call->getCalledFunction();if(!fn)return 0;
    auto name=fn->getName();
    if(name=="dx.op.emitStream"){
      if(!hasLayer||mask!=15||emit>=18)return 0;
      hasLayer=false;mask=0;emit++;
    }else if(name=="dx.op.cutStream"){if(emit!=3*(++cut))return 0;}
    else if(name.startswith("dx.op.storeOutput.")){
      unsigned id,r,col,val;
      if(call->arg_size()!=5||!number(call->getArgOperand(1),id)||!number(call->getArgOperand(2),r)||r>=32||
         !number(call->getArgOperand(3),col)||col>=4||id>=go->getNumOperands())return 0;
      Value *x=call->getArgOperand(4);
      unsigned dstRow=r;
      if((id==pos||id==layer)&&r)return 0;
      if(id==pos)mask|=1u<<col;
      if(id==pos&&shadow)continue;
      if(number(x,val)){
        if(val!=emit/3||col||r)return 0;
        if(id==layer)hasLayer=true;
        faceOut.emplace(id,col);continue;
      }
      auto *src=dyn_cast<CallInst>(x);unsigned input,comp,vert;
      if(!src||!src->getCalledFunction()||!src->getCalledFunction()->getName().startswith("dx.op.loadInput.")||src->arg_size()!=5||
         !number(src->getArgOperand(1),input)||!number(src->getArgOperand(2),r)||r>=32||!number(src->getArgOperand(3),comp)||
         !number(src->getArgOperand(4),vert)||vert!=emit%3)return 0;
      if(comp>=4)return 0;
      Field key{id,dstRow*4+col},value{input,r*4+comp};
      if(emit&&(!forward.count(key)||forward[key]!=value))return 0;
      forward[key]=value;
    }else if(name=="dx.op.cbufferLoadLegacy.f32"){
      unsigned slot;
      if(call->arg_size()!=3||!number(call->getArgOperand(2),slot))return 0;
      if(!rows)first=slot;
      if(slot!=first+rows++)return 0;
    }else if(!(name.startswith("dx.op.loadInput.")||name=="dx.op.createHandle"||name=="dx.op.tertiary.f32"||name=="dx.op.unary.f32"))return 0;
  }
  if(emit!=18||cut!=6||rows!=(shadow?24u:0u)||first>53)return 0;
  unsigned world=99;
  if(shadow)for(unsigned i=0;i<gi->getNumOperands();++i){
    auto *m=cubeChild(gi,i);unsigned idx,n;
    if(cubeName(m)=="TEXCOORD"&&cubeInt(cubeChild(m,4),0,idx)&&idx==6&&cubeInt(m,7,n)&&n==4)world=i;
  }
  if(shadow&&world==99)return 0;
  auto *ps=part(vp,"PSV0");if(!ps||ps->size()<40)return 0;
  unsigned reg=(*ps)[35];
  bool add=iid==vi->getNumOperands();
  if(!cubeHeaders(vp,gp,shadow,add))return 0;
  IRBuilder<> b(c);
  auto m32=[&](unsigned x)->Metadata*{return ConstantAsMetadata::get(b.getInt32(x));};
  auto m8=[&](unsigned x)->Metadata*{return ConstantAsMetadata::get(b.getInt8(x));};
  if(add){
    SmallVector<Metadata*,16> ins;
    for(auto &x:vi->operands())ins.push_back(x.get());
    ins.push_back(MDNode::get(c,{m32(iid),MDString::get(c,"SV_InstanceID"),m8(5),m8(2),MDNode::get(c,{m32(0)}),m8(0),m32(1),m8(1),m32(reg),m8(0),MDNode::get(c,{m32(3),m32(1)})}));
    vi=MDNode::get(c,ins);
  }
  ReturnInst *end=nullptr;std::vector<CallInst*> stores,originalID;
  std::map<Field,Value*> values;
  for(auto &bb:*vf)for(auto &ins:bb){
    if(auto *r=dyn_cast<ReturnInst>(&ins)){if(end)return 0;end=r;}
    auto *call=dyn_cast<CallInst>(&ins);if(!call||!call->getCalledFunction())continue;
    StringRef name=call->getCalledFunction()->getName();unsigned id,row,col;
    if(name=="dx.op.loadInput.i32"&&number(call->getArgOperand(1),id)&&id==iid)originalID.push_back(call);
    if(!name.startswith("dx.op.storeOutput."))continue;
    if(call->arg_size()!=5||!number(call->getArgOperand(1),id)||!number(call->getArgOperand(2),row)||row>=32||!number(call->getArgOperand(3),col)||col>=4)return 0;
    if(!values.emplace(Field{id,row*4+col},call->getArgOperand(4)).second)return 0;
    stores.push_back(call);
  }
  if(!end||stores.empty())return 0;
  for(auto *st:stores)if(st->getParent()!=end->getParent())return 0;
  b.SetInsertPoint(&*vf->getEntryBlock().getFirstInsertionPt());
  auto *u=b.getInt32Ty();auto *fl=b.getFloatTy();
  auto intrinsic=[&](StringRef name,Type *ty,ArrayRef<Value*> args)->Value*{
    SmallVector<Type*,8> ts;for(auto *x:args)ts.push_back(x->getType());
    auto f=v->getOrInsertFunction(name,FunctionType::get(ty,ts,false));
    return b.CreateCall(f,args);
  };
  auto *inst=intrinsic("dx.op.loadInput.i32",u,{b.getInt32(4),b.getInt32(iid),b.getInt32(0),b.getInt8(0),UndefValue::get(u)});
  if(!originalID.empty()){
    auto *sourceID=b.CreateUDiv(inst,b.getInt32(6));
    for(auto *old:originalID){
      old->replaceAllUsesWith(sourceID);
      for(auto &kv:values)if(kv.second==old)kv.second=sourceID;
    }
  }
  Value *face=b.CreateURem(inst,b.getInt32(6));
  b.SetInsertPoint(end);
  std::map<Field,Value*> results;
  for(auto &kv:forward){if(!values.count(kv.second))return 0;results[kv.first]=values[kv.second];}
  for(auto k:faceOut)results[k]=face;
  auto *res=cubeChild(ve,3);
  if(shadow){
    auto *gr=cubeChild(ge,3),*gc=cubeChild(gr,2),*cb=cubeChild(gc,0),*vc=cubeChild(res,2);
    auto *named=v->getNamedMetadata("dx.resources");unsigned size;
    if(!gr||gr->getNumOperands()!=4||gr->getOperand(0)||gr->getOperand(1)||gr->getOperand(3)||
       !gc||gc->getNumOperands()!=1||!cb||cb->getNumOperands()!=8||!cubeInt(cb,6,size)||size<(first+24)*16||
       !res||res->getNumOperands()!=4||!named||named->getNumOperands()!=1||res->getOperand(1))return 0;
    SmallVector<Metadata*,16> cbvs;
    if(vc)for(auto &x:vc->operands())cbvs.push_back(x.get());
    unsigned index=cbvs.size();
    cbvs.push_back(replaceField(replaceField(cb,0,m32(index)),3,m32(87)));
    res=replaceField(res,2,MDNode::get(c,cbvs));named->setOperand(0,res);
    Type *handle=StructType::getTypeByName(c,"dx.types.Handle"),*ret=StructType::getTypeByName(c,"dx.types.CBufRet.f32");
    if(!handle||!ret)return 0;
    auto *h=intrinsic("dx.op.createHandle",handle,{b.getInt32(57),b.getInt8(2),b.getInt32(index),b.getInt32(0),b.getFalse()});
    auto *off=b.CreateMul(face,b.getInt32(4));
    for(unsigned r=0;r<4;r++){
      auto *w=values[{world,r}];if(!w||w->getType()!=fl)return 0;
      auto *vec=intrinsic("dx.op.cbufferLoadLegacy.f32",ret,{b.getInt32(59),h,b.CreateAdd(off,b.getInt32(first+r))});
      for(unsigned j=0;j<4;j++){
        auto *x=b.CreateExtractValue(vec,{j});Field key{pos,j};
        results[key]=r?intrinsic("dx.op.tertiary.f32",fl,{b.getInt32(46),w,x,results[key]}):b.CreateFMul(w,x);
      }
    }
  }
  for(auto &kv:results){
    auto *x=kv.second;if(!x||(x->getType()!=u&&x->getType()!=fl))return 0;
    intrinsic(x->getType()==u?"dx.op.storeOutput.i32":"dx.op.storeOutput.f32",b.getVoidTy(),
              {b.getInt32(5),b.getInt32(kv.first.first),b.getInt32(kv.first.second/4),b.getInt8(kv.first.second%4),x});
  }
  for(auto *st:stores)st->eraseFromParent();
  for(auto *old:originalID)if(old->use_empty())old->eraseFromParent();
  auto *ep=replaceField(replaceField(ve,2,MDNode::get(c,{vi,go,nullptr})),3,res);
  v->getNamedMetadata("dx.entryPoints")->setOperand(0,ep);
  if(auto *m=v->getNamedMetadata("dx.viewIdState"))v->eraseNamedMetadata(m);
  if(verifyModule(*v,&errs()))return 0;
  auto *flags=part(vp,"SFI0"),*dx=part(vp,"DXIL"),*os=part(gp,"OSG1");
  if(!flags||flags->size()!=8||!dx||!os)return 0;
  w32(flags->data(),r32(flags->data()) | 0x2000u); // VS array-layer output requires this feature.
  SmallVector<char,0> bc;{raw_svector_ostream stream(bc);WriteBitcodeToFile(*v,stream);}while(bc.size()%4)bc.push_back(0);
  dx->resize(24+bc.size());w32(dx->data()+4,dx->size()/4);w32(dx->data()+16,16);w32(dx->data()+20,bc.size());memcpy(dx->data()+24,bc.data(),bc.size());
  auto *oldos=part(vp,"OSG1"); if(!oldos) return 0;*oldos=*os;
  std::vector<Part> final;
  for(auto &p:vp) if(p.tag!=r32("HASH") && p.tag!=r32("ILDB") && p.tag!=r32("STAT")) final.push_back(std::move(p));
  size_t total=32+4*final.size();for(auto &p:final) total+=8+p.bytes.size();
  auto *buf=(uint8_t*)calloc(1,total);if(!buf) return -1;
  memcpy(buf,vs,24);memset(buf+4,0,16);w32(buf+24,total);w32(buf+28,final.size());size_t offset=32+4*final.size();
  for(unsigned i=0;i<final.size();++i) { auto &p=final[i];w32(buf+32+4*i,offset);w32(buf+offset,p.tag);w32(buf+offset+4,p.bytes.size());memcpy(buf+offset+8,p.bytes.data(),p.bytes.size());offset+=8+p.bytes.size(); }
  *out=buf;*len=total;return 1;
}

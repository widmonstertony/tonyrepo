// Execute the actual embedded host script with a deterministic frame clock.
const assert = require("node:assert/strict");
const vm = require("node:vm");
const fs = require("node:fs");
const source = fs.readFileSync(__dirname + "/../tweak/WallpaperMachine.m", "utf8");
const host = source.slice(source.indexOf('@"(function(){"',source.indexOf('WMBuildWebHostScript')),
                          source.indexOf('", defJSON, ovJSON')+1);
const script = Array.from(host.matchAll(/"(?:[^"\\]|\\.)*"/g), m=>JSON.parse(m[0]))
              .join("").replaceAll("%@", "{}").replace("%d", "30");
let next=0, calls=0;
const queue = new Map();
const animation = state=>({playState:state,pause(){this.playState="paused"},play(){this.playState="running"}});
const playing=animation("running"), idle=animation("paused");
const window = {
    addEventListener(){},
    requestAnimationFrame(cb){queue.set(++next,cb);return next},
    cancelAnimationFrame(id){queue.delete(id)}
};
vm.runInNewContext(script, {window, document:{getAnimations:()=>[playing,idle]}});
const hostAPI=window.__mweWallpaperHost;
window.requestAnimationFrame(()=>calls++);
hostAPI.setPaused(true);
hostAPI.setPaused(true);
const drop=window.requestAnimationFrame(()=>calls+=100);
window.cancelAnimationFrame(drop);
window.requestAnimationFrame(()=>calls++);
assert.equal(queue.size,0);
assert.equal(playing.playState,"paused");
hostAPI.setPaused(false);
hostAPI.setPaused(false);
assert.equal(playing.playState,"running");
assert.equal(idle.playState,"paused");
assert.equal(queue.size,2);
for(const cb of queue.values()) cb(0);
assert.equal(calls,2);
console.log("PASS web pause, cancellation, exact resume and previously paused animation");
const sent=[];
window.innerWidth=980;
window.innerHeight=1200;
class Input {
  constructor(name,opt){this.type=name; Object.assign(this,opt)}
  preventDefault(){this.defaultPrevented=true}
}
const target={dispatchEvent(e){sent.push(e)}};
const testPage={window,MouseEvent:Input,PointerEvent:Input,document:{
  elementFromPoint(x,y){assert.equal(x,245);assert.equal(y,900);return target}
}};
vm.runInNewContext(script,testPage);
const input=window.__mweWallpaperHost;
input.pointer(.25,.75,1,1);
input.pointer(.25,.75,2,1);
assert.deepEqual(sent.map(e=>e.type),["pointerover","mouseover","pointerdown","mousedown","pointerup","mouseup","click","pointerout","mouseout"]);
assert.equal(sent[6].defaultPrevented,true);
sent.length=0;
input.pointer(.25,.75,1,0);
input.pointer(.25,.75,0,0);
input.pointer(.25,.75,2,0);
assert(sent.some(e=>e.type==="mousemove" && e.buttons===1));
assert(!sent.some(e=>e.type==="click"));
sent.length=0;
input.pointer(.25,.75,1,1);
input.pointer(.25,.75,4,0);
assert(sent.some(e=>e.type==="pointercancel"));
assert(!sent.some(e=>e.type==="click"));
sent.length=0;
input.setPaused(true);
input.pointer(.25,.75,1,1);
assert.equal(sent.length,0);
console.log("PASS CSS viewport, click, drag, cancel, exit and paused input");

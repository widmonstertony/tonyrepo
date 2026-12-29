// Run from the repo root with Node and sharp. Keep Settings and catalog assets in sync.
const fs = require('node:fs')
const sharp = require('sharp')
const art = {
 'go-info':['36CEF9','2557CB','<path d="M32 54C28 49 14 37 14 26a18 18 0 0 1 36 0C50 37 36 49 32 54Z" fill="white" stroke="none"/><circle cx="32" cy="19" r="3" fill="#2480db" stroke="none"/><path stroke="#2480db" d="M32 29v9"/>'],
 'virtual':['8AB6F8','303D99','<rect x="11" y="13" width="42" height="31" rx="5"/><path d="M24 52h16m-8-8v8"/><path stroke="#B5F5FF" d="m21 25 5 5-5 5m12-1h7"/>'],
 mediaexperiencefix:['C580F6','6421BB','<rect x="10" y="13" width="44" height="38" rx="7"/><path d="m28 24 12 8-12 8z" fill="#fff"/>'],
 netstatus:['40D6F3','0260D0','<path d="M11 30 21 19l10 11m-10-9v27"/><path stroke="#CBFBFF" d="m33 34 10 11 10-11M43 43V16"/>'],
 reversevolume:['FF9545','E93B53','<path d="M14 28h9l10-9v26L23 36h-9z" fill="white"/><path d="M42 24a13 13 0 0 1 0 16"/><path stroke-width="3.4" d="M15 18Q29 4 46 14l-1-6m0 6-6 1M49 46Q35 60 18 50l1 6m-1-6 6-1"/>'],
 chargelimit:['55DB80','03915A','<rect x="10" y="19" width="40" height="26" rx="6"/><path d="M56 29v6"/><path fill="#fff" stroke-width="1.7" d="M33 23 22 33h7l-2 8 11-11h-7z"/>'],
 thermalcontrol:['FFAB3D','ED3B26','<path d="M18 37V17a6 6 0 0 1 12 0v20a10 10 0 1 1-12 0Z"/><path stroke-width="3" d="M24 29v14"/><circle cx="24" cy="44" r="2.8" fill="white"/><g stroke-width="3.3" stroke="#FFF4A5"><circle cx="45" cy="24" r="5" fill="#fff4a5"/><path d="M45 12v2m0 20v2m10-12h2m-5-7 1-1m-1 15 1 1m-15-1-1 1m1-15-1-1"/></g>'],
 clashstability:['FFB940','B45A0A','<path d="M14 49V16h8v9h6V15h8v10h6v-9h8v33H38v-8a6 6 0 0 0-12 0v8Z" fill="#fff" stroke-width="2"/>'],
 'iosmcp-safevision':['59C9FF','2D57CA','<path d="M11 32Q32 5 53 32 32 59 11 32Z"/><circle cx="32" cy="32" r="6" fill="#fff"/><path stroke-width="3" d="M13 19v-6h7m24 0h7v6M13 45v6h7m24 0h7v-6"/>'],
 shadowcompatpin:['8A91AF','242F4C','<path d="m31 14 19 19 3-10-12-12ZM31 17l-9 10-9 3 21 21 3-9 10-9" fill="white" stroke-width="2"/><path d="M12 52l13-13"/>'],
 webcompat:['45E6C5','0179B2','<circle cx="32" cy="32" r="21"/><path stroke-width="3.5" d="M11 32h42M32 11q-17 21 0 42 17-21 0-42M15 21h34M15 43h34"/>'],
 macpointer:['697D99','182237','<path d="M15 10 50 35H35l8 15-8 4-8-16-11 11Z" fill="white" stroke-width="2"/>'],
 gamemode:['B385FF','5139D0','<path fill="#fff" stroke-width="2" d="M25 18h14q10-4 13 13l3 11q0 13-13 1l-4-4H26l-4 4Q9 55 9 42l3-11q3-17 13-13Z"/><path stroke="#7961e3" d="M17 30h10m-5-5v10"/><path stroke="#7957dc" stroke-width="5" d="M39 33h.1m6-6h.1"/>'],
 protools:['37DDD4','006C8D','<path d="M13 18h38M13 32h38M13 46h38"/><g fill="#078F9D"><circle cx="25" cy="18" r="5"/><circle cx="40" cy="32" r="5"/><circle cx="21" cy="46" r="5"/></g>'],
 windowboost:['6BAAFF','2844DE','<path d="M13 35V15q0-3 4-3h25" stroke="#BCE8FF"/><rect x="20" y="21" width="34" height="29" rx="5"/><path d="M21 30h32"/>'],
 'iosmcp-safecapture':['77A9FF','4D37C2','<path d="M11 24v-8q0-5 5-5h8m16 0h8q5 0 5 5v8m0 16v8q0 5-5 5h-8m-16 0h-8q-5 0-5-5v-8"/><circle cx="32" cy="32" r="11"/><path d="m28 32 3 3 5-6" stroke-width="3"/>'],
 wallpapermachine:['7357FF','F86B8C','<circle cx="42" cy="21" r="7" fill="#FFE494" stroke="none"/><path d="M0 42Q19 13 38 36L64 53V64H0Z" fill="#FFE4EB" stroke="none"/><path d="M0 50Q23 58 40 40T68 36V66H0Z" fill="#fff" stroke="none"/>'],
 wechatmcp:['41D978','008D54','<path d="M13 51l3-10Q4 25 20 16q12-7 25 1 13 9 5 22-8 11-26 7Z" fill="white" stroke-width="2"/><path stroke="#08A05D" stroke-width="3.8" d="m24 26-5 5 5 5m16-10 5 5-5 5m-6-12-4 14"/>']
}
const settings = new Set('go-info netstatus reversevolume chargelimit thermalcontrol macpointer gamemode protools windowboost wallpapermachine wechatmcp'.split(' '))
async function render() {
 for(const [key,[start,end,path]] of Object.entries(art)){
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64" width="768" height="768">
  <defs><linearGradient id="g" x1="0" y1="0" x2=".2" y2="1"><stop stop-color="#${start}"/><stop offset="1" stop-color="#${end}"/></linearGradient>
  <clipPath id="frame"><rect width="64" height="64" rx="14"/></clipPath></defs>
  <g clip-path="url(#frame)"><rect width="64" height="64" fill="url(#g)"/><g fill="none" stroke="white" stroke-width="4" stroke-linecap="round" stroke-linejoin="round">${path}</g></g></svg>`
  fs.mkdirSync('assets/icons',{recursive:true})
  const png = size=>sharp(Buffer.from(svg)).resize(size,size).png()
  await png(180).toFile('assets/icons/'+key+'.png')
  if(!settings.has(key))continue
  const dir = 'assets/icons/settings/'+key
  fs.mkdirSync(dir,{recursive:true})
  for(const n of [1,2,3])await png(29*n).toFile(dir+'/icon'+(n===1?'':'@'+n+'x')+'.png')
 }
}
render().catch(e=>{console.error(e);process.exitCode=1})

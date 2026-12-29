// Run from the repo root with Node and sharp. Keep Settings and catalog assets in sync.
const fs = require('node:fs')
const sharp = require('sharp')
// Artwork is drawn on a 64 pt grid, then supersampled for each display scale.
// Each tuple holds the top and bottom colours followed by the glyph.
const symbols = {
  netstatus: ['3D505E','10151F', `
    <path d="M15 44A21 21 0 1 1 49 44" stroke="#344856" stroke-width="5"/>
    <path d="M15 44A21 21 0 0 1 27 11" stroke="#6CEAD7" stroke-width="5"/>
    <path d="M34 11Q40 11 44 15" stroke="#93EBFF" stroke-width="5"/>
    <path d="M50 21Q57 32 49 44" stroke="#5689FD" stroke-width="5"/>
    <path d="M28 30L46 19 35 37Z" fill="white" stroke-width="1"/>
    <circle cx="32" cy="34" r="6" stroke="none" fill="#fff"/>
    <path d="M26 51h12" stroke="#A7C4D6" stroke-width="3"/>`],
  reversevolume: ['5F708B','222E45', `
    <path d="M10 27Q10 24 13 24H19L28 16Q32 13 32 18V46Q32 51 28 48L19 40H13Q10 40 10 37Z" fill="url(#metal)" stroke="none"/>
    <path d="M19 24V40" stroke="#879DBB" stroke-width="1.2" opacity=".75"/>
    <path d="M39 24Q46 32 39 40M46 17Q59 32 46 47" stroke="#DEF7FF" stroke-width="4.5"/>`],
  chargelimit: ['37C993','047759', `
    <path d="M53 28Q58 28 58 32T53 36Z" fill="#CEFDE6" stroke="none"/>
    <rect x="8" y="18.5" width="42" height="27" rx="7" stroke="white" stroke-width="3.6" fill="#007455"/>
    <rect x="12.5" y="23" width="27.5" height="18" rx="3" fill="url(#lime)" stroke="none"/>
    <path d="M29 21 19 34H25L23 43 34 29H27Z" stroke="#056647" stroke-width="1.4" fill="#056647"/>`],
  thermalcontrol: ['FF9E45','DC3338', `
    <circle cx="43" cy="22" r="8" fill="#FFEEA7" stroke="none"/>
    <path d="M43 8v3m0 22v3m11-14h3m-6-8 2-2m-2 18 2 2" stroke="#FFF4C1" stroke-width="3"/>
    <path d="M14 35V17a9 9 0 0 1 18 0v18a12 12 0 1 1-18 0Z" fill="white" stroke="none"/>
    <path d="M23 17v25" stroke="#F7C4A4" stroke-width="6"/>
    <path d="M23 28v15" stroke="#EB413B" stroke-width="6"/>
    <circle cx="23" cy="43" r="7" fill="#EB413B" stroke="none"/>`],
  macpointer: ['4E5D72','151C2D', `
    <path d="M15 13Q31 1 45 15M33 49Q14 52 10 33" stroke="#93CFFF" stroke-width="2.8" opacity=".65"/>
    <path d="M23 18 53 36 40 39 35 53Z" fill="#101B2A" stroke="#101B2A" stroke-width="5" transform="translate(0 2)"/>
    <path d="M23 18 53 36 40 39 35 53Z" fill="url(#metal)" stroke="white" stroke-width="3"/>
    <path d="M21 10v-3m-9 12H8m7-6-3-3" stroke="#EDF8FF" stroke-width="3.4"/>`],
  windowboost: ['5FA9FF','2A45C6', `
    <rect x="9" y="10" width="37" height="31" rx="6" stroke="#BBDDFF" stroke-width="2" fill="#AADEFF" opacity=".85"/>
    <rect x="16" y="18" width="41" height="36" rx="7" fill="#233D96" opacity=".55" stroke="none"/>
    <rect x="17" y="19" width="39" height="33" rx="6" fill="url(#metal)" stroke="none"/>
    <path d="M17 29H56" stroke="#ABC3DD" stroke-width="1.7"/>
    <circle cx="23" cy="24.3" r="2" fill="#F07356" stroke="none"/>
    <circle cx="29" cy="24.3" r="2" fill="#F3B038" stroke="none"/>
    <circle cx="35" cy="24.3" r="2" fill="#3CC38E" stroke="none"/>
    <rect x="21" y="33" width="10" height="15" rx="2.5" fill="#91AEE4" stroke="none"/>
    <path d="M36 35h14m-14 6h9" stroke="#758DC9" stroke-width="2.6"/>`],
  gamemode: ['7168D6','3E2D89', `
    <path d="M25 17H39C50 12 55 22 57 41Q58 56 46 49L39 42H25L18 49Q6 56 7 41C9 22 14 12 25 17" fill="#261965" stroke="none" transform="translate(0 2)"/>
    <path d="M25 16H39C50 11 55 21 57 40Q58 55 46 48L39 41H25L18 48Q6 55 7 40C9 21 14 11 25 16" fill="url(#metal)" stroke="none"/>
    <path d="M16 29H27M21.5 23.5V34.5" stroke="#3B3977" stroke-width="4.7"/>
    <circle cx="40" cy="32" r="3.3" stroke="none" fill="#4B66E1"/><circle cx="47" cy="25" r="3.3" stroke="none" fill="#EE547C"/>`],
  'go-info': ['34BACC','0A6C92', `
    <ellipse cx="32" cy="51" rx="17" ry="4.5" stroke="#8AF1F9" stroke-width="2.8"/>
    <path d="M32 49C28 45 14 35 14 25a18 18 0 0 1 36 0C50 35 36 45 32 49Z" fill="white" stroke="none"/>
    <path d="M23 31v-5m9 5V18m9 13v-9" stroke="#0E829E" stroke-width="4.5"/>`],
  protools: ['426578','162838', `
    <path d="M12 19H52M12 32H52M12 45H52" stroke="#85A4B9" stroke-width="5.5"/>
    <path d="M12 19H23M12 32H43M12 45H29" stroke="#54E0D8" stroke-width="5.5"/>
    <g stroke="#204058" stroke-width="1.25" fill="url(#metal)"><circle cx="23" cy="19" r="6.7"/><circle cx="43" cy="32" r="6.7"/><circle cx="29" cy="45" r="6.7"/></g>`],
  wallpapermachine: ['4556AC','F09F84', `
    <circle cx="39" cy="25" r="12" fill="url(#sunset)" stroke="none"/>
    <path d="M-2 27 12 20 29 36 40 33 49 39 67 38V68H-2Z" fill="#7464B3" stroke="none"/>
    <path d="M-2 24 10 32 22 35 32 44 48 31 57 27 66 19V68H-2Z" fill="#3D3F82" stroke="none"/>
    <path d="M-2 36 16 44 26 51 44 45 60 32 66 33V66H-2Z" fill="#182756" stroke="none"/>
    <path d="M-3 55Q24 45 32 48L51 65H-3Z" fill="#0C173C" stroke="none"/>
    <path d="M13 13h4m-2-2v4m11-6h.2" stroke="#fff4d2" stroke-width="2"/>`],
  wechatmcp: ['42C897','0A745E', `
    <path d="M23 40Q21 56 43 52L52 56 50 49C61 37 48 29 39 29Z" fill="#ADEECE" stroke="none"/>
    <path d="M13 48 15 39C0 24 15 11 29 11 54 11 57 43 29 44L23 43Z" fill="white" stroke="#10946E" stroke-width="2"/>
    <path d="m22 23-5 5 5 5m12-10 5 5-5 5" stroke="#178566" stroke-width="3.8"/>`]
}

const art = {
 ...symbols,
 'virtual':['8AB6F8','303D99','<rect x="11" y="13" width="42" height="31" rx="5"/><path d="M24 52h16m-8-8v8"/><path stroke="#B5F5FF" d="m21 25 5 5-5 5m12-1h7"/>'],
 mediaexperiencefix:['C580F6','6421BB','<rect x="10" y="13" width="44" height="38" rx="7"/><path d="m28 24 12 8-12 8z" fill="#fff"/>'],
 clashstability:['FFB940','B45A0A','<path d="M14 49V16h8v9h6V15h8v10h6v-9h8v33H38v-8a6 6 0 0 0-12 0v8Z" fill="#fff" stroke-width="2"/>'],
 'iosmcp-safevision':['59C9FF','2D57CA','<path d="M11 32Q32 5 53 32 32 59 11 32Z"/><circle cx="32" cy="32" r="6" fill="#fff"/><path stroke-width="3" d="M13 19v-6h7m24 0h7v6M13 45v6h7m24 0h7v-6"/>'],
 shadowcompatpin:['8A91AF','242F4C','<path d="m31 14 19 19 3-10-12-12ZM31 17l-9 10-9 3 21 21 3-9 10-9" fill="white" stroke-width="2"/><path d="M12 52l13-13"/>'],
 webcompat:['45E6C5','0179B2','<circle cx="32" cy="32" r="21"/><path stroke-width="3.5" d="M11 32h42M32 11q-17 21 0 42 17-21 0-42M15 21h34M15 43h34"/>'],
 'iosmcp-safecapture':['77A9FF','4D37C2','<path d="M11 24v-8q0-5 5-5h8m16 0h8q5 0 5 5v8m0 16v8q0 5-5 5h-8m-16 0h-8q-5 0-5-5v-8"/><circle cx="32" cy="32" r="11"/><path d="m28 32 3 3 5-6" stroke-width="3"/>'],
}
const settings = new Set(Object.keys(symbols))
async function render() {
 for(const [key,[start,end,path]] of Object.entries(art)){
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64" width="768" height="768">
  <defs><linearGradient id="g" x1="0" y1="0" x2=".2" y2="1"><stop stop-color="#${start}"/><stop offset="1" stop-color="#${end}"/></linearGradient>
  <linearGradient id="metal" x2="0" y2="1"><stop stop-color="#fff"/><stop offset="1" stop-color="#D8E6F9"/></linearGradient>
  <linearGradient id="lime" x2="0" y2="1"><stop stop-color="#D8FF86"/><stop offset="1" stop-color="#64F1A1"/></linearGradient>
  <linearGradient id="sunset" x2="0" y2="1"><stop stop-color="#FFFACC"/><stop offset="1" stop-color="#FFB568"/></linearGradient>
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

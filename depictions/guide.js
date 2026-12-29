{
const root=document.documentElement
const media=window.matchMedia?.('(prefers-color-scheme: dark)')
function readChoice(key,allowed){
  try{
    const value=localStorage.getItem(key)
    if(allowed.includes(value))return value
  }catch{}
  return 'system'
}
function systemLanguage(){
  const preferences=navigator.languages?.length?navigator.languages:[navigator.language]
  for(const raw of preferences){
    const tag=(raw||'').toLowerCase().replaceAll('_','-')
    if(/^en(-|$)/.test(tag))return 'en'
    if(!/^zh(-|$)/.test(tag))continue
    if(/^zh-hans(-|$)/.test(tag))return 'zh-CN'
    if(/^zh-hant(-|$)/.test(tag)||/^zh-(tw|hk|mo)(-|$)/.test(tag))return 'zh-Hant'
    return 'zh-CN'
  }
  return 'en'
}
function syncChoices(){
  const lng=readChoice('tonyrepo.language',['zh-CN','zh-Hant','en'])
  const appearance=readChoice('tonyrepo.theme',['light','dark'])
  root.dataset.languagePreference=lng
  root.dataset.themePreference=appearance
  root.lang=lng==='system'?systemLanguage():lng
  root.dataset.theme=appearance==='system'?(media?.matches?'dark':'light'):appearance
}
function tr(zh,tw,en){
  return root.lang==='en'?en:root.lang==='zh-Hant'?tw:zh
}
syncChoices()
const select=document.querySelector('select')
function refreshGuide(override){
  syncChoices()
  if(typeof override==='string'){
    root.dataset.languagePreference=override
    root.lang=override==='system'?systemLanguage():override
  }
  select.value=root.dataset.languagePreference
  select.options[0].textContent=tr('跟随系统','跟隨系統','System')
  select.setAttribute('aria-label',tr('语言','語言','Language'))
  document.title=document.querySelector('article[lang="'+root.lang+'"] h1').textContent.trim()+' · Tony Repo'
}
select.addEventListener('change',()=>{
  try { localStorage.setItem('tonyrepo.language',select.value) } catch {}
  refreshGuide(select.value)
  window.scrollTo(0,0)
})
window.addEventListener('languagechange',refreshGuide)
window.addEventListener('storage',refreshGuide)
media?.addEventListener?.('change',refreshGuide)
refreshGuide()
select.hidden=false
}

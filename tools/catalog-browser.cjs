// Run against the staged site before publication and both real sites after deployment.
const { chromium } = require('playwright-core');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { createHash } = require('node:crypto');

const base = 'https://widmonstertony.github.io/tonyrepo/';
const dir = path.resolve(process.argv[2]);
const live = process.argv.includes('--live');
const read = name => fs.readFileSync(path.join(dir,name),'utf8');
const versions = JSON.parse(read('plugin-versions.json'));
const rows = read('Packages').trim().split('\n\n').map(text =>
  Object.fromEntries([...text.matchAll(/^([A-Za-z0-9]+): (.+)$/gm)].map(m => [m[1],m[2]])));
const packages = new Map(rows.map(row => [row.Package, row]));
const url = row => base + row.Filename.replace(/^\.\//,'');
const widths = [320,390,768,1024,1440];
const languages = ['zh-CN','zh-Hant','en'];

async function checkView(page, label) {
  const marks = await page.locator(label.startsWith('playground') ? '.pg-plugin-list' : 'body').evaluate(el => el.innerText
    .replace(/https?:\/\/\S+|(?<=\d),(?=\d)/gu,'')
    .match(/.{0,12}[，。！？、；：“”‘’《》「」（）·—…,;!?()]|.{0,12}\.(?=\s|$)/gu) || []);
  assert.deepEqual(marks,[],label+' punctuation '+marks.slice(0,3));
  for (const width of widths) {
    await page.setViewportSize({width,height:840});
    const overflow = await page.evaluate(() => document.documentElement.scrollWidth - innerWidth);
    assert(overflow <= 1,label+' overflow '+overflow+' at '+width);
  }
}

async function checkRepo(browser) {
  const page = await browser.newPage({locale:'zh-CN'});
  const errors = [], images = new Set(), files = new Set();
  page.on('pageerror',e=>errors.push(e.message));
  await page.route('**/*',route=>{
    const u = route.request().url();
    if (!u.startsWith(base)) return route.abort();
    if (live) return route.continue();
    const file = path.resolve(dir,decodeURIComponent(new URL(u).pathname.slice('/tonyrepo/'.length))||'index.html');
    if (!file.startsWith(dir+path.sep)||!fs.existsSync(file)) return route.fulfill({status:404});
    return route.fulfill({path:file});
  });
  const guides = fs.readdirSync(path.join(dir,'depictions')).filter(n=>n.endsWith('.html'));
  for (const file of ['',...guides.map(n=>'depictions/'+n)]) {
    const res = await page.goto(base+file,{waitUntil:'domcontentloaded'});
    assert.equal(res.status(),200,file);
    const row = rows.find(p=>p.Depiction === base+file);
    await page.evaluate(()=>document.querySelectorAll('details').forEach(d=>d.open=true));
    for (const lang of file && !row ? ['archive'] : languages) {
      if(lang!=='archive') {
        await page.locator(file?'select':'#lang').selectOption(lang,{force:true});
        assert.equal(await page.locator('html').getAttribute('lang'),lang);
      }
      if (!file) {
        const cards = await page.locator('#packages article:visible').evaluateAll(els=>els.map(e=>({
          id:e.id, version:e.querySelector('.version').innerText.split(/\s+/)[0],
          link:e.querySelector('a.deb').href, icon:e.querySelector('.pkg-icon').src,
          sileo:e.querySelector('a[href^="sileo:"]').href,
        })));
        assert.equal(cards.length,packages.size);
        for (const c of cards) {
          const pkg=packages.get(c.id);
          assert.deepEqual([c.version,c.link,c.icon,c.sileo],
            [pkg.Version,url(pkg),pkg.Icon,'sileo://package/'+c.id],c.id);
        }
        const win = JSON.parse(read('apps/madeira/apps.json')).apps[0].versions[0];
        assert.equal(await page.locator('#madeira a[href$=".ipa"]').getAttribute('href'),win.downloadURL);
        const note = await page.locator('#madeira .note').first().innerText();
        assert(note.includes(win.version+' r'+win.buildVersion.split('.').at(-1)+' '),'WinPad version');
      } else if (row) {
        assert.equal(await page.locator('article:visible h1 small').innerText(),row.Version,file);
        for(const a of await page.locator('article:visible [data-current-deb]').all())
          assert.equal(await a.getAttribute('href'),url(row),file);
      }
      await checkView(page,(file||'catalog')+' '+lang);
    }
    for(const u of await page.evaluate(()=>[...document.querySelectorAll('img[src],[data-src],a[href]')]
      .map(e=>new URL(e.dataset.src||e.src||e.href,location.href).href))) {
      if (u.startsWith(base) && /\.(png|jpe?g|webp)(\?|$)/i.test(u)) images.add(u);
      if (u.startsWith(base) && /\.(deb|tar\.gz)$/.test(u)) files.add(u);
    }
  }
  await page.goto(base+'depiction.html',{waitUntil:'domcontentloaded'});
  await page.waitForURL(base+'depictions/thermallight.html');
  const broken=await page.evaluate(async urls=>{
    const bad=[];
    for(let i=0;i<urls.length;i+=6) await Promise.all(urls.slice(i,i+6).map(async src=>{
      const img=new Image(); img.src=src;
      try { await img.decode(); } catch {bad.push(src)}
    }));
    return bad;
  },[...images]);
  assert.deepEqual(broken,[]);
  assert.deepEqual(errors,[]);
  for(const u of files)assert(fs.existsSync(path.join(dir,u.slice(base.length))),u);
  console.log(guides.length,'guides',images.size,'images',widths.length,'widths passed');
  await page.close();
  return files;
}

async function checkLive(browser, files) {
  const api=await browser.newContext();
  const get=async (u,method='GET')=>{
    const r=await api.request.fetch(u,{method,timeout:60000});
    assert.equal(r.status(),200,u);
    return r;
  };
  assert.deepEqual(await (await get(base+'plugin-versions.json')).json(),versions);
  assert.equal(await (await get(base+'Packages')).text(),read('Packages'));
  for (const pkg of rows) {
    const data=await (await get(url(pkg))).body();
    assert.equal(data.length,Number(pkg.Size),pkg.Package);
    assert.equal(createHash('sha256').update(data).digest('hex'),pkg.SHA256,pkg.Package);
    files.delete(url(pkg));
    console.log(pkg.Package,pkg.Version,'SHA256 OK');
  }
  for (const file of files) await get(file,'HEAD');
  for (const match of read('index.html').matchAll(/href="(https:\/\/github\.com\/widmonstertony\/tonyrepo\/releases\/download\/[^"]+)"/g))
    await get(match[1],'HEAD');
  await api.close();
  for (const locale of ['zh','zh-Hant','en']) {
    const page=await browser.newPage();
    await page.addInitScript(l=>localStorage.setItem('tonytan.locale',l),locale);
    await page.goto('https://tonytan.me/playground#plugins',{waitUntil:'domcontentloaded'});
    await page.locator('.pg-plugin-list:visible summary').first().waitFor({state:'visible'});
    await page.evaluate(()=>document.querySelectorAll('.pg-plugin-list details').forEach(d=>d.open=true));
    const cards=await page.locator('.pg-plugin-list details').evaluateAll(els=>els.map(e=>{
      const a=e.querySelector('a[href$=".deb"]');
      return {id:e.querySelector('a[href^="sileo:"]').href.split('/').at(-1),
        version:e.querySelector('summary b').innerText,label:a.innerText,link:a.href};
    }));
    assert.equal(new Set(cards.map(c=>c.id)).size,packages.size);
    for(const card of cards) {
      const pkg=packages.get(card.id);
      assert.equal(card.version,pkg.Version,card.id);
      assert.equal(card.link,url(pkg),card.id);
      assert(card.label.includes(pkg.Version),card.id);
    }
    await checkView(page,'playground '+locale);
    await page.close();
  }
}

(async()=>{
  const browser=await chromium.launch({executablePath:process.env.CHROME_PATH||'/usr/bin/google-chrome'});
  try {
    const files=await checkRepo(browser);
    if(live)await checkLive(browser,files);
  } finally {await browser.close()}
})().catch(error=>{console.error(error);process.exitCode=1});

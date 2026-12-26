// Run from the repository root with Playwright and Microsoft Edge installed.
const {chromium} = require('playwright');
const assert = require('node:assert/strict');
const {pathToFileURL} = require('node:url');
const path = require('node:path');

async function test(){
  const browser = await chromium.launch({channel:'msedge',headless:true});
  try {
    const page = await browser.newPage({locale:'ru-RU',colorScheme:'dark',offline:true});
    const errors = [];
    page.on('pageerror',err=>errors.push(err.message));
    page.on('request',req=>{if(!req.url().startsWith('file:')) errors.push(req.url());});
    await page.goto(pathToFileURL(path.resolve('docs/index.html')).href);
    const project = 'https://github.com/kingarchy/libe-noc/releases/';
    assert.equal(await page.locator('.download').getAttribute('href'),project+'latest');
    assert.equal(await page.locator('.mac-download').getAttribute('href'),project+'tag/macOS-0.1.0-preview');
    const language = lang=>page.click('#languages [value='+lang+']');
    const theme = ()=>page.locator('html').getAttribute('data-theme');
    assert.equal(await theme(),'dark');
    await language('en');
    await page.click('#theme');
    await page.reload();
    assert.equal(await page.locator('html').getAttribute('lang'),'en');
    assert.equal(await theme(),'light');
    for(const [width,height] of [[1440,970],[860,930],[375,800],[320,640]]){
      await page.setViewportSize({width,height});
      for(const lang of ['en','ru']){
        await language(lang);
        assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),'Overflow '+width);
      }
    }
    for(const mode of ['dark','light']){
      if(await theme()!==mode) await page.click('#theme');
      for(const lang of ['ru','en']){
        await language(lang);
        for(const btn of await page.locator('#views button').all()){
          await btn.click();
          await page.locator('#zoom img').evaluate(img=>img.decode());
          assert.equal(await page.locator('#zoom img').getAttribute('src'),
            'shots/'+lang+'-'+mode+'/'+await btn.getAttribute('value')+'.png');
        }
        const mac = 'shots/'+lang+'-'+mode+'/mac.png';
        await page.locator('#macZoom img').evaluate(img=>img.decode());
        assert.equal(await page.locator('#macZoom img').getAttribute('src'),mac);
        await page.click('#macZoom');
        assert.equal(await page.locator('dialog img').getAttribute('src'),mac);
        assert(!await page.locator('dialog .next').isVisible());
        await page.keyboard.press('Escape');
      }
    }
    await page.click('#zoom');
    await page.click('dialog .next');
    assert(await page.locator('dialog').isVisible());
    await page.keyboard.press('Escape');
    assert(!await page.locator('dialog').isVisible());
    assert.deepEqual(errors,[]);
    console.log('Offline gallery, preferences, image variants and responsive layout PASS');
  } finally {await browser.close();}
}
test().catch(error=>{console.error(error);process.exitCode=1;});

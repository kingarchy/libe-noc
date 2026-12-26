// Run from the repository root with Playwright and Microsoft Edge installed.
// --screenshots also refreshes the static gallery using only the fixtures below.
const {chromium} = require('playwright');
const assert = require('node:assert/strict');
const {pathToFileURL} = require('node:url');
const path = require('node:path');
const fs = require('node:fs');

function installFixture() {
  const handlers = [];
  const now = Date.UTC(2026, 11, 25, 16, 30);
  const target = '203.0.113.42';
  const paths = [
    ['192.0.2.1','192.0.2.18','198.51.100.8',target],
    ['192.0.2.1','192.0.2.18','198.51.100.6','203.0.113.12'],
    ['192.0.2.1','192.0.2.20','198.51.100.4',target]
  ].map((ips,i)=>({
    text:ips.at(-1), time:now-i*60000, source:'ICMP',
    hops:ips.map((address,j)=>({address,ttl:j+1,ms:[1,6,14,24][j]+i*0.5}))
  }));
  const probe = {address:target, state:'ICMP-маршрут получен', hops:paths[0].hops};
  const alerts = [
    ['Изменение пути · 203.0.113.42 · 192.0.2.20 → 192.0.2.18','Изменился набор ответов TTL','ECMP, VPN или пропуск ответа','Повторить трассировку'],
    ['Рост задержки / TCP ms · медиана 24 → 82','Очереди или смена пути','Изменение нагрузки, VPN или асимметрия','Сравнить с LAN и отметками сеанса'],
    ['DNS · game.example','Ошибка разрешения имени','Опечатка или нет сети','Проверить DNS']
  ].map(([text,cause,alternative,action],i)=>({
    time:now-i*30000,kind:'Detective',scope:'Недостаточно данных',confidence:'низкая',text,cause,alternative,action
  }));
  const events = [{time:now,kind:'Mark',text:'Game · LAG'},...alerts];
  const items = ['one','two'].map((id,i)=>({id,start:now-i*60000,end:now,game:'Example',endpoint:target,vpn:'без обнаруженного TUN'}));
  window.preferences = [];
  window.chrome.webview = {
    addEventListener(type,fn){if(type==='message') handlers.push(fn);},
    postMessage({cmd:type,token,language,theme}){
      const reply = {type,token};
      if(type==='appearance') return window.preferences.push([language,theme]);
      if(type==='intel') Object.assign(reply,{paths,owners:{},alerts,events,probe,ttl:32,tries:2,days:7});
      else if(type==='data') reply.data = {rows:[[Date.now(),1,null,25,24,21,9,1,true,false]],events:[],now:Date.now(),config:{gateway:'192.0.2.1'}};
      else if(type==='fast') reply.data = {now,active:true,elapsed:90,pings:[],traffic:[],route:probe,target,flow:{state:'Активный UDP-узел (кандидат)'}};
      else if(type==='historyList') reply.items=items;
      else if(type==='historyGet') reply.archive={info:items[0],conclusions:['Нет проб шлюза.']};
      else if(type==='historyCompare') reply.pair=items.map(info=>({info}));
      else throw Error('Unexpected message '+type);
      setTimeout(()=>handlers.forEach(fn=>fn({data:reply})),0);
    }
  };
}

async function test(){
  const browser = await chromium.launch({channel:'msedge',headless:true});
  try {
    const page = await browser.newPage({viewport:{width:1440,height:900},timezoneId:'Europe/Moscow',offline:true});
    page.setDefaultTimeout(4500);
    const errors = [];
    page.on('pageerror',err=>{errors.push(err.message);console.error(err.message);});
    page.on('request',req=>{if(!req.url().startsWith('file:')) errors.push(req.url());});
    await page.addInitScript(installFixture);
    await page.goto(pathToFileURL(path.resolve('dashboard.html')).href);
    const tabs = page.locator('#tabs button');
    const language = lang=>page.click('.languages [value='+lang+']');
    const theme = async name=>{
      if(await page.locator('html').getAttribute('data-theme')!==name) await page.click('#themeSwitch');
    };
    await page.waitForSelector('#gameStart.recording');
    await page.click('#tlsLegend button');
    await language('en');
    assert.equal(await page.textContent('#gameStart'),'Stop session');
    assert.equal(await page.locator('#tlsLegend .off').count(),1);
    assert.equal(await page.textContent('#flowStatus'),'Active UDP host (candidate)');
    await page.click('#historyOpen');
    await page.waitForSelector('#historyReport table');
    await page.click('details:has(#historyComparePick) > summary');
    await page.selectOption('#historyComparePick','two');
    await page.click('#historyCompare');
    await page.waitForSelector('#historyComparison table');
    await language('ru');
    assert.match(await page.textContent('#historyReport'),/Нет проб шлюза/);
    assert.equal(await page.inputValue('#historyComparePick'),'two');
    await tabs.nth(4).click();
    await page.fill('#note','Сохранить · preserve');
    await language('en');
    assert.equal(await page.inputValue('#note'),'Сохранить · preserve');
    await theme('light');
    assert.deepEqual(await page.evaluate(()=>window.preferences.at(-1)),['en','light']);
    await tabs.nth(6).click();
    await page.fill('#ttl','19');
    await language('ru');
    assert.equal(await page.inputValue('#ttl'),'19');
    await page.evaluate(()=>{
      document.querySelector('.local').textContent='DEMO';
      document.querySelector('#clock').removeAttribute('data-ru');
      document.querySelector('#vpnBadge').removeAttribute('data-ru');
    });
    for(const lang of ['ru','en']) for(const mode of ['dark','light']){
      await language(lang);
      await theme(mode);
      await tabs.nth(2).click();
      await page.waitForSelector('#map circle');
      await page.selectOption('#paths','');
      await page.click('#fit');
      assert.equal(await page.textContent('#module'),lang==='ru'?'Карта сети':'Network Explorer');
      const capture=async name=>{
        if(!process.argv.includes('--screenshots')) return;
        const out=path.join('docs','shots',lang+'-'+mode);
        fs.mkdirSync(out,{recursive:true});
        await page.mouse.move(1,1);
        await page.screenshot({path:path.join(out,name+'.png'),style:
          '#vpnBadge,#clock{display:none!important}.local:first-child{color:var(--green)}'});
      };
      await page.locator('#map circle[cursor]').nth(1).click();
      await capture('explorer');
      await page.locator('#map circle[cursor]').nth(2).click();
      await capture('node');
      await page.selectOption('#paths','203.0.113.42');
      assert.match(await page.textContent('#counts'),/1 /);
      await capture('filtered');
      await tabs.nth(3).click();
      await page.waitForSelector('#feed .fact');
      if(lang==='en') assert.doesNotMatch(await page.innerText('#feed'),/[а-яё]/i);
      await capture('detective');
      await tabs.nth(4).click();
      await page.fill('#note','');
      await capture('blackbox');
      await tabs.first().click();
      assert.equal(await page.locator('#gameStart.recording').count(),1);
      assert.equal(await page.locator('#tlsLegend button').count(),3);
      if(lang==='en') assert.doesNotMatch(await page.innerText('body'),/[а-яё]/i);
      for(const width of [850,1100,1440]){
        await page.setViewportSize({width,height:900});
        assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),'Overflow '+width);
      }
    }
    // macOS may not have a usable gateway on a tunnel. Unattempted probes
    // and unavailable socket counters must never be shown as loss or zero.
    await language('en');
    const mac=await page.evaluate(()=>{
      const noGateway=[Date.now(),null,null,20,19,21,5,1,true,false,false];
      state={...state, monitoring:false, rows:[noGateway], config:{adapter:'utun0'}};
      render();
      const off=$('statusText').textContent;
      state.monitoring=true;
      render();
      fastState.flow={found:true,process:'Example',endpoint:'192.0.2.1:1234',rxPps:null,txPps:23.53};
      renderFast();
      return {off, status:$('count').textContent, successes:calc([noGateway],0).n,
        loss:calcLoss([noGateway])[0][1],rx:$('flowRx').textContent,tx:$('flowTx').textContent};
    });
    assert.equal(mac.off,'Background probes are off');
    assert.equal(mac.status,'3/3');
    assert.equal(mac.successes,0);
    assert.equal(mac.loss,null);
    assert.match(mac.rx,/^RX —/);
    assert.match(mac.tx,/^TX 23\.5/);
    assert.deepEqual(errors,[]);
    console.log('Dashboard RU/EN, dark/light, navigation and state PASS');
  } finally {await browser.close();}
}
test().catch(error=>{console.error(error);process.exitCode=1;});

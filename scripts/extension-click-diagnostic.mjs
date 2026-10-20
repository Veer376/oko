#!/usr/bin/env node
// Opt-in transport-only diagnostic, restricted to disposable localhost fixtures.
import {createServer} from 'node:http';
import {execFile} from 'node:child_process';
import {promisify} from 'node:util';
import {mkdir,writeFile} from 'node:fs/promises';
import {createRequire} from 'node:module';
import {randomUUID} from 'node:crypto';
import {homedir} from 'node:os';
import {join} from 'node:path';
import {readExtensionToken} from '../dist/extension-credentials.js';
if(!process.argv.includes('--run'))throw Error('Use --run for authorized disposable Chrome fixtures');
const id=randomUUID().slice(0,8),out=join(process.cwd(),'research/evidence/extension-click-diagnostic',id);
await mkdir(out,{recursive:true,mode:0o700});
const events=[],results=[],streams=new Map();let browser;
const http=createServer(async(req,res)=>{
 const u=new URL(req.url,'http://127.0.0.1');
 if(u.pathname==='/alive'){res.setHeader('Content-Type','text/event-stream');res.write('data: {}\n\n');streams.set(u.searchParams.get('lab'),res);req.on('close',()=>streams.delete(u.searchParams.get('lab')));return;}
 if(u.pathname==='/event'){let b='';for await(const c of req)b+=c;events.push(JSON.parse(b));res.end('ok');return;}
 const lab=u.pathname.slice(1);if(!['borrow','own'].includes(lab)){res.writeHead(404);res.end();return;}
 res.setHeader('Content-Type','text/html');res.end(`<!doctype html><meta charset="utf-8"><title>Companion Click ${lab} ${id}</title><h1>Companion Click ${lab} ${id}</h1><label>Draft<input id="draft"></label><button id="add">Add</button><output id="count">0</output><script>
 const lab=${JSON.stringify(lab)},send=(kind)=>fetch('/event',{method:'POST',body:JSON.stringify({lab,kind})});
 window.labFrames=0;function frame(){window.labFrames++;requestAnimationFrame(frame)}requestAnimationFrame(frame);
 draft.oninput=()=>send('input');add.onclick=()=>{count.textContent=Number(count.textContent)+1;send('click')};send('loaded');
 const stream=new EventSource('/alive?lab='+lab);stream.onmessage=e=>{if(JSON.parse(e.data).close){stream.close();window.close();}};
 </script>`);
});
await new Promise(r=>http.listen(0,'127.0.0.1',r));const base='http://127.0.0.1:'+http.address().port;
const pause=ms=>new Promise(r=>setTimeout(r,ms));
try{
 await promisify(execFile)('/usr/bin/open',['-g','-a','Google Chrome',base+'/borrow']);
 const token=await readExtensionToken(join(homedir(),'.config/playwright-extension/chrome.env'));
 process.env.PLAYWRIGHT_MCP_EXTENSION_TOKEN=token;
 const core=createRequire(import.meta.url)('playwright-core/lib/coreBundle');
 ({browser}=await core.tools.createBrowserWithInfo({extension:true,browser:{browserName:'chromium',launchOptions:{}}},{cwd:process.cwd(),clientName:'Companion Click '+id},{browser:'chrome',executablePath:'/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'},{title:'Companion Click '+id,workspaceDir:process.cwd()}));
 delete process.env.PLAYWRIGHT_MCP_EXTENSION_TOKEN;
 const context=browser.contexts()[0],own=await context.newPage();await own.goto(base+'/own');
 console.log(JSON.stringify({id,phase:'awaiting_fixture_group',out}));
 const end=Date.now()+180000;let borrow;
 while(Date.now()<end){borrow=context.pages().find(p=>p.url()===base+'/borrow');if(borrow)break;await pause(250);}
 if(!borrow)throw Error('Disposable borrowed tab not granted');
 for(const [lab,page] of [['own',own],['borrow',borrow]]){
  const state=()=>page.evaluate(()=>({visibility:document.visibilityState,focused:document.hasFocus(),frames:window.labFrames,count:document.getElementById('count').textContent}));
  results.push({lab,before:await state()});
  await page.screenshot({path:join(out,lab+'-before.png')});
  for(const action of ['fill','click']){
   const start=performance.now();try{
    const locator=action==='fill'?page.getByLabel('Draft',{exact:true}):page.getByRole('button',{name:'Add',exact:true});
    const element=await locator.elementHandle({timeout:2000});
    try{if(action==='fill')await element.fill('Scoped diagnostic',{timeout:2000});else await element.click({timeout:2000});}finally{await element.dispose();}
    results.push({lab,action,ok:true,elapsedMs:performance.now()-start});
   }catch(e){results.push({lab,action,ok:false,elapsedMs:performance.now()-start,error:String(e.message).replaceAll(token,'[REDACTED]').replace(/chrome-extension:\/\/\S+/g,'[extension URL omitted]')});}
  }
  await page.screenshot({path:join(out,lab+'-after.png')});
  // Capture only our fixture's geometry and hit target, never unrelated pages.
  results.push({lab,geometry:await page.getByRole('button',{name:'Add',exact:true}).evaluate(el=>{const r=el.getBoundingClientRect();const top=document.elementFromPoint(r.x+r.width/2,r.y+r.height/2);return {rect:{x:r.x,y:r.y,width:r.width,height:r.height},topTag:top?.tagName,topId:top?.id,viewport:{width:innerWidth,height:innerHeight}};})});
  if(lab==='borrow'){
   results.push({lab,afterBaseline:await state()});
   let session;
   try{session=await context.newCDPSession(page);}catch(e){
    results.push({lab,publicCDPFailure:String(e.message).replaceAll(token,'[REDACTED]').replace(/chrome-extension:\/\/\S+/g,'[extension URL omitted]')});
    // Diagnostic only: use the pinned factory's existing exact-tab session.
    // This does not attach a new target or expand the extension's grant.
    const impl=page._connection?.toImpl?.(page),existing=impl?.delegate?._mainFrameSession?._client;
    if(!existing)throw Error('Pinned diagnostic tab-session path unavailable');
    session={send:(...args)=>existing.send(...args),detach:async()=>{}};
   }
   try{
    await session.send('Emulation.setFocusEmulationEnabled',{enabled:true});await pause(100);
    results.push({lab,emulated:await state()});
    // Baseline timeout resolved before input; verify target-side zero before retry.
    if((await state()).count!=='0')throw Error('Baseline had an effect; no retry');
    await page.getByRole('button',{name:'Add',exact:true}).click({timeout:2000});
    results.push({lab,emulatedClick:await state()});
   }finally{await session.send('Emulation.setFocusEmulationEnabled',{enabled:false});await session.detach();}
   results.push({lab,afterRestore:await state()});
   await page.bringToFront();await page.getByRole('button',{name:'Add',exact:true}).click({timeout:2000});
   results.push({lab,foregroundClick:await state()});
  }
 }
}catch(e){results.push({failure:e.name});process.exitCode=1;}
finally{
 // Explicitly close only the adapter-created page. Borrowed fixture asks to close itself.
 for(const p of browser?.contexts()[0]?.pages()??[])if(p.url()===base+'/own')await p.close().catch(()=>{});
 streams.get('borrow')?.write('data: {"close":true}\n\n');await pause(500);
 await browser?.close();for(const res of streams.values())res.end();http.closeAllConnections();await new Promise(r=>http.close(r));
 await writeFile(join(out,'report.json'),JSON.stringify({id,results,events,scope:'Transport-only diagnostic; not MCP acceptance'},null,2),{mode:0o600});
 console.log(JSON.stringify({out,results}));
}

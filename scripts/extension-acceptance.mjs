#!/usr/bin/env node
// Opt-in running-Chrome/local fixture acceptance. No personal page contents retained.
import {createServer as httpServer} from 'node:http';
import {execFile} from 'node:child_process';
import {promisify} from 'node:util';
import {mkdir,writeFile,readFile,copyFile} from 'node:fs/promises';
import {join,dirname} from 'node:path';
import {homedir} from 'node:os';
import {fileURLToPath} from 'node:url';
import {randomUUID,createHash} from 'node:crypto';
import assert from 'node:assert/strict';
import {Client} from '@modelcontextprotocol/sdk/client/index.js';
import {InMemoryTransport} from '@modelcontextprotocol/sdk/inMemory.js';
import {ExtensionBrowserProvider} from '../dist/extension-provider.js';
import {createServer} from '../dist/server.js';

if(!process.argv.includes('--run'))throw new Error('Use --run for disposable localhost tabs in authorized running Chrome');
const root=dirname(dirname(fileURLToPath(import.meta.url))),run=randomUUID(),short=run.slice(0,8);
const hostControlled=process.argv.includes('--host-controlled'),reportName=hostControlled?'extension-host-acceptance':'extension-acceptance';
const out=join(root,'research/evidence',reportName,new Date().toISOString().replaceAll(':','-')+'-'+run);await mkdir(out,{recursive:true});
const workspace=join(root,'build/extension-fixture-runtime');await mkdir(workspace,{recursive:true,mode:0o700});
const checks=[],records=[],events=[],streams=new Map(),cookie='CompanionLab_'+short,secret=randomUUID(),nativeCalls=[];
const prefix='/'+run,clientName='Companion Lab '+short;let serverErrors=0,grantDeadline;
const http=httpServer(async(req,res)=>{
 try{
  const url=new URL(req.url,'http://127.0.0.1'),lab=url.searchParams.get('lab');
  if(!url.pathname.startsWith(prefix+'/')){res.writeHead(404);res.end();return;}
  const authenticated=(req.headers.cookie??'').split(';').map(x=>x.trim()).includes(cookie+'='+secret);
  if(url.pathname.endsWith('/alive')){
   res.setHeader('Content-Type','text/event-stream');res.setHeader('Cache-Control','no-store');res.write('data: {"connected":true}\n\n');
   const set=streams.get(lab)??new Set();set.add(res);streams.set(lab,set);req.on('close',()=>set.delete(res));return;
  }
  if(url.pathname.endsWith('/clear')){res.setHeader('Set-Cookie',`${cookie}=; Max-Age=0; HttpOnly; SameSite=Strict; Path=${prefix}/`);res.end('cleared');return;}
  if(url.pathname.endsWith('/event')&&req.method==='POST'){
   let body='';for await(const chunk of req){body+=chunk;if(body.length>16384)throw new Error('Lab body limit');}
   const item=JSON.parse(body);assert.ok(['borrow','own','recovery'].includes(item.lab));events.push({...item,authenticated,wall:Date.now(),monotonic:performance.now()});res.end('ok');return;
  }
  const name=url.pathname.split('/').at(-1);if(!['borrow','own','recovery'].includes(name)){res.writeHead(404);res.end();return;}
  if(name==='borrow')res.setHeader('Set-Cookie',`${cookie}=${secret}; HttpOnly; SameSite=Strict; Path=${prefix}/`);
  const title=name==='borrow'?'Companion Borrowed Fixture '+short:'Companion Control '+short;
  res.setHeader('Content-Type','text/html');res.end(`<!doctype html><meta charset="utf-8"><title>${title}</title><style>#moving{display:block;margin-top:40px;animation:slide .6s linear infinite}@keyframes slide{from{transform:translateX(0)}to{transform:translateX(200px)}}</style><body><h1>${title}</h1><label>Draft<input id="draft"></label><button id="add">Add</button><output id="count">0</output><button id="moving">Moving target</button><script>
const lab=${JSON.stringify(name)},prefix=${JSON.stringify(prefix)};let count=0;
const send=(kind,value)=>fetch(prefix+'/event',{method:'POST',body:JSON.stringify({lab,kind,value})});
add.onclick=()=>{document.getElementById('count').textContent=++count;send('click',count)};draft.oninput=()=>send('input',draft.value);send('loaded',1);
moving.onclick=()=>send('moving_click',1);document.addEventListener('visibilitychange',()=>send('visibility',document.visibilityState));
let cleaning=false;const source=new EventSource(prefix+'/alive?lab='+lab);source.onmessage=async event=>{const command=JSON.parse(event.data);if(command.cleanup&&!cleaning){cleaning=true;await fetch(prefix+'/clear');await send('cookie_cleared',1);source.close();window.close();}};
addEventListener('pagehide',()=>navigator.sendBeacon(prefix+'/event',JSON.stringify({lab,kind:'pagehide',value:1})));
setInterval(()=>send('heartbeat',1),500);
</script></body>`);
 }catch{serverErrors++;res.writeHead(500);res.end();}
});
await new Promise(r=>http.listen(0,'127.0.0.1',r));const base='http://127.0.0.1:'+http.address().port+prefix;
const executablePath='/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const before=(await promisify(execFile)('/bin/ps',['-axo','pid=,comm='])).stdout.split('\n').filter(line=>line.trim().endsWith(executablePath)).map(line=>Number(line.trim().split(/\s+/)[0]));
const provider=new ExtensionBrowserProvider({executablePath,tokenFile:join(homedir(),'.config/playwright-extension/chrome.env'),workspace,clientName});
const {server,runtime,authority}=createServer({async call(method){nativeCalls.push(method);throw new Error('Native fallback forbidden in this lab');},async revoke(){}},undefined,provider,{hostControlled});
const [ct,st]=InMemoryTransport.createLinkedPair(),client=new Client({name:clientName,version:'0.1.0'},{capabilities:{}});await server.connect(st);await client.connect(ct);
let lease=authority?.begin(run,30*60*1000).lease;
const save=async phase=>writeFile(join(root,'build/extension-acceptance-current.json'),JSON.stringify({run,out,phase,clientName,fixtureTitle:'Companion Borrowed Fixture '+short,base,pid:process.pid,updatedAt:new Date().toISOString(),grantDeadline},null,2)+'\n');
const pause=ms=>new Promise(r=>setTimeout(r,ms));
const wait=async(predicate,timeout=10000)=>{const deadline=performance.now()+timeout;while(performance.now()<deadline){if(predicate())return;await pause(50);}throw new Error('Lab oracle precondition timed out');};
const cell=async(code,{fail=false}={})=>{
 const started=performance.now(),result=await client.callTool({name:'js',arguments:{code,timeout_ms:45000,...(lease?{lease}:{})}},undefined,{timeout:50000});
 records.push({code,elapsedMs:performance.now()-started,result:{...result,content:result.content.map(x=>x.type==='image'?{type:'image',mimeType:x.mimeType}:x)}});
 for(const x of result.content)if(x.type==='image')await writeFile(join(out,'capture-'+randomUUID()+'.png'),Buffer.from(x.data,'base64'));
 assert.equal(Boolean(result.isError),fail,JSON.stringify(result.content));return result;
};
const pass=(scenario,details={})=>{checks.push({scenario,status:'pass',...details});console.log(JSON.stringify(checks.at(-1)));};
let failure,borrowedId;
try{
 // This independent fixture is created before our connection and is never
 // treated as adapter-owned. The extension must grant it before it can be seen.
 await promisify(execFile)('/usr/bin/open',['-g','-a','Google Chrome',base+'/borrow']);
 await wait(()=>events.some(e=>e.lab==='borrow'&&e.kind==='loaded'&&e.authenticated));pass('external-Chrome-fixture-loaded-and-local-session-seeded');
 await cell(`let browser=await cua.getBrowser({id:'chrome'});let own=await cua.createBrowserTab('chrome',${JSON.stringify(base+'/own')});`);
 await wait(()=>events.some(e=>e.lab==='own'&&e.kind==='loaded'&&e.authenticated));pass('actual-profile-local-authentication-reused');
 await cell(`await own.playwright.getByLabel('Draft',{exact:true}).fill('Hello 👋 नमस्ते');await own.playwright.getByRole('button',{name:'Add',exact:true}).click();nodeRepl.write(await own.playwright.domSnapshot());await nodeRepl.emitImage(await own.screenshot({}));`);
 await wait(()=>events.some(e=>e.lab==='own'&&e.kind==='click'));assert.equal(events.filter(e=>e.lab==='borrow'&&['click','input'].includes(e.kind)).length,0);pass('MCP-exact-owned-tab-unicode-input-click-and-capture');
 grantDeadline=new Date(Date.now()+15*60*1000).toISOString();await save('awaiting_borrowed_tab_grant');
 console.log(JSON.stringify({phase:'awaiting_borrowed_tab_grant',clientName,fixtureTitle:'Companion Borrowed Fixture '+short,out}));
 const deadline=performance.now()+15*60*1000;
 while(performance.now()<deadline){
  const result=await cell(`nodeRepl.write((await browser.user.openTabs()).filter(t=>t.url===${JSON.stringify(base+'/borrow')}).map(t=>({id:t.id,owned:t.owned})));`);
  const matches=JSON.parse(result.content.filter(x=>x.type==='text').at(-1).text);
  if(matches.length===1){assert.equal(matches[0].owned,false);borrowedId=matches[0].id;break;}await pause(1500);
 }
 if(!borrowedId)throw new Error('Borrowed tab was not granted to this extension connection; no existing-tab input attempted');
 pass('existing-tab-visible-only-after-extension-grant');
 await cell(`let borrowed=await browser.tabs.get(${JSON.stringify(borrowedId)});await borrowed.playwright.getByRole('button',{name:'Add',exact:true}).click();`,{fail:true});
 assert.equal(events.filter(e=>e.lab==='borrow'&&e.kind==='click').length,0);pass('unclaimed-borrowed-input-refuses');
 await cell(`let claimed=await browser.user.claimTab(${JSON.stringify(borrowedId)});await claimed.playwright.getByLabel('Draft',{exact:true}).fill('Claimed existing Chrome tab');`);
 await wait(()=>events.some(e=>e.lab==='borrow'&&e.kind==='input'));pass('explicit-claim-fills-existing-tab');
 await cell(`await claimed.playwright.getByRole('button',{name:'Add',exact:true}).click();`);
 await wait(()=>events.some(e=>e.lab==='borrow'&&e.kind==='click'));assert.equal(events.filter(e=>e.lab==='borrow'&&e.kind==='click').length,1);pass('explicit-claim-controls-existing-tab');
 await cell('await claimed.close()',{fail:true});assert.ok(streams.get('borrow')?.size);pass('borrowed-close-refuses-and-physical-tab-survives');
 await cell('await own.close()');
 const abort=new AbortController(),eventStart=events.length,retirementBefore=runtime.nativeRetirement,connectionWorker=provider.current.worker;
 let finished=false;
 const pending=client.callTool({name:'js',arguments:{code:`await claimed.playwright.getByRole('button',{name:'Moving target',exact:true}).click({timeoutMs:10000});await claimed.playwright.getByRole('button',{name:'Add',exact:true}).click();`,timeout_ms:15000,...(lease?{lease}:{})}},undefined,{signal:abort.signal,timeout:20000});
 // Observe tab-scoped visibility emulation before cancelling. A missing locator
 // would never enter the pointer lease and would not exercise this cleanup.
 pending.then(()=>{finished=true;},()=>{finished=true;});
 await wait(()=>events.slice(eventStart).some(e=>e.lab==='borrow'&&e.kind==='visibility'&&e.value==='visible'));
 assert.equal(finished,false);
 if(authority){
  const stopped=authority.end(lease,'stop');assert.equal((await pending).isError,true);assert.equal((await stopped).cleanup,'confirmed');
 }else{abort.abort();await assert.rejects(pending);}
 await wait(()=>runtime.nativeRetirement!==retirementBefore&&runtime.nativeCleanup==='idle'&&!runtime.active);
 assert.equal(connectionWorker.exitCode,0);
 const ended=performance.now();await wait(()=>events.some(e=>e.lab==='borrow'&&e.kind==='heartbeat'&&e.monotonic>ended));assert.equal(events.filter(e=>e.lab==='borrow'&&e.kind==='click').length,1);assert.equal(events.filter(e=>e.kind==='moving_click').length,0);assert.ok(streams.get('borrow')?.size);
 await wait(()=>events.slice(eventStart).some(e=>e.lab==='borrow'&&e.kind==='visibility'&&e.value==='hidden'));
 pass(hostControlled?'host-Stop-active-pointer-lease-detaches-restores-hidden-and-fences-chained-input':'MCP-cancel-active-pointer-lease-detaches-restores-hidden-and-fences-chained-input');
 if(authority){
  const oldLease=lease;lease=authority.begin(run+'-recovery',10*60*1000).lease;
  const stale=await client.callTool({name:'js',arguments:{lease:oldLease,code:'await cua.listBrowsers();'}});assert.equal(stale.isError,true);pass('retired-host-capability-refuses-after-fresh-grant');
 }
 await cell(`let browser=await cua.getBrowser({id:'chrome'});let recovery=await cua.createBrowserTab('chrome',${JSON.stringify(base+'/recovery')});`);
 await wait(()=>events.some(e=>e.lab==='recovery'&&e.kind==='loaded'&&e.authenticated));pass('fresh-connection-keeps-existing-profile-authentication');
 await cell(`await cua.getTab(${JSON.stringify(borrowedId)},{browser:'chrome'});`,{fail:true});pass('old-generation-tab-handle-refuses');
 // Fixture-only SSE cleanup clears the random-path test cookie and asks the
 // disposable borrowed page to close itself; production borrowed-close stays refused.
 for(const response of streams.get('borrow')??[])response.write('data: {"cleanup":true}\n\n');
 await wait(()=>!streams.get('borrow')?.size);await wait(()=>events.some(e=>e.lab==='borrow'&&e.kind==='cookie_cleared'&&!e.authenticated));pass('fixture-cookie-expiration-and-SSE-disconnect');
 await cell('await recovery.close()');await client.close();await runtime.close();
 const after=(await promisify(execFile)('/bin/ps',['-axo','pid=,comm='])).stdout.split('\n').filter(line=>line.trim().endsWith(executablePath)).map(line=>Number(line.trim().split(/\s+/)[0]));
 assert.deepEqual(after,before);assert.equal(nativeCalls.length,0);assert.equal(serverErrors,0);pass('Chrome-process-preserved-and-no-native-fallback');
}catch(error){failure=String(error.stack??error);process.exitCode=1;}
finally{
 await save('cleaning_up');
 // Close only this run's known created handle while its generation is alive.
 // Never reconnect or use the production borrowed-close path for lab cleanup.
 if(failure)try{await cell(`if(typeof own!=='undefined')try{await own.close();}catch{}`);}catch{}
 try{await client.close();await runtime.close();}catch{failure=(failure??'')+'\nconnection cleanup unconfirmed';process.exitCode=1;}
 // Keep HTTP alive until fixture cleanup can fetch /clear and report pagehide.
 // Ending SSE and HTTP immediately used to strand both disposable tabs.
 const cleanupLabs=[...streams].filter(([,set])=>set.size).map(([lab])=>lab);
 for(const set of streams.values())for(const response of set)response.write('data: {"cleanup":true}\n\n');
 try{await wait(()=>cleanupLabs.every(lab=>events.some(e=>e.lab===lab&&e.kind==='cookie_cleared'&&!e.authenticated)&&!streams.get(lab)?.size),5000);}catch{/* Report incomplete cleanup rather than treating it as a product pass. */}
 const cleanup=cleanupLabs.map(lab=>({lab,cookieCleared:events.some(e=>e.lab===lab&&e.kind==='cookie_cleared'&&!e.authenticated),pagehideObserved:events.some(e=>e.lab===lab&&e.kind==='pagehide')}));
 for(const set of streams.values())for(const response of set)response.end();
 http.closeAllConnections();await new Promise(r=>http.close(r));
 const hostCleanup=await authority?.disconnect();
 const report={run,date:new Date().toISOString(),checks,failure,cleanup,hostControlled,hostCleanup,scope:'Candidate-only MCP in-memory transport → supervised extension process → running Chrome → disposable localhost targets',limitations:['No personal website contents/authentication values inspected; profile reuse uses a synthetic HttpOnly cookie','Inventory is extension-granted tabs, not every profile tab','Claims record client selection, not separate human/host authorization','Local retirement proves workflows drained and CDP disconnected; delivered effects may remain unknown','Host-controlled variant invokes the trusted authority owner directly; inherited-pipe transport is tested separately with actual subprocesses','Chrome foreground behavior and signed Companion Stop are unestablished','No paired reference/latency gate'],events,nativeCalls};
 await writeFile(join(out,'report.json'),JSON.stringify(report,null,2)+'\n');await writeFile(join(out,'transcript.json'),JSON.stringify(records,null,2)+'\n');
 for(const file of ['src/browser-provider.ts','src/browser-contract.ts','src/browser-facade.ts','src/extension-provider.ts','src/extension-worker.ts','src/extension-credentials.ts','src/extension-focus.ts','src/host-authority.ts','src/host-channel.ts','src/runtime.ts','src/server.ts','scripts/extension-acceptance.mjs','package-lock.json']){const target=join(out,'sources',file);await mkdir(dirname(target),{recursive:true});await copyFile(join(root,file),target);}
 const hashes={};for(const file of ['report.json','transcript.json'])hashes[file]=createHash('sha256').update(await readFile(join(out,file))).digest('hex');await writeFile(join(out,'artifact-manifest.json'),JSON.stringify(hashes,null,2)+'\n');
 await writeFile(join(root,'research',reportName+'.json'),JSON.stringify({...report,evidence:out},null,2)+'\n');await save(failure?'failed':'complete');console.log(JSON.stringify({evidence:out,checks:checks.length,failure,cleanup,hostCleanup}));
}

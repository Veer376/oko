#!/usr/bin/env node
// Explicit opt-in: a fresh headless browser process, localhost labs, no personal profile.
import {createServer as httpServer} from 'node:http';
import {mkdir,writeFile,readFile,chmod,copyFile} from 'node:fs/promises';
import {createHash,randomUUID} from 'node:crypto';
import {dirname,join} from 'node:path';
import {fileURLToPath} from 'node:url';
import assert from 'node:assert/strict';
import {Client} from '@modelcontextprotocol/sdk/client/index.js';
import {InMemoryTransport} from '@modelcontextprotocol/sdk/inMemory.js';
import {createServer} from '../dist/server.js';
import {IsolatedBrowserProvider,isolatedBrowserId} from '../dist/browser-provider.js';

if(!process.argv.includes('--run'))throw new Error('Use --run for an owned isolated Chromium/localhost lab');
const index=process.argv.indexOf('--executable');
if(index<0||!process.argv[index+1])throw new Error('Pass --executable ABSOLUTE_CHROMIUM_EXECUTABLE');
const executablePath=process.argv[index+1],root=dirname(dirname(fileURLToPath(import.meta.url)));
const out=join(root,'research/evidence/browser-isolated',new Date().toISOString().replaceAll(':','-')+'-'+randomUUID());await mkdir(out,{recursive:true});
const oracle={a:[],b:[],next:[]},requests=[],checks=[],nativeCalls=[],transcript=[];
const server=httpServer(async(req,res)=>{
 try{
  const url=new URL(req.url,'http://127.0.0.1');
  if(url.pathname==='/effect'&&req.method==='POST'){
   const chunks=[];for await(const chunk of req){chunks.push(chunk);if(chunks.reduce((n,c)=>n+c.length,0)>16384)throw new Error('oversized lab request');}
   const event=JSON.parse(Buffer.concat(chunks).toString());assert.ok(Object.hasOwn(oracle,event.lab));
   oracle[event.lab].push({...event,observedWall:Date.now(),observedMonotonic:performance.now()});res.end('ok');return;
  }
  if(url.pathname==='/empty'){res.setHeader('Content-Type','text/html');res.end('<body>Empty lab</body>');return;}
  const lab=url.pathname.split('/').at(-1);if(!Object.hasOwn(oracle,lab)){res.writeHead(404);res.end();return;}
  res.setHeader('Content-Type','text/html');res.end(`<!doctype html><meta charset="utf-8"><title>Same lab title</title><body><h1>Lab ${lab}</h1><label>Draft<input id="draft"></label><button id="add">Add</button><div id="count">0</div><div id="shadow"></div><script>
const lab=${JSON.stringify(lab)};let count=0;const send=(kind,value)=>fetch('/effect',{method:'POST',body:JSON.stringify({lab,kind,value})});
add.onclick=()=>{document.getElementById('count').textContent=++count;send('click',count)};draft.oninput=()=>send('input',draft.value);
const shadow=document.getElementById('shadow').attachShadow({mode:'open'});shadow.innerHTML='<button>Shadow control</button>';shadow.querySelector('button').onclick=()=>send('shadow',1);
send('loaded',location.pathname);</script></body>`);
 }catch(error){requests.push(String(error));res.writeHead(500);res.end();}
});
await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));const base='http://127.0.0.1:'+server.address().port;
const browser=new IsolatedBrowserProvider({executablePath});
const {server:mcp,runtime}=createServer({async call(method){nativeCalls.push(method);throw new Error('Native route forbidden in browser lab');}},undefined,browser);
const client=new Client({name:'browser-acceptance',version:'0.1.0'},{capabilities:{}});const [ct,st]=InMemoryTransport.createLinkedPair();await mcp.connect(st);await client.connect(ct);
const wait=async predicate=>{for(let i=0;i<150;i++){if(predicate())return;await new Promise(r=>setTimeout(r,20));}throw new Error('Independent lab oracle timeout');};
const cell=async(code,{fail=false,timeout=15000}={})=>{
 const started=performance.now();const result=await client.callTool({name:'js',arguments:{code,timeout_ms:timeout}},undefined,{timeout:timeout+5000});
 const outputs=[];
 for(const block of result.content??[])if(block.type==='image'){
  const name='capture-'+randomUUID()+'.png',bytes=Buffer.from(block.data,'base64');await writeFile(join(out,name),bytes);outputs.push({file:name,sha256:createHash('sha256').update(bytes).digest('hex')});
 }
 transcript.push({code,started,finished:performance.now(),result:{...result,content:result.content.map(x=>x.type==='image'?{type:'image',mimeType:x.mimeType}:x)},outputs});
 assert.equal(Boolean(result.isError),fail,JSON.stringify(result.content));return result;
};
const pass=(scenario,details={})=>{checks.push({scenario,status:'pass',...details});process.stdout.write(JSON.stringify(checks.at(-1))+'\n');};
let failure;
try{
 await cell(`let browser=await cua.getBrowser({id:${JSON.stringify(isolatedBrowserId)}});let a=await cua.createBrowserTab(${JSON.stringify(isolatedBrowserId)},${JSON.stringify(base+'/lab/a')});let b=await cua.createBrowserTab(${JSON.stringify(isolatedBrowserId)},${JSON.stringify(base+'/lab/b')});nodeRepl.write(await browser.tabs.list());`);
 await wait(()=>oracle.a.some(x=>x.kind==='loaded')&&oracle.b.some(x=>x.kind==='loaded'));
 pass('MCP-owned-two-tab-inventory');
 await cell(`await a.playwright.getByLabel('Draft',{exact:true}).fill('Hello 👋 नमस्ते');await a.playwright.getByRole('button',{name:'Add',exact:true}).click();`);
 await wait(()=>oracle.a.some(x=>x.kind==='click'));
 assert.equal(oracle.a.filter(x=>x.kind==='click').length,1);assert.equal(oracle.b.filter(x=>x.kind==='click'||x.kind==='input').length,0);
 assert.ok(oracle.a.some(x=>x.kind==='input'&&x.value==='Hello 👋 नमस्ते'));pass('exact-tab-unicode-fill-and-trusted-click',{oracle:structuredClone(oracle)});
 await cell(`await a.playwright.getByRole('button',{name:'Shadow control',exact:true}).click();nodeRepl.write(await a.playwright.domSnapshot());await nodeRepl.emitImage(await a.screenshot({fullPage:false}));`);
 await wait(()=>oracle.a.some(x=>x.kind==='shadow'));pass('open-shadow-root-and-ARIA-screenshot');
 await cell(`let old=a.playwright.getByRole('button',{name:'Add',exact:true});await a.goto(${JSON.stringify(base+'/lab/next')});`);
 await cell('await old.click()',{fail:true});await new Promise(r=>setTimeout(r,100));assert.equal(oracle.next.filter(x=>x.kind==='click').length,0);pass('stale-document-input-refuses');
 await cell(`await a.playwright.getByRole('button',{name:'Add',exact:true}).click();`);await wait(()=>oracle.next.some(x=>x.kind==='click'));pass('fresh-document-input');
 // A locator waiting for a control may not re-resolve into the page navigated externally.
 await cell(`let waiting=a.playwright.getByRole('button',{name:'Add',exact:true});await a.goto(${JSON.stringify(base+'/empty')});let absent=a.playwright.getByRole('button',{name:'Add',exact:true});`);
 const record=[...browser.current.tabs.values()].find(t=>t.page.url()===base+'/empty');assert.ok(record);
 const navigation=setTimeout(()=>void record.page.goto(base+'/lab/next').catch(()=>{}),100);
 await cell('await absent.click({timeoutMs:1500})',{fail:true});clearTimeout(navigation);
 await wait(()=>oracle.next.filter(x=>x.kind==='loaded').length===2);await new Promise(r=>setTimeout(r,100));
 assert.equal(oracle.next.filter(x=>x.kind==='click').length,1);pass('navigation-during-locator-wait-does-not-hit-replacement');
 await cell('await b.close()');await cell(`await b.playwright.getByRole('button',{name:'Add'}).click()`,{fail:true});pass('closed-tab-refuses');
 // Stalled action: client cancellation must close the owned process and fence a chained mutation.
 await cell(`await a.playwright.domSnapshot();let oldTabId=a.id;`);
 const oldBrowser=browser.current.browser,abort=new AbortController();
 const pending=client.callTool({name:'js',arguments:{code:`await a.playwright.getByRole('button',{name:'Never appears'}).click({timeoutMs:10000});await a.playwright.getByRole('button',{name:'Add'}).click();`,timeout_ms:15000}},undefined,{signal:abort.signal,timeout:20000});
 await new Promise(r=>setTimeout(r,120));abort.abort();await assert.rejects(pending);
 await wait(()=>!oldBrowser.isConnected()&&runtime.nativeCleanup==='idle');assert.equal(oracle.next.filter(x=>x.kind==='click').length,1);pass('MCP-cancel-retires-owned-process-and-fences-followup');
 await cell(`let browser=await cua.getBrowser({id:${JSON.stringify(isolatedBrowserId)}});let fresh=await browser.tabs.new();nodeRepl.write(fresh.id);`);
 assert.notEqual(browser.current.browser,oldBrowser);pass('fresh-browser-generation-recovery');
 const finalBrowser=browser.current.browser;await client.close();await runtime.close();assert.equal(finalBrowser.isConnected(),false);assert.equal(nativeCalls.length,0);assert.deepEqual(requests,[]);pass('disconnect-cleanup-and-no-native-fallback');
}catch(error){failure=String(error.stack??error);process.exitCode=1;}
finally{
 try{await client.close();await runtime.close();}catch(error){failure=(failure??'')+'\ncleanup: '+String(error);process.exitCode=1;}
 await new Promise(resolve=>server.close(resolve));
 const report={date:new Date().toISOString(),executablePath,checks,failure,scope:'Candidate-only headless Chromium/local HTTP fixtures through MCP. No reference comparison or host Stop claim.',limitations:['Main-document ARIA snapshot is an intentional representation gap; expanded frame DOM unavailable','No installed-extension/profile attach, dialogs, clipboard, headed background-focus, native browser AX, preview or audio','No ten/thirty paired acceptance or performance distribution'],oracle,nativeCalls};
 await writeFile(join(out,'report.json'),JSON.stringify(report,null,2)+'\n');await writeFile(join(out,'transcript.json'),JSON.stringify(transcript,null,2)+'\n');
 const manifest={};
 for(const file of ['src/browser-contract.ts','src/browser-facade.ts','src/browser-provider.ts','src/runtime.ts','src/facade.ts','src/contract.ts','src/diagnostics.ts','src/server.ts','scripts/browser-acceptance.mjs','package-lock.json']){
  const bytes=await readFile(join(root,file));manifest[file]=createHash('sha256').update(bytes).digest('hex');const target=join(out,'sources',file);await mkdir(dirname(target),{recursive:true});await copyFile(join(root,file),target);await chmod(target,0o444);
 }
 await writeFile(join(out,'source-manifest.json'),JSON.stringify(manifest,null,2)+'\n');
 await writeFile(join(root,'research/browser-isolated-acceptance.json'),JSON.stringify({...report,evidence:out},null,2)+'\n');
 process.stdout.write(JSON.stringify({evidence:out,checks:checks.length,failure})+'\n');
}

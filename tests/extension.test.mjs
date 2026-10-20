import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,writeFile,chmod,symlink,rm} from 'node:fs/promises';
import {join} from 'node:path';
import {tmpdir} from 'node:os';
import {EventEmitter} from 'node:events';
import {readExtensionToken} from '../dist/extension-credentials.js';
import {ExtensionBrowserProvider} from '../dist/extension-provider.js';
import {PlaywrightBrowserProvider} from '../dist/browser-provider.js';
import {NoDispatchError} from '../dist/contract.js';
const context=()=>({operationId:'extension-test',generation:1,signal:new AbortController().signal});
const config={executablePath:'/definitely-not-running-Chrome',tokenFile:'/unused/token',workspace:'/unused/workspace',clientName:'Companion isolated test'};
const readCall=(tab,document,action='click')=>({operation:'locator',tab,document,steps:[{kind:'locator',value:'button'}],action});
function attachedFake(){
 const pages=[],context=new EventEmitter();let disconnects=0,newContexts=0,initScripts=0,inputs=0,physicalCloses=0;
 const makePage=()=>{
  const page=new EventEmitter();let closed=false;const frame={};page.mainFrame=()=>frame;page.url=()=>'http://fixture.invalid/lab';page.title=async()=>'Disposable fixture';page.isClosed=()=>closed;
  page.addInitScript=async()=>{initScripts++;};page.locator=()=>({nth(){},ariaSnapshot:async()=>'- button Add',elementHandle:async()=>({async click(){inputs++;},async dispose(){}})});
  page.close=async()=>{closed=true;physicalCloses++;page.emit('close');};pages.push(page);return page;
 };
 const borrowed=makePage();context.pages=()=>pages;context.newPage=async()=>{const page=makePage();context.emit('page',page);return page;};
 const browser={contexts:()=>[context],isConnected:()=>disconnects===0,async close(){disconnects++;},async newContext(){newContexts++;throw new Error('Shared context must not be replaced');}};
 return {browser,context,borrowed,pages,stats:()=>({disconnects,newContexts,initScripts,inputs,physicalCloses})};
}
test('credential loader accepts the existing env format without changing it; rejects broad modes/symlinks/malformed content',async t=>{
 const root=await mkdtemp(join(tmpdir(),'companion-token-test-'));t.after(()=>rm(root,{recursive:true,force:true}));const path=join(root,'chrome.env'),token='A'.repeat(43);
 await writeFile(path,`# local fixture\nexport PLAYWRIGHT_MCP_EXTENSION_TOKEN='${token}'\n`,{mode:0o600});assert.equal(await readExtensionToken(path),token);
 await chmod(path,0o644);await assert.rejects(readExtensionToken(path),/Private owned/);await chmod(path,0o600);
 const link=join(root,'link');await symlink(path,link);await assert.rejects(readExtensionToken(link));
 for(const value of [`PLAYWRIGHT_MCP_EXTENSION_TOKEN=${token}\nOTHER=secret`, 'PLAYWRIGHT_MCP_EXTENSION_TOKEN=short']){await writeFile(path,value);await assert.rejects(readExtensionToken(path),error=>!error.message.includes(token)&&!error.message.includes('secret'));}
});
test('extension tab inventory uses existing context, borrowed input requires claim, borrowed close never reaches transport',async t=>{
 const fake=attachedFake(),provider=new PlaywrightBrowserProvider({id:'chrome',mode:'extension',connect:async()=>({browser:fake.browser,context:fake.context})});t.after(()=>provider.close());
 const tabs=await provider.call({operation:'tabs',browser:'chrome'},context());assert.equal(tabs.length,1);assert.equal(tabs[0].owned,false);assert.equal(tabs[0].claimed,false);
 const tab=tabs[0];await assert.rejects(provider.call(readCall(tab.id,tab.document),context()),/requires.*claimTab/);
 const claimed=await provider.call({operation:'claim',tab:tab.id},context());assert.equal(claimed.owned,false);assert.equal(claimed.claimed,true);
 await provider.call(readCall(tab.id,claimed.document),context());await assert.rejects(provider.call({operation:'close',tab:tab.id},context()),/cannot be closed/);
 assert.deepEqual(fake.stats(),{disconnects:0,newContexts:0,initScripts:0,inputs:1,physicalCloses:0});
 await provider.revoke();assert.equal(fake.borrowed.isClosed(),false);assert.equal(fake.stats().disconnects,1);
});
test('created Chrome tabs alone receive the compatibility marker; retirement preserves physical pages and invalidates handles',async()=>{
 const fake=attachedFake(),p=new PlaywrightBrowserProvider({id:'chrome',mode:'extension',connect:async()=>({browser:fake.browser,context:fake.context})});
 const own=await p.call({operation:'new',browser:'chrome'},context());assert.equal(own.owned,true);assert.equal(fake.stats().initScripts,1);await p.close();
 assert.equal(fake.pages.every(page=>!page.isClosed()),true);await assert.rejects(p.call({operation:'bind',tab:own.id},context()),NoDispatchError);assert.equal(fake.stats().newContexts,0);
});
test('provider retains exact-tab preparation through input completion and fences failed restoration',async()=>{
 const fake=attachedFake(),events=[];
 const p=new PlaywrightBrowserProvider({id:'chrome',mode:'extension',connect:async()=>({browser:fake.browser,context:fake.context,preparePointerInput:async(page,validate)=>{
  assert.equal(page,fake.borrowed);validate();events.push('prepare');
  return async()=>{assert.equal(fake.stats().inputs,1);events.push('restore');throw Error('cleanup unconfirmed');};
 }})});
 const [tab]=await p.call({operation:'tabs',browser:'chrome'},context());await p.call({operation:'claim',tab:tab.id},context());
 await assert.rejects(p.call(readCall(tab.id,tab.document),context()),/cleanup unconfirmed/);assert.deepEqual(events,['prepare','restore']);
 await assert.rejects(p.call({operation:'tabs',browser:'chrome'},context()),/fenced/);await p.close();assert.equal(fake.borrowed.isClosed(),false);
});
test('extension filters internal/credential connection pages out of its inventory and refuses exact access',async t=>{
 const fake=attachedFake();fake.borrowed.url=()=>'chrome-extension://fixture/connect.html?token=SHOULD_NOT_ESCAPE';
 const p=new PlaywrightBrowserProvider({id:'chrome',mode:'extension',connect:async()=>({browser:fake.browser,context:fake.context})});t.after(()=>p.close());
 assert.deepEqual(await p.call({operation:'tabs',browser:'chrome'},context()),[]);
 const id=[...p.current.tabs.keys()][0];await assert.rejects(p.call({operation:'bind',tab:id},context()),/outside|closed or foreign/);
});
test('sidecar inventory/select do not connect or load credentials; no isolated/browser fallback',async t=>{
 const p=new ExtensionBrowserProvider(config);t.after(()=>p.close());assert.equal((await p.call({operation:'list'},context()))[0].type,'extension');assert.equal(p.current,undefined);
 await assert.rejects(p.call({operation:'select',id:'chromium-isolated'},context()),NoDispatchError);assert.equal(p.current,undefined);
 const aborted=new AbortController();aborted.abort();await assert.rejects(p.call({operation:'tabs',browser:'chrome'},{...context(),signal:aborted.signal}),NoDispatchError);assert.equal(p.current,undefined);
});
test('sidecar refuses a nonrunning configured browser without launching, then confirms local retirement',async()=>{
 const p=new ExtensionBrowserProvider(config);await assert.rejects(p.call({operation:'tabs',browser:'chrome'},context()),/Chrome is not running/);const worker=p.current.worker;
 await p.close();assert.notEqual(worker.exitCode,null);assert.equal(p.current,undefined);
});
test('sidecar crash remains fenced without a graceful retirement acknowledgement',async()=>{
 const p=new ExtensionBrowserProvider(config),connection=p.connection();await connection.ready;connection.worker.kill('SIGKILL');await connection.exit;
 await assert.rejects(p.call({operation:'tabs',browser:'chrome'},context()),NoDispatchError);await assert.rejects(p.revoke(),/unconfirmed/);await assert.rejects(p.close(),/unconfirmed/);
});

test('real stdio server existing mode refuses nonrunning Chrome and EOF retires the connection process',async t=>{
 const {Client}=await import('@modelcontextprotocol/sdk/client/index.js');
 const {StdioClientTransport}=await import('@modelcontextprotocol/sdk/client/stdio.js');
 const {execFile}=await import('node:child_process');const {promisify}=await import('node:util');
 const root=await mkdtemp(join(tmpdir(),'companion-extension-stdio-'));t.after(()=>rm(root,{recursive:true,force:true}));
 const transport=new StdioClientTransport({command:process.execPath,args:[new URL('../dist/server.js',import.meta.url).pathname],env:{PATH:process.env.PATH,HOME:process.env.HOME,TMPDIR:process.env.TMPDIR,COMPANION_CUA_HOME:root,COMPANION_CUA_APP:'/unused.app',COMPANION_CUA_BINARY:'/unused/bin',COMPANION_CUA_BROWSER_MODE:'existing',COMPANION_CUA_BROWSER_EXECUTABLE:'/definitely-not-running-Chrome',COMPANION_CUA_EXTENSION_TOKEN_FILE:'/unused/token'},stderr:'pipe'});
 const client=new Client({name:'extension-stdio-test',version:'1.0.0'},{capabilities:{}});t.after(()=>client.close());await client.connect(transport);
 const result=await client.callTool({name:'js',arguments:{code:'let browser=await cua.getBrowser({id:"chrome"});await browser.user.openTabs();'}});
 assert.equal(result.isError,true);assert.match(result.content.map(x=>x.text??'').join('\n'),/Chrome is not running/);assert.deepEqual(result.structuredContent.nativeCalls,[]);assert.equal(result.structuredContent.outcome,'failed');
 const processes=(await promisify(execFile)('/bin/ps',['-axo','pid=,ppid='])).stdout.trim().split('\n').map(line=>line.trim().split(/\s+/).map(Number));
 const childPids=processes.filter(([,parent])=>parent===transport.pid).map(([pid])=>pid);assert.ok(childPids.length>=2);
 await client.close();
 for(let i=0;i<100;i++){
  const alive=childPids.filter(pid=>{try{process.kill(pid,0);return true;}catch{return false;}});
  if(!alive.length)return;await new Promise(r=>setTimeout(r,20));
 }
 assert.fail('Server left evaluator or extension child alive after EOF');
});

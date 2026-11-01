#!/usr/bin/env node
// Explicit disposable browser lab. Uses real Playwright/CDP with the extension
// executor's Chrome API boundary supplied by this harness. This does NOT prove
// native-messaging registration or MV3/real chrome.tabs integration.
import assert from 'node:assert/strict';
import {createServer} from 'node:http';
import {mkdtemp,writeFile,readFile,readdir,rm,mkdir} from 'node:fs/promises';
import {randomUUID} from 'node:crypto';
import {chromium} from 'playwright-core';
import WebSocket from 'ws';
import {Runtime} from '../dist/runtime.js';
import {PairedExtensionBrowserProvider} from '../dist/paired-extension-provider.js';
import {ExtensionExecutor} from '../browser-extension/executor.js';
if(!process.argv.includes('--run'))throw Error('Use --run for the disposable Chrome lab');
const root=await mkdtemp('/private/tmp/companion-browser-engine-lab-'),profileId=randomUUID(),extensionId='abcdefghijklmnopabcdefghijklmnop';
await writeFile(root+'/config.json',JSON.stringify({version:1,root,extensionId,pairedProfileId:profileId}),{mode:0o600});
const events=()=>{const listeners=new Set();return {addListener:f=>listeners.add(f),removeListener:f=>listeners.delete(f),emit:(...args)=>{for(const f of listeners)f(...args);}};};
const server=createServer((req,res)=>{res.setHeader('Content-Type','text/html');res.end('<!doctype html><title>Identical fixture</title><label>Name <input id=name></label><button id=save onclick="window.clicks++;document.querySelector(\'#count\').textContent=window.clicks">Save</button><output id=count>0</output><script>window.clicks=0</script>');});
await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));const url='http://127.0.0.1:'+server.address().port+'/fixture';
let browser,runtime,timer,executor;const sockets=new Map(),pages=new Map(),sessions=new Map(),checks=[];let active=1,failure;
try{
 browser=await chromium.launch({executablePath:'/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',headless:true,chromiumSandbox:true,handleSIGINT:false,handleSIGTERM:false,handleSIGHUP:false});
 const context=await browser.newContext({viewport:{width:900,height:650}});
 for(const id of [1,2]){const p=await context.newPage();await p.goto(url);pages.set(id,p);}
 const onEvent=events(),onDetach=events();
 const metadata=async id=>({id,windowId:7,title:await pages.get(id).title(),url:pages.get(id).url(),active:id===active});
 const chrome={windows:{getAll:async()=>[{id:7,type:'normal',focused:false}],getLastFocused:async()=>({id:7,type:'normal',focused:false}),onFocusChanged:events()},tabs:{query:async query=>Promise.all([...pages.keys()].filter(id=>!query.active||id===active).map(metadata)),get:metadata,onActivated:events(),onRemoved:events(),onReplaced:events()},debugger:{onEvent,onDetach,
  async attach({tabId}){if(sessions.has(tabId))throw Error('Debugger busy');const s=await context.newCDPSession(pages.get(tabId));sessions.set(tabId,s);s._channel.on('event',({method,params})=>onEvent.emit({tabId},method,params));},
  async detach({tabId}){const s=sessions.get(tabId);if(!s)throw Error('No debugger');await s.detach();sessions.delete(tabId);},
  async sendCommand({tabId,sessionId},method,params){if(sessionId)throw Error('Nested frame transport is outside this lab');return sessions.get(tabId).send(method,params);}
 }};
 executor=new ExtensionExecutor(chrome,profileId);
 timer=setInterval(async()=>{try{for(const file of await readdir(root+'/connections').catch(()=>[])){const record=JSON.parse(await readFile(root+'/connections/'+file,'utf8'));if(sockets.has(record.id))continue;const ws=new WebSocket(record.endpoint,{origin:'chrome-extension://'+extensionId});sockets.set(record.id,ws);let ready=false;
  ws.on('error',()=>{});ws.on('open',()=>ws.send(JSON.stringify({type:'hello',version:1,profileId,secret:record.secret})));
  ws.on('message',async data=>{const message=JSON.parse(data.toString());if(!ready){assert.equal(message.type,'ready');executor.register(record.id,value=>ws.send(JSON.stringify(value)));ready=true;return;}try{const result=await executor.dispatch(record.id,message);if(ws.readyState===1)ws.send(JSON.stringify({id:message.id,result}));}catch(error){if(ws.readyState===1)ws.send(JSON.stringify({id:message.id,error:{code:error.code??'failed'}}));}});
  ws.on('close',()=>void executor.disconnect(record.id).catch(()=>{}));
 }}catch{}},30);
 runtime=new Runtime({async call(){return[];},async revoke(){},async close(){}},undefined,new PairedExtensionBrowserProvider({root,extensionId,profileId}));
 const cell=async code=>{const r=await runtime.execute(code,20000);if(r.isError)throw Error(JSON.stringify(r.content));return r;};
 await cell('var b=await cua.getBrowser({id:"chrome"});var tabs=await b.tabs.list();nodeRepl.write(tabs.length)');checks.push('metadata inventory over authenticated relay');
 await cell('var tab=await b.tabs.current();var marker=41;');checks.push('one-cell current acquisition plus real Playwright ARIA observation');
 active=2;
 await cell('await tab.playwright.getByRole("textbox",{name:"Name"}).fill("नमस्ते exact A");await tab.playwright.getByRole("button",{name:"Save",exact:true}).click();nodeRepl.write(marker+1);');
 assert.equal(await pages.get(1).locator('#name').inputValue(),'नमस्ते exact A');assert.equal(await pages.get(1).locator('#count').innerText(),'1');assert.equal(await pages.get(2).locator('#name').inputValue(),'');checks.push('real DOM actions remain pinned after selection switch and duplicate URL');
 const r=await cell('await nodeRepl.emitImage(await tab.screenshot());');assert.ok(r.content.some(c=>c.type==='image'));checks.push('real screenshot through persistent evaluator');
 await runtime.reset();await runtime.settle();assert.equal(sessions.size,0);checks.push('reset drains and detaches exact debugger sessions');
 const cleared=await cell('nodeRepl.write(typeof tab+":"+typeof marker)');assert.equal(cleared.content[0].text,'undefined:undefined');checks.push('reset invalidates old JavaScript handles');
}catch(error){failure=String(error.stack??error);process.exitCode=1;}
finally{
 clearInterval(timer);try{await runtime?.close();}catch(error){failure??=String(error);process.exitCode=1;}
 for(const ws of sockets.values())ws.terminate();await executor?.disconnectAll().catch(()=>{});await browser?.close();await new Promise(resolve=>server.close(resolve));
 const report={checks,failure,realBrowser:true,realMV3:false,realNativeHost:false,scope:'Owned headless Chrome only; injected Chrome API boundary',root};
 await writeFile(root+'/report.json',JSON.stringify(report,null,2)+'\n');console.log(JSON.stringify(report));
}

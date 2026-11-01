#!/usr/bin/env node
// Approved live profile test. Mutations are confined to exact local tabs created here.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {createServer} from 'node:http';
import {readFile,writeFile,mkdtemp,mkdir} from 'node:fs/promises';
import {randomUUID} from 'node:crypto';
import {Client} from '@modelcontextprotocol/sdk/client/index.js';
import {HostTestTransport} from './lib/host-test-transport.mjs';
if(!process.argv.includes('--run'))throw Error('Explicit --run required for the authorized personal-profile fixture test');
const pairingRoot=process.env.COMPANION_BROWSER_PAIRING_ROOT??process.env.HOME+'/Library/Application Support/CompanionComputerUse/browser-pairing';
const root=await mkdtemp('/private/tmp/companion-live-extension-');const records=new Map(),nonce=randomUUID();
const server=createServer(async(req,res)=>{
 if(req.method==='POST'&&req.url==='/event'){let bytes='';for await(const part of req){bytes+=part;if(bytes.length>16000){res.writeHead(413);res.end();return;}}try{const v=JSON.parse(bytes);if(v.nonce===nonce)records.set(v.instance,v);}catch{}res.end('ok');return;}
 if(req.url!=='/fixture/'+nonce){res.writeHead(404);res.end();return;}
 res.setHeader('Content-Type','text/html');res.end('<!doctype html><title>Companion Browser Fixture '+nonce.slice(0,8)+'</title><h1>Companion Browser Fixture</h1><p data-testid="instance"></p><label>Fixture name<input id=name></label><button id=save>Save fixture</button><output id=count>0</output><script>const instance=crypto.randomUUID();let clicks=0;document.querySelector("[data-testid=instance]").textContent=instance;function report(){fetch("/event",{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify({nonce:'+JSON.stringify(nonce)+',instance,clicks,name:document.querySelector("#name").value,visible:document.visibilityState,focused:document.hasFocus()})})}document.querySelector("#name").oninput=report;document.querySelector("#save").onclick=()=>{document.querySelector("#count").textContent=++clicks;report()};report();</script>');
});
await new Promise(r=>server.listen(0,'127.0.0.1',r));const url='http://127.0.0.1:'+server.address().port+'/fixture/'+nonce;
const transport=new HostTestTransport([process.cwd()+'/dist/server.js'],{env:{HOME:process.env.HOME,PATH:process.env.PATH,TMPDIR:process.env.TMPDIR,COMPANION_CUA_HOME:root,COMPANION_CUA_NATIVE_PROVIDER:'upstream',COMPANION_CUA_UPSTREAM_EXECUTABLE:'/Applications/CuaDriver.app/Contents/MacOS/cua-driver',COMPANION_CUA_BROWSER_MODE:'paired',COMPANION_CUA_BROWSER_PAIRING_ROOT:pairingRoot,COMPANION_CUA_HOST_FD:'3',COMPANION_CUA_DESKTOP_LEASE:process.env.COMPANION_CUA_DESKTOP_LEASE??process.env.HOME+'/Library/Application Support/CompanionComputerUse/desktop-control.lock',COMPANION_CUA_BOOT_SESSION_UUID:execFileSync('/usr/sbin/sysctl',['-n','kern.bootsessionuuid'],{encoding:'utf8'}).trim()}});
const client=new Client({name:'companion-live-extension-acceptance',version:'1'});const trace=[],checks=[];let lease,failure,created=false,creationAttempts=0,confirmedCreations=0;
const resultText=r=>r.content.filter(c=>c.type==='text').map(c=>c.text).join('\n');
const cell=async(code,label)=>{const t=performance.now(),r=await client.callTool({name:'js',arguments:{lease,code,timeout_ms:25000}},undefined,{timeout:30000});trace.push({label,elapsedMs:performance.now()-t,isError:r.isError??false,delivery:r.structuredContent?.error?.delivery});if(r.isError)throw Error(resultText(r));return r;};
async function until(predicate,label){for(let i=0;i<100;i++){if(predicate())return;await new Promise(r=>setTimeout(r,25));}throw Error('Target-side effect missing: '+label);}
try{
 await client.connect(transport);lease=(await transport.control('begin',{turnId:'paired-live-'+randomUUID(),ttlMs:600000})).lease;
 await cell('var browser=await cua.getBrowser({id:"chrome"});var before=await browser.tabs.list();nodeRepl.write({tabs:before.length});','profile-inventory');checks.push('paired-profile inventory without grouping');
 creationAttempts++;await cell('var a=await cua.createBrowserTab("chrome",'+JSON.stringify(url)+');var instanceA=await a.playwright.getByTestId("instance").innerText();nodeRepl.write(instanceA);','create-A');confirmedCreations++;created=true;
 creationAttempts++;const rb=await cell('var b=await cua.createBrowserTab("chrome",'+JSON.stringify(url)+');var instanceB=await b.playwright.getByTestId("instance").innerText();nodeRepl.write(JSON.stringify({a:instanceA,b:instanceB}));','create-B');confirmedCreations++;
 const ids=JSON.parse(rb.content.at(-1).text);assert.notEqual(ids.a,ids.b);await until(()=>records.has(ids.a)&&records.has(ids.b),'both fixtures registered');checks.push('two exact fixture tabs with identical URLs');
 await cell('var inventory=await browser.tabs.list();var exact=inventory.filter(t=>t.url==='+JSON.stringify(url)+');if(exact.length!==2)throw Error("Exact fixtures not found");var borrowed=await browser.tabs.get(exact[0].id);nodeRepl.write(await borrowed.playwright.getByTestId("instance").innerText());','existing-tab-acquire');checks.push('existing exact inventory tab acquired through normal browser API');
 await cell('var persisted=41;await a.playwright.getByRole("textbox",{name:"Fixture name"}).fill("नमस्ते browser A");await a.playwright.getByRole("button",{name:"Save fixture",exact:true}).click();nodeRepl.write(persisted+1);','background-actions');
 await until(()=>records.get(ids.a)?.clicks===1,'one A click');assert.equal(records.get(ids.b).clicks,0);assert.equal(records.get(ids.a).name,'नमस्ते browser A');checks.push('Unicode fill and exact background click with target-side sibling isolation');
 const image=await cell('await nodeRepl.emitImage(await a.screenshot());','screenshot');const png=image.content.find(c=>c.type==='image');assert.ok(png);await writeFile(root+'/fixture.png',Buffer.from(png.data,'base64'));checks.push('real MV3/native-host/relay/Playwright screenshot through MCP');
 await cell('await a.close();await b.close();','owned-tab-cleanup');created=false;checks.push('explicit owned fixture tab cleanup');
 const end=await transport.control('end',{lease,reason:'turn_end'});assert.equal(end.cleanup,'confirmed');lease=undefined;checks.push('host retirement and extension debugger cleanup confirmed');
}catch(error){failure=String(error.stack??error);process.exitCode=1;}
finally{
 if(lease){try{if(created){await cell('if(typeof a!=="undefined")await a.close();if(typeof b!=="undefined")await b.close();','failed-trial-fixture-cleanup');created=false;}}catch{}try{await transport.control('end',{lease,reason:'stop'});}catch(error){failure??=String(error);}lease=undefined;}
 try{await client.close();await transport.close();}catch(error){failure??=String(error);process.exitCode=1;}
 await new Promise(r=>server.close(r));const report={checks,failure,root,nonce,creationAttempts,confirmedCreations,realMV3:true,realNativeHost:true,fixtureCleanupConfirmed:!created&&creationAttempts===confirmedCreations,records:[...records.values()]};await writeFile(root+'/report.json',JSON.stringify(report,null,2)+'\n');await writeFile(root+'/trace.json',JSON.stringify(trace,null,2)+'\n');console.log(JSON.stringify({checks,failure,root,fixtureCleanupConfirmed:!created&&creationAttempts===confirmedCreations}));
}

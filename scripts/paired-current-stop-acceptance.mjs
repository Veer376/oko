#!/usr/bin/env node
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {createServer} from 'node:http';
import {mkdtemp,writeFile,readFile,readdir} from 'node:fs/promises';
import {randomUUID} from 'node:crypto';
import {Client} from '@modelcontextprotocol/sdk/client/index.js';
import {HostTestTransport} from './lib/host-test-transport.mjs';
if(!process.argv.includes('--run'))throw Error('Explicit --run required');
const root=await mkdtemp('/private/tmp/companion-current-stop-'),nonce=randomUUID(),title='Companion Current Tab '+nonce.slice(0,8),events=[];let phase='waiting',clicks=0;
const server=createServer(async(req,res)=>{
 if(req.url==='/phase'){res.setHeader('Content-Type','application/json');res.end(JSON.stringify({phase}));return;}
 if(req.url==='/click'&&req.method==='POST'){clicks++;events.push({event:'click',at:Date.now(),phase});res.end('ok');return;}
 if(req.url!=='/'+nonce){res.writeHead(404);res.end();return;}
 res.setHeader('Content-Type','text/html');res.end('<!doctype html><title>'+title+'</title><h1>'+title+'</h1><p>Select this disposable tab for the current-tab test.</p><div id=status></div><script>setInterval(async()=>{const p=await(await fetch("/phase")).json();document.querySelector("#status").textContent=p.phase;if(p.phase!=="waiting"&&!document.querySelector("#late")){const b=document.createElement("button");b.id="late";b.textContent="Appears after Stop";b.onclick=()=>fetch("/click",{method:"POST"});document.body.append(b)}},100)</script>');
});await new Promise(r=>server.listen(0,'127.0.0.1',r));const url='http://127.0.0.1:'+server.address().port+'/'+nonce;
const pairingRoot=process.env.HOME+'/Library/Application Support/CompanionComputerUse/browser-pairing';
const t=new HostTestTransport([process.cwd()+'/dist/server.js'],{env:{HOME:process.env.HOME,PATH:process.env.PATH,TMPDIR:process.env.TMPDIR,COMPANION_CUA_HOME:root,COMPANION_CUA_NATIVE_PROVIDER:'upstream',COMPANION_CUA_UPSTREAM_EXECUTABLE:'/Applications/CuaDriver.app/Contents/MacOS/cua-driver',COMPANION_CUA_BROWSER_MODE:'paired',COMPANION_CUA_BROWSER_PAIRING_ROOT:pairingRoot,COMPANION_CUA_HOST_FD:'3',COMPANION_CUA_DESKTOP_LEASE:process.env.COMPANION_CUA_DESKTOP_LEASE??process.env.HOME+'/Library/Application Support/CompanionComputerUse/desktop-control.lock',COMPANION_CUA_BOOT_SESSION_UUID:execFileSync('/usr/sbin/sysctl',['-n','kern.bootsessionuuid'],{encoding:'utf8'}).trim()}});
const client=new Client({name:'paired-current-stop-acceptance',version:'1'});let lease,failure,fixtureClosed=false;const checks=[],trace=[];
const text=r=>r.content.filter(c=>c.type==='text').map(c=>c.text).join('\n');
async function begin(){lease=(await t.control('begin',{turnId:'current-stop-'+randomUUID(),ttlMs:600000})).lease;}
async function cell(code,expectError=false){const r=await client.callTool({name:'js',arguments:{lease,code,timeout_ms:25000}},undefined,{timeout:30000});if(!!r.isError!==expectError)throw Error(text(r));return r;}
async function selection(){const r=await cell('nodeRepl.write(JSON.stringify((await browser.tabs.list()).filter(t=>t.url==='+JSON.stringify(url)+').map(t=>({active:t.active,id:t.id}))));');return JSON.parse(r.content.at(-1).text);}
async function starts(){let count=0;for(const dir of await readdir(root+'/diagnostics'))for(const line of(await readFile(root+'/diagnostics/'+dir+'/events.jsonl','utf8')).trim().split('\n')){const e=JSON.parse(line);if(e.event==='span_start'&&e.phase==='locator_resolution')count++;}return count;}
try{
 await client.connect(t);await begin();await cell('var browser=await cua.getBrowser({id:"chrome"});var createdFixture=await cua.createBrowserTab("chrome",'+JSON.stringify(url)+');');
 console.log(JSON.stringify({readyToSelect:title,root}));
 let selected=false;for(let i=0;i<600;i++){if((await selection()).some(v=>v.active)){selected=true;break;}await new Promise(r=>setTimeout(r,250));}assert.ok(selected,'Waiting for the human to select the disposable fixture');
 const current=await cell('var currentTab=await browser.tabs.current();if(await currentTab.url()!=='+JSON.stringify(url)+')throw Error("Current tab did not match the selected fixture");nodeRepl.write("exact-current-observed");');assert.ok(text(current).includes('exact-current-observed'));checks.push('current-tab API resolves selected fixture and returns initial observation in one call');
 const before=await starts();const pending=cell('await currentTab.playwright.getByRole("button",{name:"Appears after Stop",exact:true}).click({timeoutMs:20000});',true);
 const rejection=pending.catch(e=>{throw e;});for(let i=0;i<100&&await starts()===before;i++)await new Promise(r=>setTimeout(r,10));assert.ok(await starts()>before,'Locator wait must be admitted before Stop');
 const stopAt=Date.now(),receipt=await t.control('end',{lease,reason:'stop'});assert.equal(receipt.cleanup,'confirmed');lease=undefined;await rejection;phase='appeared-after-confirmed-stop';await new Promise(r=>setTimeout(r,500));assert.equal(clicks,0);trace.push({stopRequestedAt:stopAt,cleanup:receipt.cleanup,postAcknowledgementClicks:clicks});checks.push('Stop during real locator wait fences late click and confirms cleanup');
 await begin();const cleared=await cell('nodeRepl.write(typeof currentTab+":"+typeof createdFixture)');assert.equal(cleared.content[0].text,'undefined:undefined');
 await cell('var browser=await cua.getBrowser({id:"chrome"});var exact=(await browser.tabs.list()).filter(t=>t.url==='+JSON.stringify(url)+');if(exact.length!==1)throw Error("Fixture identity ambiguous");var fresh=await browser.tabs.get(exact[0].id);await fresh.playwright.getByRole("button",{name:"Appears after Stop",exact:true}).click();');
 for(let i=0;i<100&&clicks!==1;i++)await new Promise(r=>setTimeout(r,20));assert.equal(clicks,1);checks.push('fresh turn clears bindings and re-acquires the existing fixture without replay');
 phase='Test complete. Please close this disposable tab.';console.log(JSON.stringify({readyToClose:title,root}));
 for(let i=0;i<600;i++){if((await selection()).length===0){fixtureClosed=true;break;}await new Promise(r=>setTimeout(r,250));}assert.ok(fixtureClosed,'Waiting for human fixture close after retired creation owner');checks.push('human fixture cleanup independently confirmed by extension inventory');
 const ended=await t.control('end',{lease,reason:'turn_end'});assert.equal(ended.cleanup,'confirmed');lease=undefined;
}catch(error){failure=String(error.stack??error);process.exitCode=1;}
finally{if(lease)try{await t.control('end',{lease,reason:'stop'});}catch{}try{await client.close();await t.close();}catch(error){failure??=String(error);process.exitCode=1;}await new Promise(r=>server.close(r));const report={checks,failure,trace,events,root,title,fixtureClosed};await writeFile(root+'/report.json',JSON.stringify(report,null,2)+'\n');console.log(JSON.stringify(report));}

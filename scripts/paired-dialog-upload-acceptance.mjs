#!/usr/bin/env node
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {createServer} from 'node:http';
import {writeFile,mkdtemp} from 'node:fs/promises';
import {randomUUID} from 'node:crypto';
import {dirname,join} from 'node:path';
import {Client} from '@modelcontextprotocol/sdk/client/index.js';
import {HostTestTransport} from './lib/host-test-transport.mjs';
if(!process.argv.includes('--run'))throw Error('Explicit --run required');
const root=await mkdtemp('/private/tmp/companion-dialog-upload-live-'),nonce=randomUUID(),records=[],checks=[],trace=[];
const pairingRoot=process.env.COMPANION_BROWSER_PAIRING_ROOT??process.env.HOME+'/Library/Application Support/CompanionComputerUse/browser-pairing';
const server=createServer(async(req,res)=>{
 if(req.method==='POST'&&req.url==='/event'){let body='';for await(const p of req){body+=p;if(body.length>16000){res.writeHead(413);res.end();return;}}try{const v=JSON.parse(body);if(v.nonce===nonce)records.push(v);}catch{}res.end('ok');return;}
 if(req.url!=='/fixture/'+nonce){res.writeHead(404);res.end();return;}
 res.setHeader('Content-Type','text/html');res.end('<!doctype html><title>Companion Dialog Upload '+nonce.slice(0,8)+'</title><button id=prompt>Open prompt</button><button id=stop>Stop prompt</button><label>Fixture file<input id=file type=file></label><output id=answer></output><script>function report(v){fetch("/event",{method:"POST",body:JSON.stringify({nonce:'+JSON.stringify(nonce)+',...v})})}document.querySelector("#prompt").onclick=()=>{const answer=prompt("Fixture name?","draft");document.querySelector("#answer").textContent=String(answer);report({event:"prompt",answer})};document.querySelector("#stop").onclick=()=>{const answer=prompt("Stop fixture?","pending");report({event:"stop-prompt",answer})};document.querySelector("#file").onchange=async e=>{const file=e.target.files[0];report({event:"upload",name:file.name,type:file.type,text:await file.text(),size:file.size})}</script>');
});
await new Promise(r=>server.listen(0,'127.0.0.1',r));const url='http://127.0.0.1:'+server.address().port+'/fixture/'+nonce;
const acceptanceProfile=process.env.COMPANION_CUA_ACCEPTANCE_PROFILE;
const transport=new HostTestTransport(acceptanceProfile?[join(dirname(acceptanceProfile),'bootstrap.py'),'--profile',acceptanceProfile]:[process.cwd()+'/dist/server.js'],{...(acceptanceProfile?{executable:'/usr/bin/python3'}:{}),env:{HOME:process.env.HOME,PATH:process.env.PATH,TMPDIR:process.env.TMPDIR,COMPANION_CUA_HOME:root,COMPANION_CUA_NATIVE_PROVIDER:'upstream',COMPANION_CUA_UPSTREAM_EXECUTABLE:'/Applications/CuaDriver.app/Contents/MacOS/cua-driver',COMPANION_CUA_BROWSER_MODE:'paired',COMPANION_CUA_BROWSER_PAIRING_ROOT:pairingRoot,COMPANION_CUA_HOST_FD:'3',COMPANION_CUA_DESKTOP_LEASE:process.env.COMPANION_CUA_DESKTOP_LEASE??process.env.HOME+'/Library/Application Support/CompanionComputerUse/desktop-control.lock',COMPANION_CUA_BOOT_SESSION_UUID:execFileSync('/usr/sbin/sysctl',['-n','kern.bootsessionuuid'],{encoding:'utf8'}).trim()}});
const client=new Client({name:'companion-dialog-upload-acceptance',version:'1'});let lease,failure,creationAttempts=0,confirmedCreations=0,created=false,fixtureCleanupConfirmed=false;
async function cell(code,label){const t=performance.now();const r=await client.callTool({name:'js',arguments:{lease,code,timeout_ms:25000}},undefined,{timeout:30000});trace.push({label,ms:performance.now()-t,isError:r.isError??false});await writeFile(root+'/progress.json',JSON.stringify({trace,records}));if(r.isError)throw Error(JSON.stringify(r.content));return r;}
async function until(predicate,label){for(let n=0;n<120;n++){if(predicate())return;await new Promise(r=>setTimeout(r,25));}throw Error('Target effect missing: '+label);}
try{
 await client.connect(transport);lease=(await transport.control('begin',{turnId:'dialog-upload-'+nonce,ttlMs:600000})).lease;
 creationAttempts++;await cell('var tab=await cua.createBrowserTab("chrome",'+JSON.stringify(url)+');','create-fixture');confirmedCreations++;created=true;
 const opened=await cell('await tab.playwright.getByRole("button",{name:"Open prompt",exact:true}).click();','dialog-handoff');assert.match(JSON.stringify(opened.content),/dialog_pending/);checks.push('dialog-producing action returns without blocking the sequential REPL');
 const pauseMs=Number(process.env.COMPANION_CUA_DIALOG_PAUSE_MS??3000);if(!Number.isInteger(pauseMs)||pauseMs<0||pauseMs>35000)throw Error('Invalid fixture pause');await new Promise(r=>setTimeout(r,pauseMs));
 await cell('var dialog=await tab.getJsDialog();if(dialog.type!=="prompt"||dialog.message!=="Fixture name?")throw Error("Wrong dialog");await tab.handleJsDialog(dialog.id,{accept:true,promptText:"नमस्ते prompt"});','explicit-delayed-prompt');
 await until(()=>records.some(r=>r.event==='prompt'),'prompt response');assert.equal(records.find(r=>r.event==='prompt').answer,'नमस्ते prompt');checks.push('exact prompt inspected and accepted in a later cell after '+pauseMs+' ms');
 const bytes=Array.from(Buffer.from('नमस्ते upload\n','utf8'));
 await cell('await tab.playwright.getByLabel("Fixture file").setInputFiles([{name:"fixture.txt",mimeType:"text/plain",bytes:'+JSON.stringify(bytes)+'}]);','buffered-upload');
 await until(()=>records.some(r=>r.event==='upload'),'buffered upload');const upload=records.find(r=>r.event==='upload');assert.equal(upload.text,'नमस्ते upload\n');assert.equal(upload.name,'fixture.txt');assert.equal(upload.type,'text/plain');checks.push('buffered DOM upload independently verified with Unicode content and MIME');
 if(process.argv.includes('--workflow-only')){await cell('await tab.close();','owned-fixture-close');created=false;fixtureCleanupConfirmed=true;const end=await transport.control('end',{lease,reason:'turn_end'});assert.equal(end.cleanup,'confirmed');lease=undefined;checks.push('owned fixture closure and host retirement confirmed');}else{
 await cell('await tab.playwright.getByRole("button",{name:"Stop prompt",exact:true}).click();','open-stop-dialog');
 const started=performance.now(),end=await transport.control('end',{lease,reason:'stop'});assert.equal(end.cleanup,'confirmed');trace.push({label:'stop-dialog',ms:performance.now()-started,cleanup:end.cleanup});lease=undefined;created=false;
 await until(()=>records.some(r=>r.event==='stop-prompt'),'Stop dismissal effect');assert.equal(records.find(r=>r.event==='stop-prompt').answer,null);checks.push('host Stop independently dismisses owned dialog and confirms cleanup');
 lease=(await transport.control('begin',{turnId:'dialog-recovery-'+nonce,ttlMs:600000})).lease;
 await cell('if(typeof tab!=="undefined")throw Error("Old bindings survived");var browser=await cua.getBrowser({id:"chrome"});var exact=(await browser.tabs.list()).filter(t=>t.url==='+JSON.stringify(url)+');if(exact.length!==1)throw Error("Fixture identity lost");var recovered=await browser.tabs.get(exact[0].id);if(await recovered.getJsDialog())throw Error("Dialog survived Stop");','recovery');checks.push('fresh turn clears bindings and reacquires exact existing fixture without stale dialog');
 // Retired creator ownership cannot authorize closing an existing tab. Keep test cleanup exact:
 // create a temporary cleanup owner only through the harness's original explicit tab receipt is unavailable.
 // The fixture asks the human to close it; independently poll until it disappears.
 await cell('await recovered.playwright.domSnapshot();','final-observation');
 console.log(JSON.stringify({manualCleanupRequired:true,title:'Companion Dialog Upload '+nonce.slice(0,8),root}));
 for(let n=0;n<240;n++){const r=await cell('nodeRepl.write((await browser.tabs.list()).some(t=>t.url==='+JSON.stringify(url)+'));','cleanup-poll');if(r.content.at(-1)?.text==='false'){fixtureCleanupConfirmed=true;break;}await new Promise(r=>setTimeout(r,500));}
 const final=await transport.control('end',{lease,reason:'turn_end'});assert.equal(final.cleanup,'confirmed');lease=undefined;
 if(!fixtureCleanupConfirmed)throw Error('Fixture needs manual close after creator retirement');checks.push('manual fixture closure independently confirmed');
 }
}catch(error){failure=String(error.stack??error);process.exitCode=1;}
finally{
 if(lease){if(created)try{await cell('if(typeof tab!=="undefined")await tab.close();','failure-fixture-close');fixtureCleanupConfirmed=creationAttempts===confirmedCreations;}catch{}try{await transport.control('end',{lease,reason:'stop'});}catch(error){failure??=String(error);}lease=undefined;}
 try{await client.close();await transport.close();}catch(error){failure??=String(error);process.exitCode=1;}
 server.closeAllConnections();await new Promise(r=>server.close(r));const report={root,checks,trace,records,failure,realMV3:true,realNativeHost:true,fixtureCleanupConfirmed};await writeFile(root+'/report.json',JSON.stringify(report,null,2)+'\n');console.log(JSON.stringify(report));
}

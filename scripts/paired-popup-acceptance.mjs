#!/usr/bin/env node
import assert from 'node:assert/strict';
import {createServer} from 'node:http';
import {readFile,writeFile,mkdtemp} from 'node:fs/promises';
import {PairedRelay} from '../dist/paired-relay.js';
import {randomUUID} from 'node:crypto';
import {execFileSync} from 'node:child_process';
import {dirname,join} from 'node:path';
import {Client} from '@modelcontextprotocol/sdk/client/index.js';
import {HostTestTransport} from './lib/host-test-transport.mjs';
if(!process.argv.includes('--run'))throw Error('Explicit --run required');
const root=await mkdtemp('/private/tmp/companion-popup-live-'),nonce=randomUUID(),checks=[],trace=[],events=[];let phase='running';
const server=createServer(async(req,res)=>{
 if(req.url==='/phase'){res.setHeader('Content-Type','application/json');res.end(JSON.stringify({phase}));return;}
 if(req.method==='POST'&&req.url==='/event'){let body='';for await(const x of req){body+=x;if(body.length>4096){res.writeHead(413);res.end();return;}}try{const v=JSON.parse(body);if(v.nonce===nonce)events.push(v);}catch{}res.end('ok');return;}
 if(req.url==='/parent/'+nonce){res.setHeader('Content-Type','text/html');res.end('<!doctype html><title>Companion Popup Parent '+nonce.slice(0,8)+'</title><button id=open>Open fixture popup</button><script>document.querySelector("#open").onclick=()=>{const opened=window.open("/popup/'+nonce+'");fetch("/event",{method:"POST",body:JSON.stringify({nonce:'+JSON.stringify(nonce)+',event:"popup-request",opened:!!opened})})}</script>');return;}
 if(req.url==='/popup/'+nonce){res.setHeader('Content-Type','text/html');res.end('<!doctype html><title>Companion Popup Child '+nonce.slice(0,8)+'</title><h1>Exact popup fixture</h1><label>Popup value<input></label><button id=save>Save popup</button><script>document.querySelector("#save").onclick=()=>fetch("/event",{method:"POST",body:JSON.stringify({nonce:'+JSON.stringify(nonce)+',value:document.querySelector("input").value})});setInterval(async()=>{if((await(await fetch("/phase")).json()).phase==="close")window.close()},100)</script>');return;}
 res.writeHead(404);res.end();
});await new Promise(r=>server.listen(0,'127.0.0.1',r));const url='http://127.0.0.1:'+server.address().port+'/parent/'+nonce;
const profile=process.env.COMPANION_CUA_ACCEPTANCE_PROFILE;if(!profile)throw Error('Frozen candidate profile required');
const transport=new HostTestTransport([join(dirname(profile),'bootstrap.py'),'--profile',profile],{executable:'/usr/bin/python3',env:{HOME:process.env.HOME,PATH:process.env.PATH,TMPDIR:process.env.TMPDIR,COMPANION_CUA_HOST_FD:'3'}});
let rawFixtureMetadata=[];
const client=new Client({name:'companion-popup-acceptance',version:'1'});let lease,failure,parentCreated=false,popupOpened=false,popupClosed=false,parentClosed=false;
async function cell(code,label){const t=performance.now();const r=await client.callTool({name:'js',arguments:{lease,code,timeout_ms:25000}},undefined,{timeout:30000});trace.push({label,ms:performance.now()-t,isError:r.isError??false});if(r.isError)throw Error(JSON.stringify(r.content));return r;}
try{
 await client.connect(transport);lease=(await transport.control('begin',{turnId:'popup-'+nonce,ttlMs:600000})).lease;
 await cell('var browser=await cua.getBrowser({id:"chrome"});var parent=await cua.createBrowserTab("chrome",'+JSON.stringify(url)+');if((await parent.popups()).length)throw Error("Unrelated popup inherited");','create-exact-parent');parentCreated=true;
 await cell('await parent.playwright.getByRole("button",{name:"Open fixture popup",exact:true}).click();','open-fixture-popup');popupOpened=true;
 let found=false;for(let n=0;n<100;n++){const r=await cell('var related=await parent.popups();nodeRepl.write(related.length);','related-inventory');if(r.content.at(-1)?.text==='1'){found=true;break;}await new Promise(r=>setTimeout(r,30));}if(!found){const cfg=JSON.parse(await readFile(profile,'utf8'));const pair=JSON.parse(await readFile(cfg.browserPairingRoot+'/config.json','utf8'));const observer=new PairedRelay({root:cfg.browserPairingRoot,extensionId:pair.extensionId,profileId:pair.pairedProfileId});try{const v=await observer.inventory({operationId:'fixture-popup-diagnosis',generation:0,signal:new AbortController().signal});rawFixtureMetadata=v.tabs.filter(t=>t.url?.includes(nonce));}finally{await observer.close();}}assert.ok(found);
 await cell('if(related[0].owned||related[0].provenance!=="chrome-navigation-target")throw Error("False popup ownership");var child=await browser.tabs.get(related[0].id);if(await child.playwright.getByRole("heading",{name:"Exact popup fixture"}).count()!==1)throw Error("Wrong popup");','exact-related-acquisition');checks.push('exact Chrome navigation event yields an acquirable opaque tab ID without creation ownership');
 await cell('await child.playwright.getByRole("textbox",{name:"Popup value"}).fill("popup exact नमस्ते");await child.playwright.getByRole("button",{name:"Save popup",exact:true}).click();','popup-dom-input');
 for(let n=0;n<100&&!events.some(e=>e.value);n++)await new Promise(r=>setTimeout(r,25));assert.equal(events.filter(e=>e.value).length,1);assert.equal(events.find(e=>e.value).value,'popup exact नमस्ते');checks.push('popup DOM input independently verified at exact fixture');
 phase='close';for(let n=0;n<100;n++){const r=await cell('nodeRepl.write((await parent.popups()).length);','fixture-self-close');if(r.content.at(-1)?.text==='0'){popupClosed=true;break;}await new Promise(r=>setTimeout(r,30));}assert.ok(popupClosed);checks.push('script-opened fixture self-closure independently observed; no borrowed close bypass');
 await cell('await parent.close();','owned-parent-close');parentClosed=true;const end=await transport.control('end',{lease,reason:'turn_end'});assert.equal(end.cleanup,'confirmed');lease=undefined;checks.push('owned parent closure and host retirement confirmed');
}catch(error){failure=String(error.stack??error);process.exitCode=1;}
finally{
 phase='close';await new Promise(r=>setTimeout(r,600));if(lease){if(!parentClosed)try{await cell('if(typeof parent==="undefined")throw Error("Creation provenance unavailable");await parent.close();','failure-parent-close');parentClosed=true;}catch{}try{await transport.control('end',{lease,reason:'stop'});}catch(error){failure??=String(error);}}
 try{await client.close();await transport.close();}catch(error){failure??=String(error);process.exitCode=1;}
 server.closeAllConnections();await new Promise(r=>server.close(r));const report={root,url,checks,trace,events,rawFixtureMetadata,failure,parentClosed,popupOpened,popupClosed,realMV3:true,frozenProfile:profile};await writeFile(root+'/report.json',JSON.stringify(report,null,2)+'\n');console.log(JSON.stringify(report));
}

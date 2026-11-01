#!/usr/bin/env node
// Approved disposable fixture only. Real paired profile/MV3/native host/CDP.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {createServer} from 'node:http';
import {writeFile,mkdtemp} from 'node:fs/promises';
import {createWriteStream} from 'node:fs';
import {randomUUID} from 'node:crypto';
import {dirname,join} from 'node:path';
import {Client} from '@modelcontextprotocol/sdk/client/index.js';
import {HostTestTransport} from './lib/host-test-transport.mjs';
if(!process.argv.includes('--run'))throw Error('Explicit --run required');
const root=await mkdtemp('/private/tmp/companion-frames-live-'),nonce=randomUUID(),records=[];
const pairingRoot=process.env.COMPANION_BROWSER_PAIRING_ROOT??process.env.HOME+'/Library/Application Support/CompanionComputerUse/browser-pairing';
let port;
const server=createServer(async(req,res)=>{
 if(req.method==='POST'&&req.url==='/event'){let body='';for await(const p of req){body+=p;if(body.length>16000){res.writeHead(413);res.end();return;}}try{const v=JSON.parse(body);if(v.nonce===nonce)records.push(v);}catch{}res.end('ok');return;}
 const u=new URL(req.url,'http://127.0.0.1');if(u.searchParams.get('nonce')!==nonce){res.writeHead(404);res.end();return;}
 const leaf='http://127.0.0.1:'+port+'/leaf?nonce='+nonce;
 const mid='http://localhost:'+port+'/middle?nonce='+nonce;
 const report=key=>'<script>document.querySelector("button").onclick=()=>fetch("http://127.0.0.1:'+port+'/event",{method:"POST",body:JSON.stringify({nonce:'+JSON.stringify(nonce)+',frame:'+JSON.stringify(key)+',value:document.querySelector("input").value})})</script>';
 res.setHeader('Content-Type','text/html');res.setHeader('Access-Control-Allow-Origin','*');
 if(u.pathname==='/main')res.end('<!doctype html><title>Companion Frame Fixture '+nonce.slice(0,8)+'</title><h1>Frame test</h1><iframe name="middle" src="'+mid+'"></iframe>');
 else if(u.pathname==='/middle')res.end('<!doctype html><label>Middle value<input></label><button>Save middle</button><iframe name="leaf" src="'+leaf+'"></iframe>'+report('middle'));
 else if(u.pathname==='/leaf')res.end('<!doctype html><label>Leaf value<input></label><button>Save leaf</button>'+report('leaf'));
 else{res.writeHead(404);res.end();}
});
await new Promise(r=>server.listen(0,'127.0.0.1',r));port=server.address().port;
const url='http://127.0.0.1:'+port+'/main?nonce='+nonce;
const acceptanceProfile=process.env.COMPANION_CUA_ACCEPTANCE_PROFILE;
const transport=new HostTestTransport(acceptanceProfile?[join(dirname(acceptanceProfile),'bootstrap.py'),'--profile',acceptanceProfile]:[process.cwd()+'/dist/server.js'],{...(acceptanceProfile?{executable:'/usr/bin/python3'}:{}),env:{HOME:process.env.HOME,PATH:process.env.PATH,TMPDIR:process.env.TMPDIR,COMPANION_CUA_HOME:root,COMPANION_CUA_NATIVE_PROVIDER:'upstream',COMPANION_CUA_UPSTREAM_EXECUTABLE:'/Applications/CuaDriver.app/Contents/MacOS/cua-driver',COMPANION_CUA_BROWSER_MODE:'paired',COMPANION_CUA_BROWSER_PAIRING_ROOT:pairingRoot,COMPANION_CUA_HOST_FD:'3',COMPANION_CUA_DESKTOP_LEASE:process.env.COMPANION_CUA_DESKTOP_LEASE??process.env.HOME+'/Library/Application Support/CompanionComputerUse/desktop-control.lock',COMPANION_CUA_BOOT_SESSION_UUID:execFileSync('/usr/sbin/sysctl',['-n','kern.bootsessionuuid'],{encoding:'utf8'}).trim(),...(process.argv.includes('--protocol')?{DEBUG:'pw:protocol'}:{})}});
const client=new Client({name:'companion-frame-acceptance',version:'1'}),checks=[],trace=[];let lease,failure,creationAttempted=false,created=false,cleanupConfirmed=false;
async function cell(code,label){const t=performance.now();const r=await client.callTool({name:'js',arguments:{lease,code,timeout_ms:25000}},undefined,{timeout:30000});trace.push({label,ms:performance.now()-t,isError:r.isError??false});await writeFile(root+'/progress.json',JSON.stringify({trace,records}));if(r.isError)throw Error(JSON.stringify(r.content));return r;}
try{
 await client.connect(transport);if(process.argv.includes('--protocol')){let size=0;const capture=createWriteStream(root+'/protocol.log',{mode:0o600});transport.child.stderr.on('data',bytes=>{size+=bytes.length;if(size<=12*1024*1024)capture.write(bytes);});transport.child.once('exit',()=>capture.end());}lease=(await transport.control('begin',{turnId:'paired-frames-'+nonce,ttlMs:600000})).lease;
 creationAttempted=true;await cell('var tab=await cua.createBrowserTab("chrome",'+JSON.stringify(url)+');','create-exact-owned-fixture');created=true;
 await cell('var inventory=await tab.frames();if(inventory.frames.length!==3)throw Error("Expected nested frames: "+JSON.stringify(inventory));var middle=await tab.frame(inventory.frames.find(f=>f.name==="middle").id);var leaf=await tab.frame(inventory.frames.find(f=>f.name==="leaf").id);','nested-cross-origin-observation');checks.push('exact nested cross-origin frame discovery and observations');
 await cell('await leaf.playwright.getByRole("textbox",{name:"Leaf value"}).fill("leaf exact नमस्ते");await leaf.playwright.getByRole("button",{name:"Save leaf",exact:true}).click();await middle.playwright.getByRole("textbox",{name:"Middle value"}).fill("middle exact");await middle.playwright.getByRole("button",{name:"Save middle",exact:true}).click();','nested-frame-actions');
 for(let n=0;n<100&&records.length<2;n++)await new Promise(r=>setTimeout(r,25));
 assert.deepEqual(records.map(r=>({frame:r.frame,value:r.value})),[{frame:'leaf',value:'leaf exact नमस्ते'},{frame:'middle',value:'middle exact'}]);checks.push('nested frame actions independently observed without sibling input');
 await cell('var oldLeaf=leaf.playwright.getByRole("textbox",{name:"Leaf value"});await tab.reload();var rejected=false;try{await oldLeaf.fill("must not arrive")}catch{rejected=true}if(!rejected)throw Error("Stale frame locator accepted");','main-navigation-invalidation');checks.push('main navigation refuses old frame input without replay');
 await cell('await tab.close();','owned-fixture-close');created=false;cleanupConfirmed=true;
 const end=await transport.control('end',{lease,reason:'turn_end'});assert.equal(end.cleanup,'confirmed');lease=undefined;checks.push('exact fixture closure and host retirement confirmed');
}catch(error){failure=String(error.stack??error);process.exitCode=1;}
finally{
 if(lease){if(created)try{await cell('if(typeof tab!=="undefined")await tab.close();','failure-fixture-close');cleanupConfirmed=true;}catch{}try{await transport.control('end',{lease,reason:'stop'});}catch(error){failure??=String(error);}lease=undefined;}
 try{await client.close();await transport.close();}catch(error){failure??=String(error);process.exitCode=1;}
 server.closeAllConnections();await new Promise(r=>server.close(r));const report={root,checks,trace,records,failure,realMV3:true,realNativeHost:true,creationAttempted,fixtureCleanupConfirmed:cleanupConfirmed};await writeFile(root+'/report.json',JSON.stringify(report,null,2)+'\n');console.log(JSON.stringify(report));
}

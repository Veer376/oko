#!/usr/bin/env node
// Approved local fixtures only. Two installed MCP hosts, one desktop controller.
import assert from 'node:assert/strict';
import {createServer} from 'node:http';
import {execFileSync} from 'node:child_process';
import {readFile,writeFile,mkdtemp,readdir} from 'node:fs/promises';
import {createHash,randomUUID} from 'node:crypto';
import {dirname,join} from 'node:path';
import {Client} from '@modelcontextprotocol/sdk/client/index.js';
import {PairedRelay} from '../dist/paired-relay.js';
import {HostTestTransport} from './lib/host-test-transport.mjs';
if(!process.argv.includes('--run'))throw Error('Explicit --run required');
const trials=Number(process.env.COMPANION_CUA_HANDOFF_TRIALS??10);
if(!Number.isSafeInteger(trials)||trials<1||trials>30)throw Error('Use 1–30 explicit trials');
const profile=process.env.COMPANION_CUA_ACCEPTANCE_PROFILE;if(!profile)throw Error('Installed profile required');
const profileBytes=await readFile(profile),config=JSON.parse(profileBytes),pair=JSON.parse(await readFile(join(config.browserPairingRoot,'config.json'),'utf8'));
if(config.browserMode!=='paired')throw Error('Paired profile required');
const root=await mkdtemp('/private/tmp/companion-handoff-live-'),nonce=randomUUID(),events=[],trace=[],checks=[],rows=[];
let phase='hidden',failure,cleanupConfirmed=false,creationAttempted=false;
const server=createServer(async(req,res)=>{
 if(req.url==='/phase'){res.setHeader('Content-Type','application/json');res.end(JSON.stringify({phase}));return;}
 if(req.method==='POST'&&req.url==='/event'){let body='';for await(const part of req){body+=part;if(body.length>4096){res.writeHead(413);res.end();return;}}try{const value=JSON.parse(body);if(value.nonce===nonce)events.push({...value,observedAt:performance.now()});}catch{}res.end('ok');return;}
 if(req.url==='/fixture/'+nonce){res.setHeader('Content-Type','text/html');res.end('<!doctype html><title>Companion Handoff '+nonce.slice(0,8)+'</title><label>Owner value<input></label><button id=save>Record owner</button><span id=late></span><script>const send=kind=>fetch("/event",{method:"POST",body:JSON.stringify({nonce:'+JSON.stringify(nonce)+',kind,value:document.querySelector("input").value})});document.querySelector("#save").onclick=()=>send("save");setInterval(async()=>{const p=(await(await fetch("/phase")).json()).phase;const holder=document.querySelector("#late");if(p==="visible"&&!holder.firstChild){const b=document.createElement("button");b.textContent="Only after Stop";b.onclick=()=>send("late");holder.append(b)}else if(p==="hidden")holder.replaceChildren()},50)</script>');return;}
 res.writeHead(404);res.end();
});await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
const url='http://127.0.0.1:'+server.address().port+'/fixture/'+nonce;
const hosts=[0,1].map(index=>({index,transport:new HostTestTransport([join(dirname(profile),'bootstrap.py'),'--profile',profile],{executable:'/usr/bin/python3',env:{HOME:process.env.HOME,PATH:process.env.PATH,TMPDIR:process.env.TMPDIR,COMPANION_CUA_HOST_FD:'3'}}),client:new Client({name:'companion-handoff-'+index,version:'1'}),lease:undefined}));
const ctx=()=>({operationId:'handoff-fixture-inventory',generation:0,signal:new AbortController().signal});
const observer=new PairedRelay({root:config.browserPairingRoot,extensionId:pair.extensionId,profileId:pair.pairedProfileId});
const stats=values=>{const sorted=[...values].sort((a,b)=>a-b);return {count:sorted.length,medianMs:sorted.length%2?sorted[(sorted.length-1)/2]:(sorted[sorted.length/2-1]+sorted[sorted.length/2])/2,p95Ms:sorted[Math.ceil(sorted.length*.95)-1]};};
async function begin(host){host.lease=(await host.transport.control('begin',{turnId:'handoff-'+randomUUID(),ttlMs:600000})).lease;}
async function end(host,reason='turn_end'){const t=performance.now(),r=await host.transport.control('end',{lease:host.lease,reason});assert.equal(r.cleanup,'confirmed');host.lease=undefined;return performance.now()-t;}
async function cell(host,code,label,{expectError=false,lease=host.lease}={}){const start=performance.now();const r=await host.client.callTool({name:'js',arguments:{lease,code,timeout_ms:25000}},undefined,{timeout:30000});trace.push({host:host.index,label,elapsedMs:performance.now()-start,isError:r.isError??false});await writeFile(root+'/progress.json',JSON.stringify({trace,events,rows}));assert.equal(!!r.isError,expectError,JSON.stringify(r.content));return r;}
const text=result=>result.content.filter(item=>item.type==='text').map(item=>item.text).join('\n');
async function bind(host,label){const start=performance.now();await cell(host,'if(typeof tab!=="undefined"||typeof kept!=="undefined")throw Error("Retired binding survived");var browser=await cua.getBrowser({id:"chrome"});var exact=(await browser.tabs.list()).filter(x=>x.url==='+JSON.stringify(url)+');if(exact.length!==1)throw Error("Fixture identity unavailable");var tab=await browser.tabs.get(exact[0].id);var kept=42;',label);return performance.now()-start;}
async function waitFor(predicate,label,timeout=5000){const until=performance.now()+timeout;while(performance.now()<until){if(await predicate())return;await new Promise(r=>setTimeout(r,20));}throw Error('Timed out: '+label);}
async function journal(host){for(const name of await readdir(join(config.home,'diagnostics'))){try{const dir=join(config.home,'diagnostics',name),active=JSON.parse(await readFile(join(dir,'active.json'),'utf8'));if(active.pid===host.transport.child.pid)return join(dir,'events.jsonl');}catch{}}throw Error('Exact host diagnostic journal missing');}
async function resolutions(path){const lines=(await readFile(path,'utf8')).trim().split('\n');return lines.map(line=>JSON.parse(line)).filter(e=>e.event==='span_start'&&e.phase==='locator_resolution').length;}
try{
 for(const host of hosts)await host.client.connect(host.transport);
 const pids=hosts.map(host=>host.transport.child.pid);
 const readiness=await observer.inventory(ctx());assert.equal(readiness.popupTracking,true);checks.push('two idle installed hosts and metadata observer connect to the paired profile');
 await begin(hosts[0]);creationAttempted=true;await cell(hosts[0],'var browser=await cua.getBrowser({id:"chrome"});var tab=await cua.createBrowserTab("chrome",'+JSON.stringify(url)+');var kept=42;','create-disposable-fixture');if(process.argv.includes('--fail-after-create'))throw Error('Injected partial-creation receipt failure');
 for(let n=0;n<trials;n++){
  const owner=hosts[n%2],other=hosts[1-n%2];let attachMs;
  if(n===0)attachMs=trace.at(-1).elapsedMs;else{await begin(owner);attachMs=await bind(owner,'exact-reacquire-'+n);}
  const persisted=await cell(owner,'nodeRepl.write(kept);','persistent-binding-'+n);assert.equal(text(persisted),'42');
  await begin(other);const refused=await cell(other,'throw Error("Competing evaluator must not run")','contended-admission-'+n,{expectError:true});
  assert.equal(refused.structuredContent?.error?.code,'competing_client');assert.equal(refused.structuredContent?.error?.delivery,'not_dispatched');await end(other);
  const inventory=await observer.inventory(ctx());assert.equal(inventory.tabs.filter(tab=>tab.url===url).length,1);
  const value='owner-'+n+' नमस्ते';const actionAt=performance.now();await cell(owner,'await tab.playwright.getByRole("textbox",{name:"Owner value"}).fill('+JSON.stringify(value)+');await tab.playwright.getByRole("button",{name:"Record owner",exact:true}).click();','independent-target-effect-'+n);
  await waitFor(()=>events.some(e=>e.kind==='save'&&e.value===value),'exact owner effect');assert.equal(events.filter(e=>e.kind==='save'&&e.value===value).length,1);
  const actionMs=performance.now()-actionAt,retireMs=await end(owner);assert.deepEqual(hosts.map(host=>host.transport.child.pid),pids);rows.push({trial:n,owner:owner.index,attachMs,actionMs,retireMs});
 }
 checks.push(trials+' sequential handoffs: idle-host admission, no-dispatch contention, exact Unicode effect, fresh bindings and confirmed retirement');
 const owner=hosts[0],fresh=hosts[1];await begin(owner);await bind(owner,'stop-exact-reacquire');const journalPath=await journal(owner),before=await resolutions(journalPath);
 const pending=cell(owner,'await tab.playwright.getByRole("button",{name:"Only after Stop",exact:true}).click({timeoutMs:20000});','pending-locator-stop',{expectError:true});
 await waitFor(async()=>await resolutions(journalPath)>before,'real locator admission');const retiredLease=owner.lease,stopMs=await end(owner,'stop');await pending;
 phase='visible';await new Promise(r=>setTimeout(r,500));assert.equal(events.filter(e=>e.kind==='late').length,0);
 const retired=await cell(owner,'throw Error("Retired authority must not evaluate")','retired-lease-refusal',{expectError:true,lease:retiredLease});assert.equal(retired.structuredContent?.error?.code,'authorization_denied');
 await begin(fresh);const recoveryMs=await bind(fresh,'fresh-host-recovery');await cell(fresh,'await tab.playwright.getByRole("button",{name:"Only after Stop",exact:true}).click();','fresh-host-post-stop-input');await waitFor(()=>events.some(e=>e.kind==='late'),'fresh-host effect');assert.equal(events.filter(e=>e.kind==='late').length,1);await end(fresh);
 checks.push('admitted locator wait Stop confirms cleanup; zero late clicks before fresh-host recovery, retired authority refused');
 trace.push({label:'stop-and-recovery',stopMs,recoveryMs});
}catch(error){failure=String(error.stack??error);process.exitCode=1;}
finally{
 for(const host of hosts){if(host.lease)try{await end(host,'stop');}catch(error){failure??=String(error);}try{await host.client.close();await host.transport.close();}catch(error){failure??=String(error);process.exitCode=1;}}
 // Separate test cleanup only: public API deliberately cannot close a borrowed tab.
 if(creationAttempted)try{const before=(await observer.inventory(ctx())).tabs.filter(tab=>tab.url===url);assert.ok(before.length<=1,'Ambiguous disposable target');const script='const app=Application("Google Chrome");const target='+JSON.stringify(url)+';let count=0;for(const win of app.windows())for(const tab of win.tabs())if(tab.url()===target){tab.close();count++}JSON.stringify({closed:count})';await writeFile(root+'/close-fixture.js',script);const closed=JSON.parse(execFileSync('/usr/bin/osascript',['-l','JavaScript',root+'/close-fixture.js'],{encoding:'utf8'}));const remaining=(await observer.inventory(ctx())).tabs.filter(tab=>tab.url===url);cleanupConfirmed=closed.closed===before.length&&remaining.length===0;if(!cleanupConfirmed)throw Error('Fixture closure unconfirmed');}catch(error){failure??=String(error);process.exitCode=1;}
 try{await observer.close();}catch(error){failure??=String(error);process.exitCode=1;}
 server.closeAllConnections();await new Promise(resolve=>server.close(resolve));
 const report={root,release:config.release,profileSHA256:createHash('sha256').update(profileBytes).digest('hex'),trials,checks,rows,trace,events,failure,fixtureCleanupConfirmed:cleanupConfirmed,publicBorrowedCloseTested:false,realMV3:true,actualInstalledProfile:true,latency:rows.length?{attach:stats(rows.map(x=>x.attachMs)),inputAndOracle:stats(rows.map(x=>x.actionMs)),retirement:stats(rows.map(x=>x.retireMs))}:undefined};await writeFile(root+'/report.json',JSON.stringify(report,null,2)+'\n');console.log(JSON.stringify(report));
}

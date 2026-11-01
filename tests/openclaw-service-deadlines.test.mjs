import test from 'node:test';
import assert from 'node:assert/strict';
import {createServer} from 'node:net';
import {createInterface} from 'node:readline';
import {randomUUID} from 'node:crypto';
import {mkdtemp,writeFile,rm} from 'node:fs/promises';
import {OpenClawServiceClient} from '../dist/openclaw-service.js';

const deferred=()=>{let resolve;const promise=new Promise(r=>resolve=r);return {promise,resolve};};
const flush=()=>new Promise(resolve=>setImmediate(resolve));
async function fixture(t,options={}){
 const root=await mkdtemp('/private/tmp/oc-deadline-'),epoch=randomUUID(),calls=[],sockets=new Set();
 const manifest={version:1,release:'deadline-fixture',profile:'chrome',node:process.execPath,nodeSHA256:'a'.repeat(64),packageRoot:root,stateRoot:root,desktopLeasePath:root+'/desktop',gatewayPort:39000,apiPort:39002,relayPort:39004,files:{'openclaw.mjs':'b'.repeat(64)},upstreamVersion:'2026.10.8',upstreamCommit:'c'.repeat(40)};
 await writeFile(root+'/manifest.json',JSON.stringify(manifest),{mode:0o600});
 let handler;
 const server=createServer(socket=>{sockets.add(socket);socket.once('close',()=>sockets.delete(socket));createInterface({input:socket}).on('line',line=>{
  const m=JSON.parse(line);calls.push(m);const reply=result=>socket.write(JSON.stringify({id:m.id,result})+'\n');
  if(handler?.(m,reply)===true)return;
  if(m.method==='hello')reply({serviceEpoch:epoch,clientId:randomUUID()});
  else if(m.method==='acquire')reply({serviceEpoch:epoch,sessionId:m.sessionId});
  else if(m.method==='retire')reply({cleanup:'confirmed',...m.lease});
  else if(m.method==='cancel')reply({cancelled:true});
  else if(m.method==='close'){reply({closed:true,last:false,serviceEpoch:epoch});socket.end();}
  else reply({status:200,body:{ok:true}});
 });});
 await new Promise(resolve=>server.listen(root+'/control.sock',resolve));
 const client=new OpenClawServiceClient({root,manifestPath:root+'/manifest.json',admission:()=>({token:randomUUID(),pid:process.pid,bootSessionUUID:randomUUID(),desktopLeasePath:manifest.desktopLeasePath}),...options});
 t.after(async()=>{t.mock.timers.reset();handler=undefined;await client.close().catch(()=>{});for(const socket of sockets)socket.destroy();await new Promise(resolve=>server.close(resolve));await rm(root,{recursive:true,force:true});});
 await client.acquire({signal:new AbortController().signal});
 return {client,calls,setHandler:value=>handler=value};
}

test('request IPC permits a 21-second upstream response inside the provider operation budget',async t=>{
 const f=await fixture(t),entered=deferred();t.mock.timers.enable({apis:['Date','setTimeout'],now:0});
 const upstream={status:500,body:{error:'fixture actionability timeout after upstream cleanup'}};
 f.setHandler((m,reply)=>{if(m.method!=='request')return false;setTimeout(()=>reply(upstream),21000);entered.resolve();return true;});
 let settled=false;const pending=f.client.request('POST','/act',{kind:'click',timeoutMs:20000}).then(value=>({value}),error=>({error})).then(value=>{settled=true;return value;});
 await entered.promise;t.mock.timers.tick(20001);await flush();await flush();
 assert.equal(settled,false,'IPC cancelled before the upstream action timeout and cleanup could return');
 assert.equal(f.calls.filter(m=>m.method==='cancel').length,0);
 t.mock.timers.tick(999);await flush();const result=await pending;
 assert.deepEqual(result,{value:upstream});assert.equal(f.calls.filter(m=>m.method==='request').length,1);assert.equal(f.calls.filter(m=>m.method==='cancel').length,0);
});

test('control retirement keeps its 20-second deadline and failed receipt retains exact lease for retry',async t=>{
 const f=await fixture(t),entered=deferred();t.mock.timers.enable({apis:['Date','setTimeout'],now:0});
 f.setHandler((m)=>{if(m.method!=='retire')return false;entered.resolve();return true;});
 let settled=false;const pending=f.client.retire().then(value=>({value}),error=>({error})).then(value=>{settled=true;return value;});
 await entered.promise;t.mock.timers.tick(19999);await flush();assert.equal(settled,false);
 t.mock.timers.tick(1);await flush();await flush();const result=await pending;
 assert.equal(result.error?.code,'service_unavailable');assert.equal(result.error?.uncertain,true);assert.equal(f.calls.filter(m=>m.method==='cancel').length,1);
 const before=f.calls.find(m=>m.method==='retire').lease;f.setHandler(undefined);await f.client.retire();
 assert.deepEqual(f.calls.filter(m=>m.method==='retire').map(m=>m.lease),[before,before]);
 const next=await f.client.acquire({signal:new AbortController().signal});assert.notEqual(next.sessionId,before.sessionId);
});

test('an explicit request timeout override remains authoritative without replaying input',async t=>{
 const f=await fixture(t,{requestTimeoutMs:1500}),entered=deferred();t.mock.timers.enable({apis:['Date','setTimeout'],now:0});
 f.setHandler(m=>{if(m.method!=='request')return false;entered.resolve();return true;});
 let settled=false;const pending=f.client.request('POST','/act',{kind:'click'}).then(value=>({value}),error=>({error})).then(value=>{settled=true;return value;});
 await entered.promise;t.mock.timers.tick(1499);await flush();assert.equal(settled,false);t.mock.timers.tick(1);await flush();await flush();
 const result=await pending;assert.equal(result.error?.uncertain,true);assert.equal(f.calls.filter(m=>m.method==='request').length,1);assert.equal(f.calls.filter(m=>m.method==='cancel').length,1);
});

test('default request deadline is bounded at 35 seconds and cancels only its exact request',async t=>{
 const f=await fixture(t),entered=deferred();t.mock.timers.enable({apis:['Date','setTimeout'],now:0});
 f.setHandler(m=>{if(m.method!=='request')return false;entered.resolve();return true;});
 let settled=false;const pending=f.client.request('POST','/act',{kind:'click'}).then(value=>({value}),error=>({error})).then(value=>{settled=true;return value;});
 await entered.promise;t.mock.timers.tick(34999);await flush();assert.equal(settled,false);assert.equal(f.calls.filter(m=>m.method==='cancel').length,0);
 t.mock.timers.tick(1);await flush();await flush();const result=await pending;
 assert.equal(result.error?.code,'service_unavailable');assert.equal(result.error?.uncertain,true);
 const requests=f.calls.filter(m=>m.method==='request'),cancels=f.calls.filter(m=>m.method==='cancel');assert.equal(requests.length,1);assert.equal(cancels.length,1);assert.equal(cancels[0].requestId,requests[0].id);
});

test('acquisition keeps its independent 45-second default rather than inheriting the request budget',async t=>{
 const f=await fixture(t);await f.client.retire();const entered=deferred();t.mock.timers.enable({apis:['Date','setTimeout'],now:0});
 f.setHandler(m=>{if(m.method!=='acquire')return false;entered.resolve();return true;});
 let settled=false;const pending=f.client.acquire({signal:new AbortController().signal}).then(value=>({value}),error=>({error})).then(value=>{settled=true;return value;});
 await entered.promise;t.mock.timers.tick(44999);await flush();assert.equal(settled,false);assert.equal(f.calls.filter(m=>m.method==='cancel').length,0);
 t.mock.timers.tick(1);await flush();await flush();const result=await pending;assert.equal(result.error?.uncertain,true);
 const candidate=f.calls.filter(m=>m.method==='acquire').at(-1);f.setHandler(undefined);await f.client.retire();assert.equal(f.calls.filter(m=>m.method==='retire').at(-1).lease.sessionId,candidate.sessionId);
});

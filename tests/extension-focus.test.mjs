import test from 'node:test';
import assert from 'node:assert/strict';
import {extensionPointerPreparation} from '../dist/extension-focus.js';
const deferred=()=>{let resolve;const promise=new Promise(r=>resolve=r);return {promise,resolve};};
function fixture(send=async()=>{}){
 const events=[];let connected=true;
 const browser={isConnected:()=>connected,async close(){events.push('disconnect');connected=false;}};
 const page=()=>({isClosed:()=>false,_connection:{toImpl:()=>({delegate:{_mainFrameSession:{_client:{async send(method,args){events.push(args.enabled);assert.equal(method,'Emulation.setFocusEmulationEnabled');await send(args.enabled);}}}}})}});
 return {browser,page,events,prepare:extensionPointerPreparation(browser)};
}
test('tab pointer leases serialize same-tab ownership and release emulation exactly once',async()=>{
 const f=fixture(),page=f.page(),release=await f.prepare(page,()=>{});let admitted=false;
 const next=f.prepare(page,()=>{admitted=true;});await new Promise(r=>setImmediate(r));assert.equal(admitted,false);assert.deepEqual(f.events,[true]);
 await release();await release();const releaseNext=await next;assert.deepEqual(f.events,[true,false,true]);await releaseNext();assert.deepEqual(f.events,[true,false,true,false]);
});
test('leases for different exact tabs are independent',async()=>{
 const f=fixture(),a=await f.prepare(f.page(),()=>{}),b=await f.prepare(f.page(),()=>{});assert.deepEqual(f.events,[true,true]);await b();await a();assert.deepEqual(f.events,[true,true,false,false]);
});
test('revocation while enable is pending restores emulation and does not publish an input lease',async()=>{
 const enabled=deferred(),f=fixture(async value=>{if(value)await enabled.promise;});let revoked=false;
 const pending=f.prepare(f.page(),()=>{if(revoked)throw Error('revoked');});await new Promise(r=>setImmediate(r));revoked=true;enabled.resolve();await assert.rejects(pending,/revoked/);assert.deepEqual(f.events,[true,false]);
});
test('queued input revalidates authority before any preparation',async()=>{
 const f=fixture(),p=f.page(),release=await f.prepare(p,()=>{});const queued=f.prepare(p,()=>{throw Error('stale target');});await release();await assert.rejects(queued,/stale target/);assert.deepEqual(f.events,[true,false]);
});
test('uncertain enable attempts restoration; uncertain restoration disconnects without retry',async()=>{
 const first=fixture(async value=>{if(value)throw Error('lost enable reply');});await assert.rejects(first.prepare(first.page(),()=>{}),/lost enable/);assert.deepEqual(first.events,[true,false]);
 const second=fixture(async value=>{if(!value)throw Error('lost disable reply');});const release=await second.prepare(second.page(),()=>{});await assert.rejects(release(),/cleanup unconfirmed/);assert.deepEqual(second.events,[true,false,'disconnect']);
});
test('disconnected retirement releases ownership without sending new commands',async()=>{
 const f=fixture(),release=await f.prepare(f.page(),()=>{});await f.browser.close();await release();assert.deepEqual(f.events,[true,'disconnect']);await assert.rejects(f.prepare(f.page(),()=>{}),/closed/);
});
test('missing pinned exact-tab session refuses without attaching a new target',async()=>{
 const f=fixture();await assert.rejects(f.prepare({isClosed:()=>false},()=>{}),/unavailable/);assert.deepEqual(f.events,[]);
});

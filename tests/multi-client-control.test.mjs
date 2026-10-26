import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';
import {join} from 'node:path';import {tmpdir} from 'node:os';
import {Client} from '@modelcontextprotocol/sdk/client/index.js';
import {InMemoryTransport} from '@modelcontextprotocol/sdk/inMemory.js';
import {createServer} from '../dist/server.js';import {DesktopLease} from '../dist/desktop-lease.js';
const deferred=()=>{let resolve;return {promise:new Promise(r=>resolve=r),resolve:(v)=>resolve(v)};};
async function until(check){for(let i=0;i<500;i++){if(await check())return;await new Promise(r=>setTimeout(r,5));}throw Error('condition timeout');}
const text=r=>r.content.filter(x=>x.type==='text').map(x=>x.text).join('\n');
async function lab(t){
 const root=await mkdtemp(join(tmpdir(),'multi-controller-')),clients=[];
 t.after(async()=>{for(const f of clients){await f.client.close();await f.closeRuntime();}await rm(root,{recursive:true,force:true});});
 return async(options={},provider={},browser)=>{
  const lease=new DesktopLease(join(root,'gate'));
  const f=createServer({async call(){return [];},async revoke(){},...provider},undefined,browser,{desktopLease:lease,...options});
  const client=new Client({name:'multi-controller-test',version:'1'}),[ct,st]=InMemoryTransport.createLinkedPair();await f.server.connect(st);await client.connect(ct);
  let grant;const begin=()=>grant=f.authority?.begin('turn-'+Math.random(),60000);
  begin();
  const fields=()=>grant?{lease:grant.lease}:{};
  const call=(name,args={})=>client.callTool({name,arguments:{...fields(),...args}});
  const status=async()=>(await call('get_status')).structuredContent;
  const result={...f,client,lease,call,status,begin,cell:code=>call('js',{code}),release:()=>call('release_control'),stop:()=>f.authority.end(grant.lease,'stop')};clients.push(result);return result;
 };
}
test('both idle connections stay open; control spans cells; transfer clears bindings',async t=>{
 const connect=await lab(t),effects=[];
 const a=await connect({}, {async call(){effects.push('a');return [];}}),b=await connect({}, {async call(){effects.push('b');return [];}});
 assert.equal((await a.status()).desktop.busy,false);assert.equal((await b.status()).control.owned,false);
 await a.cell('let target=42;await cua.listApps({emit:false})');
 assert.equal((await a.status()).request.phase,'idle');assert.equal((await a.status()).control.owned,true);
 assert.equal((await b.cell('await cua.listApps()')).structuredContent.error.blocker.kind,'desktop_owner');assert.deepEqual(effects,['a']);
 assert.equal(text(await a.cell('nodeRepl.write(target)')),'42');
 assert.equal((await a.release()).structuredContent.cleanup,'confirmed');
 assert.equal((await b.cell('await cua.listApps({emit:false})')).isError,undefined);assert.deepEqual(effects,['a','b']);
 await b.release();assert.equal(text(await a.cell('nodeRepl.write(typeof target)')),'undefined');await a.release();
});
test('host Stop releases ownership between cells without closing either transport',async t=>{
 const connect=await lab(t),a=await connect({hostControlled:true}),b=await connect({hostControlled:true});
 await a.cell('let saved=1');assert.equal((await b.cell('nodeRepl.write("forbidden")')).isError,true);
 assert.equal((await a.stop()).cleanup,'confirmed');assert.equal(text(await b.cell('nodeRepl.write("next")')),'next');
 assert.equal((await b.stop()).cleanup,'confirmed');a.begin();assert.equal(text(await a.cell('nodeRepl.write(typeof saved)')),'undefined');await a.stop();
 const list=await a.client.listTools();assert.equal(list.tools.some(x=>x.name==='release_control'),false);
 assert.equal((await a.call('release_control')).isError,true);
});
test('foreign reset and disconnect cannot release the active controller',async t=>{
 const connect=await lab(t),a=await connect(),b=await connect();await a.cell('let saved=9');
 await b.call('js_reset');await b.client.close();await b.closeRuntime();
 assert.equal((await a.status()).desktop.ownedByConnection,true);assert.equal(text(await a.cell('nodeRepl.write(saved)')),'9');await a.release();
});
test('handoff waits for browser retirement acknowledgement; failed cleanup stays fenced',async t=>{
 const connect=await lab(t),entered=deferred(),cleanup=deferred();let fail=false,used=false;
 const browser={async call(){used=true;return [];},async revoke(){if(!used)return;entered.resolve();await cleanup.promise;if(fail)throw Error('uncertain browser retirement');used=false;},async close(){await this.revoke();}};
 const a=await connect({}, {},browser),b=await connect();await a.cell('await cua.listBrowsers({emit:false})');
 let released=false;const retiring=a.release().then(r=>{released=true;return r;});await entered.promise;
 assert.equal(released,false);assert.equal((await b.cell('nodeRepl.write("forbidden")')).isError,true);
 fail=true;cleanup.resolve();assert.equal((await retiring).structuredContent.error.cleanup,'unconfirmed');assert.equal((await b.cell('nodeRepl.write("forbidden")')).isError,true);
 fail=false;assert.equal((await a.release()).structuredContent.cleanup,'confirmed');assert.equal(text(await b.cell('nodeRepl.write("allowed")')),'allowed');await b.release();
});
test('standalone idle expiry retires bindings while preserving the connection',async t=>{
 const connect=await lab(t),a=await connect({controlIdleTimeoutMs:45}),b=await connect();await a.cell('let stale=1');
 await until(async()=>!(await a.status()).desktop.busy);
 assert.equal(text(await b.cell('nodeRepl.write("next")')),'next');await b.release();
 assert.equal(text(await a.cell('nodeRepl.write(typeof stale)')),'undefined');await a.release();
});
test('standalone idle timeout never interrupts a pending cell',async t=>{
 const connect=await lab(t),a=await connect({controlIdleTimeoutMs:30}),b=await connect();
 const running=a.cell('await new Promise(r=>setTimeout(r,130));nodeRepl.write("done")');
 await until(async()=>(await a.status()).request.phase==='evaluating');await new Promise(r=>setTimeout(r,65));
 assert.equal((await a.status()).control.owned,true);assert.equal((await b.cell('nodeRepl.write("forbidden")')).isError,true);
 assert.equal(text(await running),'done');await a.release();
});
test('legacy turn_ended retires an idle controller and clears its stale bindings',async t=>{
 const connect=await lab(t),a=await connect(),b=await connect();await a.cell('let old=1');
 assert.equal((await a.call('turn_ended',{hook_event_name:'Stop',session_id:'s',turn_id:'t'})).structuredContent.cleanup,'confirmed');
 assert.equal((await b.cell('nodeRepl.write(1)')).isError,undefined);await b.release();assert.equal(text(await a.cell('nodeRepl.write(typeof old)')),'undefined');await a.release();
});
test('idle peer refreshes retired native identity before reuse after another peer renews',async t=>{
 const connect=await lab(t);let reset=0,version=1,identity;
 const a=await connect({resetNativeIdentity(){reset++;identity=undefined;}},{async call(){identity??=version;assert.equal(identity,version);return [];}}),b=await connect();
 await a.cell('await cua.listApps({emit:false})');await a.release();assert.equal(reset,1);
 await b.cell('nodeRepl.write(1)');version++;await b.release();
 assert.equal((await a.cell('await cua.listApps({emit:false})')).isError,undefined);await a.release();assert.equal(reset,2);
});

test('duplicate compatibility end cannot retire a later controller session',async t=>{
 const connect=await lab(t),a=await connect(),b=await connect(),ended={hook_event_name:'Stop',session_id:'s',turn_id:'old'};
 await a.cell('let old=1');await a.call('turn_ended',ended);await a.cell('let current=2');
 assert.equal((await a.call('turn_ended',ended)).structuredContent.duplicate,true);
 assert.equal((await b.cell('nodeRepl.write("forbidden")')).isError,true);
 assert.equal(text(await a.cell('nodeRepl.write(current)')),'2');await a.release();
});

test('duplicate compatibility end joins the original cleanup rather than acknowledging early',async t=>{
 const connect=await lab(t),entered=deferred(),cleanup=deferred();let used=false;
 const a=await connect({}, {async call(){used=true;return [];},async revoke(){if(used){entered.resolve();await cleanup.promise;used=false;}}});
 await a.cell('await cua.listApps({emit:false})');const event={hook_event_name:'Stop',session_id:'s',turn_id:'same'};
 let firstDone=false,secondDone=false;const first=a.call('turn_ended',event).then(r=>{firstDone=true;return r;});await entered.promise;
 const second=a.call('turn_ended',event).then(r=>{secondDone=true;return r;});await new Promise(r=>setTimeout(r,20));
 assert.equal(firstDone,false);assert.equal(secondDone,false);assert.equal((await a.status()).desktop.busy,true);
 cleanup.resolve();assert.equal((await first).structuredContent.cleanup,'confirmed');assert.equal((await second).structuredContent.duplicate,true);
 assert.equal((await a.status()).desktop.busy,false);
});

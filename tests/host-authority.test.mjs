import test from 'node:test';
import assert from 'node:assert/strict';
import {HostAuthority} from '../dist/host-authority.js';
import {createServer} from '../dist/server.js';
import {Client} from '@modelcontextprotocol/sdk/client/index.js';
import {InMemoryTransport} from '@modelcontextprotocol/sdk/inMemory.js';
const deferred=()=>{let resolve,reject;const promise=new Promise((a,b)=>{resolve=a;reject=b;});return {promise,resolve,reject};};
const wait=async predicate=>{for(let n=0;n<500;n++){if(predicate())return;await new Promise(r=>setTimeout(r,5));}throw Error('Fixture condition timed out');};
const text=r=>r.content.filter(x=>x.type==='text').map(x=>x.text).join('\n');
async function fixture(t,provider={async call(){return [];}},browser){
 const resources=createServer({async revoke(){},...provider},undefined,browser,{hostControlled:true,hostCleanupTimeoutMs:500});
 const client=new Client({name:'host-fixture',version:'1'},{capabilities:{}}),[ct,st]=InMemoryTransport.createLinkedPair();
 await resources.server.connect(st);await client.connect(ct);
 t.after(async()=>{await client.close();await resources.closeRuntime();});
 return {...resources,client,cell:(lease,code)=>client.callTool({name:'js',arguments:{lease,code}})};
}
test('only host-issued live capabilities pass; labels, expired grants and reused turns do not',async()=>{
 const reasons=[],gate=new HostAuthority(async reason=>{reasons.push(reason);});
 assert.throws(()=>gate.assert('A'.repeat(43)),/authority/);
 const first=gate.begin('turn-one',60000);gate.assert(first.lease);assert.throws(()=>gate.assert('A'.repeat(43)),/authority/);
 assert.deepEqual(await gate.end(first.lease,'turn_end'),{phase:'idle',cleanup:'confirmed'});
 assert.throws(()=>gate.begin('turn-one',100),/already used/);assert.throws(()=>gate.assert(first.lease),/authority/);
 const second=gate.begin('turn-two',60000);await assert.rejects(gate.end(first.lease),/Foreign/);gate.assert(second.lease);
 await gate.disconnect();assert.deepEqual(reasons,['turn_end','disconnect']);assert.throws(()=>gate.begin('turn-three',10),/unavailable/);
});
test('Stop fences synchronously, deduplicates pending ends and prevents a new grant until cleanup',async()=>{
 const cleanup=deferred();let count=0;const gate=new HostAuthority(async()=>{count++;await cleanup.promise;});
 const grant=gate.begin('one',60000),stop=gate.end(grant.lease);assert.throws(()=>gate.assert(grant.lease),/authority/);assert.throws(()=>gate.begin('two',100),/unavailable/);
 assert.equal(gate.end(grant.lease),stop);assert.equal(gate.status().phase,'retiring');cleanup.resolve();assert.equal((await stop).cleanup,'confirmed');assert.equal(count,1);
 assert.equal((await gate.end(grant.lease)).cleanup,'confirmed');const next=gate.begin('two',100);assert.notEqual(next.lease,grant.lease);await gate.disconnect();
});
test('deadline expires idle bindings and closes admission without a model notification',async()=>{
 const cleanup=deferred(),gate=new HostAuthority(async()=>cleanup.promise);const grant=gate.begin('expiring',15);
 await wait(()=>gate.status().phase==='retiring');assert.throws(()=>gate.assert(grant.lease),/authority/);cleanup.resolve();await wait(()=>gate.status().phase==='idle');await gate.disconnect();
});
test('unconfirmed cleanup stays fenced despite late success; explicit host retry can recover',async()=>{
 const late=deferred();let calls=0;const gate=new HostAuthority(async()=>{if(++calls===1)await late.promise;},15);
 const grant=gate.begin('one',60000);assert.equal((await gate.end(grant.lease)).cleanup,'unconfirmed');assert.equal(gate.status().phase,'failed');
 late.resolve();await new Promise(r=>setImmediate(r));assert.equal(gate.status().phase,'failed');assert.throws(()=>gate.begin('two',100),/unavailable/);
 assert.equal((await gate.end(grant.lease)).cleanup,'confirmed');gate.begin('two',100);await gate.disconnect();
});
test('disconnect during retirement is terminal even when the earlier Stop finishes',async()=>{
 const cleanup=deferred(),gate=new HostAuthority(async()=>cleanup.promise);const grant=gate.begin('one',60000),stop=gate.end(grant.lease),disconnect=gate.disconnect();
 assert.equal(stop,disconnect);cleanup.resolve();assert.deepEqual(await stop,{phase:'closed',cleanup:'confirmed'});assert.throws(()=>gate.begin('two',100),/unavailable/);
});
test('MCP tools cannot mint authority or retire a host turn using compatibility labels',async t=>{
 const f=await fixture(t),listed=await f.client.listTools();assert.equal(listed.tools.some(x=>x.name==='turn_ended'),false);
 for(const tool of listed.tools.filter(x=>x.name!=='get_status'))assert.ok(tool.inputSchema.required.includes('lease'));
 assert.equal((await f.client.callTool({name:'get_status',arguments:{}})).isError,undefined);
 const missing=await f.client.callTool({name:'js',arguments:{code:'nodeRepl.write("must not run")'}});assert.equal(missing.isError,true);assert.doesNotMatch(text(missing),/must not run/);
 const grant=f.authority.begin('host-turn',60000);assert.equal(text(await f.cell(grant.lease,'let value=41;nodeRepl.write(value+1)')),'42');
 const forged=await f.client.callTool({name:'turn_ended',arguments:{lease:grant.lease,hook_event_name:'turn_end',session_id:'forged',turn_id:'forged'}});assert.equal(forged.isError,true);f.authority.assert(grant.lease);
 const reset=await f.client.callTool({name:'js_reset',arguments:{lease:'A'.repeat(43)}});assert.equal(reset.isError,true);assert.equal(text(await f.cell(grant.lease,'nodeRepl.write(value)')),'41');
 await f.authority.end(grant.lease);const next=f.authority.begin('next',60000);assert.equal((await f.cell(grant.lease,'nodeRepl.write("stale")')).isError,true);
 assert.equal(text(await f.cell(next.lease,'nodeRepl.write(typeof value)')),'undefined');
});
test('host acknowledgement waits for both provider cleanup and the pending native reply',async t=>{
 const delivered=deferred(),reply=deferred(),nativeCleanup=deferred(),browserCleanup=deferred();let context;
 const provider={async call(_m,_a,c){context=c;delivered.resolve();return reply.promise;},async revoke(){await nativeCleanup.promise;}};
 const browser={async call(){throw Error('unused');},async revoke(){await browserCleanup.promise;},async close(){}};
 const f=await fixture(t,provider,browser),grant=f.authority.begin('one',60000);
 const executing=f.cell(grant.lease,'await cua.listApps({emit:false});await cua.listApps({emit:false});');await delivered.promise;
 let acknowledged=false;const stop=f.authority.end(grant.lease).then(r=>{acknowledged=true;return r;});assert.equal(context.signal.aborted,true);await executing;
 assert.equal(context.signal.aborted,true);nativeCleanup.resolve();browserCleanup.resolve();await new Promise(r=>setTimeout(r,20));assert.equal(acknowledged,false);
 reply.resolve([]);assert.equal((await stop).cleanup,'confirmed');assert.equal(f.runtime.inFlight.size,0);
 const next=f.authority.begin('two',60000);assert.equal(text(await f.cell(next.lease,'nodeRepl.write("recovered")')),'recovered');
});
test('host Stop also drains pending browser dispatch and fences chained native input',async t=>{
 const delivered=deferred(),reply=deferred();let nativeCalls=0;
 const f=await fixture(t,{async call(){nativeCalls++;return [];}},{async call(_r,c){delivered.resolve(c);return reply.promise;},async revoke(){},async close(){}});
 const grant=f.authority.begin('one',60000),executing=f.cell(grant.lease,'await cua.listBrowsers({emit:false});await cua.listApps({emit:false});');const context=await delivered.promise;
 let done=false;const stopped=f.authority.end(grant.lease).then(r=>{done=true;return r;});await executing;await new Promise(r=>setImmediate(r));assert.equal(done,false);assert.equal(context.signal.aborted,true);
 reply.resolve([]);assert.equal((await stopped).cleanup,'confirmed');assert.equal(nativeCalls,0);
});
test('runtime revalidates authorization after evaluator startup before sending code',async t=>{
 const f=await fixture(t);let allowed=true,checks=0;
 const result=await f.runtime.execute('nodeRepl.write("must not execute")',1000,undefined,()=>{checks++;if(!allowed)throw Error('revoked');if(checks===1)allowed=false;});
 // An authorization error during startup is reported as an execution failure.
 assert.equal(result.isError,true);assert.match(text(result),/revoked/);assert.doesNotMatch(text(result),/must not execute/);assert.ok(checks>=2);assert.equal(f.runtime.inFlight.size,0);
});
test('host mode refuses a provider without an acknowledged retirement boundary',()=>{
 assert.throws(()=>createServer({async call(){}},undefined,undefined,{hostControlled:true}),/acknowledge retirement/);
});
test('turn retirement clears registered module authority and rejects late path publication',async t=>{
 const {mkdtemp,mkdir,rm,realpath}=await import('node:fs/promises');const {join}=await import('node:path');const {tmpdir}=await import('node:os');
 const root=await mkdtemp(join(tmpdir(),'host-module-')),path=join(root,'node_modules');await mkdir(path);t.after(()=>rm(root,{recursive:true,force:true}));
 const f=await fixture(t),grant=f.authority.begin('one',60000);
 await f.runtime.addModuleDirectory(path,()=>f.authority.assert(grant.lease));assert.deepEqual(f.runtime.moduleDirectories,[await realpath(path)]);
 await f.authority.end(grant.lease);assert.deepEqual(f.runtime.moduleDirectories,[]);
 let checks=0;await assert.rejects(f.runtime.addModuleDirectory(path,()=>{if(++checks===2)throw Error('late stale authority');}),/late stale/);assert.deepEqual(f.runtime.moduleDirectories,[]);
});


test('configured cold-browser cell budget is forwarded through MCP while explicit deadlines remain authoritative',async t=>{
 for(const [configured,expected] of [[undefined,30000],[90000,90000]]){
  const resources=createServer({async call(){return[];},async revoke(){}},undefined,undefined,{hostControlled:true,...(configured===undefined?{}:{defaultExecutionTimeoutMs:configured})});
  const client=new Client({name:'deadline-boundary',version:'1'},{capabilities:{}}),[ct,st]=InMemoryTransport.createLinkedPair();await resources.server.connect(st);await client.connect(ct);t.after(async()=>{await client.close();await resources.closeRuntime();});
  const forwarded=[];const original=resources.runtime.execute.bind(resources.runtime);resources.runtime.execute=(...args)=>{forwarded.push(args[1]);return original(...args);};
  const grant=resources.authority.begin('deadline-'+String(configured),600000);
  const first=await client.callTool({name:'js',arguments:{lease:grant.lease,code:'nodeRepl.write(42)'}});assert.equal(first.isError,undefined);assert.equal(forwarded[0],expected);
  const explicit=await client.callTool({name:'js',arguments:{lease:grant.lease,code:'nodeRepl.write(43)',timeout_ms:1500}});assert.equal(explicit.isError,undefined);assert.equal(forwarded[1],1500);
  await resources.authority.end(grant.lease);
 }
 assert.throws(()=>createServer({async call(){}},undefined,undefined,{defaultExecutionTimeoutMs:90001}),/deadline/);
});

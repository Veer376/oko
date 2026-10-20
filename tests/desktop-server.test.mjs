import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {createServer} from '../dist/server.js';
import {DesktopLease} from '../dist/desktop-lease.js';
import {Client} from '@modelcontextprotocol/sdk/client/index.js';
import {InMemoryTransport} from '@modelcontextprotocol/sdk/inMemory.js';
test('competing MCP clients refuse until Stop drains pending input; closing an idle competitor cannot release ownership',async t=>{
 const root=await mkdtemp(join(tmpdir(),'desktop-mcp-'));t.after(()=>rm(root,{recursive:true,force:true}));
 let delivered,reply;const seen=new Promise(r=>delivered=r),pending=new Promise(r=>reply=r);
 async function connect(provider){
  const f=createServer(provider,undefined,undefined,{desktopLease:new DesktopLease(join(root,'lease')),hostControlled:true});
  const c=new Client({name:'desktop-test',version:'1'}),[ct,st]=InMemoryTransport.createLinkedPair();
  await f.server.connect(st);await c.connect(ct);return {...f,c};
 }
 const a=await connect({async revoke(){},async call(){delivered();return pending;}});
 const b=await connect({async revoke(){},async call(){throw Error('competing input reached provider');}});
 const ga=a.authority.begin('a',60000),gb=b.authority.begin('b',60000);
 const running=a.c.callTool({name:'js',arguments:{lease:ga.lease,code:'await cua.listApps({emit:false})'}});await seen;
 const busy=await b.c.callTool({name:'js',arguments:{lease:gb.lease,code:'await cua.listApps()'}});assert.equal(busy.isError,true);assert.match(busy.content[0].text,/busy/);
 let stopped=false;const stop=a.authority.end(ga.lease).then(x=>{stopped=true;return x;});
 await new Promise(r=>setTimeout(r,15));assert.equal(stopped,false);
 await b.c.close();await b.closeRuntime();assert.equal((await new DesktopLease(join(root,'lease')).status()).busy,true);
 reply([]);assert.equal((await stop).cleanup,'confirmed');assert.equal((await running).isError,true);
 assert.equal((await new DesktopLease(join(root,'lease')).status()).busy,false);
 await a.c.close();await a.closeRuntime();
});

test('renewal refuses the submitted cell, destroys old bindings and permits fresh observation',async t=>{
 const root=await mkdtemp(join(tmpdir(),'renew-mcp-'));t.after(()=>rm(root,{recursive:true,force:true}));
 let expired=false,renewed=0,calls=0;
 const f=createServer({async revoke(){},async call(){calls++;return [];}},undefined,undefined,{desktopLease:new DesktopLease(join(root,'lease')),readiness:{async inspect(){return expired?'idle_expired':'valid';},async renew(){renewed++;expired=false;}}});
 const c=new Client({name:'renew-test',version:'1'}),[ct,st]=InMemoryTransport.createLinkedPair();await f.server.connect(st);await c.connect(ct);t.after(async()=>{await c.close();await f.closeRuntime();});
 assert.equal((await c.callTool({name:'js',arguments:{code:'let oldBinding=42'}})).isError,undefined);
 expired=true;
 const result=await c.callTool({name:'js',arguments:{code:'await cua.listApps();nodeRepl.write("must not execute")'}});
 assert.equal(result.isError,true);assert.equal(result.structuredContent.error.code,'native_context_reset');assert.equal(result.structuredContent.error.delivery,'not_dispatched');assert.equal(renewed,1);assert.equal(calls,0);
 const fresh=await c.callTool({name:'js',arguments:{code:'nodeRepl.write(typeof oldBinding);await cua.listApps({emit:false})'}});
 assert.equal(fresh.content[0].text,'undefined');assert.equal(calls,1);
});

test('Stop retains desktop admission until pending renewal settles and never evaluates the cell',async t=>{
 const root=await mkdtemp(join(tmpdir(),'renew-stop-'));t.after(()=>rm(root,{recursive:true,force:true}));let entered,release,calls=0;
 const started=new Promise(r=>entered=r),held=new Promise(r=>release=r),lease=new DesktopLease(join(root,'lease'));
 const f=createServer({async revoke(){},async call(){calls++;return [];}},undefined,undefined,{hostControlled:true,desktopLease:lease,readiness:{async inspect(){return 'idle_expired';},async renew(){entered();await held;}}});
 const c=new Client({name:'renew-stop',version:'1'}),[ct,st]=InMemoryTransport.createLinkedPair();await f.server.connect(st);await c.connect(ct);
 const grant=f.authority.begin('renew-stop',60000);const running=c.callTool({name:'js',arguments:{code:'await cua.listApps()',lease:grant.lease}});await started;
 let stopped=false;const stop=f.authority.end(grant.lease).then(x=>{stopped=true;return x;});await new Promise(r=>setTimeout(r,20));assert.equal(stopped,false);assert.equal((await lease.status()).busy,true);
 release();await running;assert.equal((await stop).cleanup,'confirmed');assert.equal(calls,0);assert.equal((await lease.status()).busy,false);await c.close();await f.closeRuntime();
});

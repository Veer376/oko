import assert from 'node:assert/strict';
import {mkdtemp,rm,writeFile} from 'node:fs/promises';
import {tmpdir} from 'node:os';import {join} from 'node:path';
import {createServer} from '/Users/aryaveer/Projects/companion-computer-use/dist/server.js';
import {DesktopLease} from '/Users/aryaveer/Projects/companion-computer-use/dist/desktop-lease.js';
import {Client} from '/Users/aryaveer/Projects/companion-computer-use/node_modules/@modelcontextprotocol/sdk/dist/esm/client/index.js';
import {InMemoryTransport} from '/Users/aryaveer/Projects/companion-computer-use/node_modules/@modelcontextprotocol/sdk/dist/esm/inMemory.js';
const root=await mkdtemp(join(tmpdir(),'cu-admission-probe-')),path=join(root,'lease'),connections=[],report={rows:[],limitations:['Actual frozen server/runtime with in-memory MCP and controlled native provider; no real application input.']};
async function connect(provider){const fixture=createServer(provider,undefined,undefined,{desktopLease:new DesktopLease(path),hostControlled:true});const client=new Client({name:'admission-diagnosis',version:'1'});const [ct,st]=InMemoryTransport.createLinkedPair();await fixture.server.connect(st);await client.connect(ct);const grant=fixture.authority.begin('probe-'+connections.length,60000);const connection={...fixture,client,grant};connections.push(connection);return connection;}
const call=(c,code)=>c.client.callTool({name:'js',arguments:{lease:c.grant.lease,code}});
const status=()=>new DesktopLease(path).status();
try{
 const a=await connect({async revoke(){},async call(){return [];}}),b=await connect({async revoke(){},async call(){return [];}});
 assert.notEqual((await call(a,'nodeRepl.write("A")')).isError,true);assert.notEqual((await call(b,'nodeRepl.write("B")')).isError,true);
 assert.equal((await status()).busy,false);report.rows.push({scenario:'idle_connections_valid_authority',bothCellsAccepted:true,lockReleasedBetweenCells:true});
 await a.client.close();await a.closeRuntime();await b.client.close();await b.closeRuntime();
 let enter,reply;const entered=new Promise(r=>enter=r),waiting=new Promise(r=>reply=r);
 const c=await connect({async revoke(){},async call(){enter();return waiting;}}),d=await connect({async revoke(){},async call(){return [];}});
 const running=call(c,'await cua.listApps({emit:false});');await entered;
 const blocked=await call(d,'nodeRepl.write("BLOCKED")');assert.equal(blocked.structuredContent.error.code,'competing_client');assert.equal((await status()).busy,true);
 await d.client.close();await d.closeRuntime();assert.equal((await status()).busy,true);
 let finished=false;const stop=c.authority.end(c.grant.lease,'stop').then(r=>{finished=true;return r;});await new Promise(r=>setTimeout(r,20));assert.equal(finished,false);reply([]);assert.equal((await stop).cleanup,'confirmed');await running;assert.equal((await status()).busy,false);
 report.rows.push({scenario:'different_clients_active_input',competitorRefused:true,idleCompetitorClosePreservedOwner:true,stopWaitedForReply:true,cleanup:'confirmed'});await c.client.close();await c.closeRuntime();
 let thirdCalls=0;
 const e=await connect({async revoke(){},async call(){return [];}}),f=await connect({async revoke(){},async call(){thirdCalls++;return [];}});
 const first=call(e,'await new Promise(()=>{});nodeRepl.write("FORBIDDEN_LATE");');
 for(let i=0;i<100&&!(await status()).busy;i++)await new Promise(r=>setTimeout(r,10));
 assert.equal((await status()).busy,true);await new Promise(r=>setTimeout(r,40));
 const rejectedSameConnection=await call(e,'nodeRepl.write("SECOND")');assert.equal(rejectedSameConnection.structuredContent.error.code,'competing_client');
 const afterRejected=(await status()).busy;
 let thirdResult;
 if(!afterRejected)thirdResult=await call(f,'await cua.listApps({emit:false});');
 report.rows.push({scenario:'same_connection_overlapping_calls',secondCallRefused:true,firstStillEvaluating:true,lockRetainedAfterRefusal:afterRejected,thirdClientWasAdmitted:!!thirdResult&&!thirdResult.isError,thirdProviderCalls:thirdCalls,defect:!afterRejected});
 await e.authority.end(e.grant.lease,'stop');await first;await f.authority.end(f.grant.lease,'turn_end');
 report.completed=true;
}catch(error){report.completed=false;report.error=error.stack;process.exitCode=1;}
finally{for(const c of connections){try{await c.client.close();await c.closeRuntime();}catch{}}await writeFile('/tmp/companion-admission-probe.json',JSON.stringify(report,null,2)+'\n');console.log(JSON.stringify(report));await rm(root,{recursive:true,force:true});}

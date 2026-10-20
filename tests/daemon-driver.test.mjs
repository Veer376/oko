import test from 'node:test';
import assert from 'node:assert/strict';
import {createServer} from 'node:net';
import {mkdtemp,writeFile,chmod,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {DaemonSocketDriverClient} from '../dist/daemon-driver.js';

async function fixture(t,onCall,metadata={contract_version:'0.8.0-opensky.1',tools_list_schema_version:'1',embedded:false,pid:123}){
 const dir=await mkdtemp(join(tmpdir(),'daemon-driver-')),path=join(dir,'d.sock'),binary=join(dir,'driver');
 await writeFile(binary,`#!${process.execPath}\nif(process.argv.includes('--version'))process.stdout.write('opensky-driver 1');else if(process.argv.includes('--opensky-driver-identity'))process.stdout.write(JSON.stringify({product:'opensky-driver',protocolVersion:1,inputCompatibility:'token-only-v1',windowStateViewCompatibility:'compact-v1'}));else if(!process.argv.includes('status'))process.exitCode=2;`);await chmod(binary,0o700);
 const sockets=new Set(),requests=[];const server=createServer(s=>{
  sockets.add(s);s.on('error',()=>{});s.once('close',()=>sockets.delete(s));let pending='';
  s.on('data',bytes=>{pending+=bytes;let at;while((at=pending.indexOf('\n'))>=0){const req=JSON.parse(pending.slice(0,at));pending=pending.slice(at+1);requests.push(req);
   if(req.method==='metadata')s.write(JSON.stringify({ok:true,result:metadata})+'\n');else onCall(req,s);
  }});
 });await new Promise(resolve=>server.listen(path,resolve));
 t.after(async()=>{for(const s of sockets)s.destroy();await new Promise(resolve=>server.close(resolve));await rm(dir,{recursive:true,force:true});});
 const make=(timeout=1000,maxBytes)=>new DaemonSocketDriverClient({binaryPath:binary,socket:path,autoStart:false},timeout,maxBytes);
 return {requests,make,metadata};
}
const success=(s,value)=>s.write(JSON.stringify({ok:true,result:{content:[],structuredContent:value}})+'\n');
test('metadata precedes dispatch, exact session namespace and image mapping are retained',async t=>{
 const f=await fixture(t,(req,s)=>s.write(JSON.stringify({ok:true,result:{content:[{type:'image',data:'aGVsbG8=',mimeType:'image/png'}],structuredContent:{session:req.args.session}}})+'\n'));
 const result=await f.make().call('get_window_state',{session:'owned',element_index:4,snapshot_id:'s',element_token:'s:4'});
 assert.equal(result.structured.screenshot_png_b64,'aGVsbG8=');assert.equal(result.structured.session,'owned');
 assert.equal(f.requests[1].session_id,'cli-explicit');assert.equal(f.requests[1].args.element_index,undefined);assert.equal(f.requests[1].args.full_output,true);
});
test('Stop uses a separate socket and completes while the input reply is pending',async t=>{
 let admitted,held;const entered=new Promise(r=>admitted=r);
 const f=await fixture(t,(req,s)=>{if(req.name==='type_text'){held=s;admitted();}else success(s,{session:req.args.session,active:false});});
 const driver=f.make(),input=driver.call('type_text',{session:'owned'});await entered;
 const stop=await driver.call('end_session',{session:'owned'});assert.equal(stop.structured.active,false);
 success(held,{effect:'partial'});await input;
 assert.deepEqual(f.requests.filter(r=>r.method==='call').map(r=>r.name),['type_text','end_session']);
});
test('wrong daemon metadata and replaced daemon refuse before input',async t=>{
 const f=await fixture(t,(req,s)=>success(s,{}));const driver=f.make();await driver.call('list_apps',{session:'owned'});
 f.metadata.pid++;await assert.rejects(driver.call('click',{session:'owned'}),e=>e.code==='daemon_replaced'&&e.details.delivery==='not_dispatched');
 f.metadata.contract_version='other';await assert.rejects(f.make().call('click',{session:'owned'}),e=>e.code==='daemon_metadata_mismatch');
 assert.equal(f.requests.filter(r=>r.method==='call').length,1);
});
test('lost reply and malformed reply preserve uncertainty and never replay',async t=>{
 for(const mode of ['lost','malformed']){
  const f=await fixture(t,(req,s)=>mode==='lost'?s.end():s.end('not-json\n'));
  await assert.rejects(f.make().call('click',{session:'owned'}),e=>e.details.delivery==='unknown');
  assert.equal(f.requests.filter(r=>r.method==='call').length,1);
 }
});
test('deadline and oversized replies close only their owned request without replay',async t=>{
 const f=await fixture(t,(req,s)=>{if(req.name==='large')s.write('x'.repeat(500));});
 await assert.rejects(f.make(100).call('click',{session:'owned'}),e=>e.code==='daemon_transport_timeout'&&e.details.delivery==='unknown');
 await assert.rejects(f.make(1000,256).call('large',{session:'owned'}),e=>e.code==='daemon_response_bound');
 assert.equal(f.requests.filter(r=>r.method==='call').length,2);
});
test('session-less calls refuse before connecting; arguments freeze across readiness',async t=>{
 const f=await fixture(t,(req,s)=>success(s,req.args));const driver=f.make();await assert.rejects(driver.call('click',{}),e=>e.code==='daemon_session_required');assert.equal(f.requests.length,0);
 const args={session:'original',text:'fixture'};const pending=driver.call('type_text',args);args.session='other';args.text='changed';const result=await pending;assert.equal(result.structured.session,'original');assert.equal(result.structured.text,'fixture');
});
test('structured native error and exact cleanup receipts survive normalization',async t=>{
 const f=await fixture(t,(req,s)=>s.write(JSON.stringify({ok:true,result:{isError:true,content:[{type:'text',text:'fixture refusal'}],structuredContent:{code:'fixture_refusal',delivery:{mode:'unknown'}}}})+'\n'));
 await assert.rejects(f.make().call('click',{session:'owned'}),e=>e.code==='fixture_refusal'&&e.details.code==='fixture_refusal'&&e.details.delivery.mode==='unknown');
});
test('pending native cleanup keeps its code for the independent Stop owner',async t=>{
 const f=await fixture(t,(req,s)=>s.write(JSON.stringify({ok:true,result:{isError:true,content:[{type:'text',text:'cleanup pending'}],structuredContent:{code:'session_cleanup_pending',session:req.args.session,cleanup_complete:false,cleanup_in_progress:true}}})+'\n'));
 await assert.rejects(f.make().call('end_session',{session:'owned'}),e=>e.code==='session_cleanup_pending'&&e.details.session==='owned'&&e.details.cleanup_in_progress===true);
});

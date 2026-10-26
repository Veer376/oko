// Explicit disposable-profile acceptance. No personal policy, target mutation or browser attachment.
import assert from 'node:assert/strict';
import {readFile,writeFile,mkdir,symlink,access} from 'node:fs/promises';
import {join,resolve} from 'node:path';import {homedir} from 'node:os';import {randomUUID,createHash} from 'node:crypto';import {execFileSync} from 'node:child_process';
import {Client} from '@modelcontextprotocol/sdk/client/index.js';
import {StdioClientTransport} from '@modelcontextprotocol/sdk/client/stdio.js';
import {HostTestTransport} from './lib/host-test-transport.mjs';
import {nativeQuery} from '../dist/native-readiness.js';
const read=async p=>JSON.parse(await readFile(p,'utf8')),save=async(p,v)=>writeFile(p,JSON.stringify(v,null,2)+'\n',{mode:0o600}),sleep=ms=>new Promise(r=>setTimeout(r,ms));
const profilePath=process.argv[2];if(!profilePath||!resolve(profilePath).startsWith('/private/tmp/'))throw Error('Supply a disposable /private/tmp installed profile');
const base=await read(profilePath),run=randomUUID(),root='/private/tmp/cmu-'+run.slice(0,8);await mkdir(root,{mode:0o700});
const report={run,root,release:base.release,rows:[],measurements:{stopMs:[],handoffMs:[]},limits:['Signed helper, independent host-controlled/standalone MCP processes and actual native session retirement.','No physical application input, browser attachment or actual Companion GUI Stop acceptance.','Crash fences are intentionally retained in disposable homes; no PID-only record deletion.']},profiles=[],clients=[];
const add=v=>{report.rows.push(v);console.log(JSON.stringify(v));};
const text=r=>r.content.filter(x=>x.type==='text').map(x=>x.text).join('\n');
async function until(check,tries=400){for(let i=0;i<tries;i++){if(await check())return;await sleep(20);}throw Error('Acceptance condition timeout');}
async function variant(name,idle='2s'){
 const home=join(root,name),runtime=join(home,'runtime');await mkdir(runtime,{recursive:true,mode:0o700});
 for(const name of ['dist','node_modules','vendor','package.json','cua-LICENSE.md'])await symlink(join(base.runtime,name),join(runtime,name));
 await writeFile(join(runtime,'bootstrap.py'),await readFile(join(base.runtime,'bootstrap.py')),{mode:0o700});
 const manifest=await read(join(base.runtime,'native-manifest.json'));manifest.idle_timeout=idle;manifest.expires_after='5m';await save(join(runtime,'native-manifest.json'),manifest);
 const files={...base.files,'native-manifest.json':createHash('sha256').update(await readFile(join(runtime,'native-manifest.json'))).digest('hex')};
 const p={...base,runtime,files,release:createHash('sha256').update(JSON.stringify(files)).digest('hex').slice(0,20),home:join(home,'personal'),desktopLease:join(home,'desktop.lock'),path:join(home,'connection.json')};await save(p.path,p);profiles.push(p);return p;
}
async function connect(p,name,host=false){
 const env={PATH:process.env.PATH,HOME:homedir(),TMPDIR:process.env.TMPDIR};
 const args=[join(p.runtime,'bootstrap.py'),'--profile',p.path];
 const transport=host?new HostTestTransport(args,{executable:'/usr/bin/python3',env:{...env,COMPANION_CUA_HOST_FD:'3'}}):new StdioClientTransport({command:'/usr/bin/python3',args,env,stderr:'pipe'});
 const client=new Client({name:'multi-client-'+name,version:'1'}),c={p,name,client,transport,host};
 if(!host){let seen='';transport.stderr?.on('data',b=>{seen+=b.toString();if(seen.length>8192)seen=seen.slice(-8192);try{c.startupIssue=JSON.parse(seen.trim().split('\n').at(-1)).computerUseError;}catch{}});}
 await client.connect(transport);clients.push(c);return c;
}
const grant=async c=>c.grant=await c.transport.control('begin',{turnId:randomUUID(),ttlMs:120000});
const call=(c,name,args={})=>c.client.callTool({name,arguments:{...(c.grant?{lease:c.grant.lease}:{}),...args}});
const cell=(c,code)=>call(c,'js',{code,timeout_ms:15000});const status=c=>call(c,'get_status').then(r=>r.structuredContent);
const end=async(c,reason='turn_end')=>{const r=await c.transport.control('end',{lease:c.grant.lease,reason});assert.equal(r.cleanup,'confirmed');c.grant=undefined;};
const release=async c=>assert.equal((await call(c,'release_control')).structuredContent.cleanup,'confirmed');
const inventory=p=>nativeQuery(join(p.home,'driver.sock'),'sessions_list');
try{
 const p=await variant('shared','5s'),a=await connect(p,'host-A',true);await grant(a);
 assert.notEqual((await cell(a,'let saved=42;await cua.listApps({emit:false})')).isError,true);
 const b=await connect(p,'standalone-B');assert.equal((await status(b)).control.owned,false);
 assert.equal((await cell(b,'nodeRepl.write("forbidden")')).structuredContent.error.blocker.kind,'desktop_owner');
 assert.equal(text(await cell(a,'nodeRepl.write(saved)')),'42');await end(a);await release(b);
 add({scenario:'connect_during_active_controller',passed:true});
 for(const phase of ['exploratory','final']){
  const count=phase==='exploratory'?10:30;
  for(let i=0;i<count;i++){
   const handoffStart=performance.now();await grant(a);assert.notEqual((await cell(a,'let bound=1;await cua.listApps({emit:false})')).isError,true);
   assert.equal((await cell(b,'nodeRepl.write("forbidden")')).structuredContent.error.code,'competing_client');
   const running=cell(a,'await new Promise(()=>{});nodeRepl.write("forbidden late")');await until(async()=>(await status(a)).request.phase==='evaluating');
   const stopStart=performance.now();await end(a,'stop');report.measurements.stopMs.push(performance.now()-stopStart);assert.equal((await running).isError,true);
   assert.equal((await inventory(p)).count,0);
   assert.notEqual((await cell(b,'let bound=2;await cua.listApps({emit:false})')).isError,true);
   await grant(a);assert.equal((await cell(a,'nodeRepl.write("forbidden")')).structuredContent.error.code,'competing_client');await end(a);
   await release(b);report.measurements.handoffMs.push(performance.now()-handoffStart);assert.equal((await inventory(p)).count,0);
   assert.equal(text(await cell(b,'nodeRepl.write(typeof bound)')),'undefined');await release(b);
  }
  add({scenario:'paired_handoff_stop_native_cleanup',phase,trials:count,passed:count});
 }
 const previousPID=(await nativeQuery(join(p.home,'driver.sock'),'metadata')).pid;
 await until(async()=>(await nativeQuery(join(p.home,'driver.sock'),'authorization_status')).capability_manifest.lifetime_state==='idle_expired',600);
 const renewed=await cell(b,'nodeRepl.write("forbidden replay")');assert.equal(renewed.structuredContent.error.code,'native_context_reset');assert.equal(renewed.structuredContent.error.delivery,'not_dispatched');await release(b);
 const currentPID=(await nativeQuery(join(p.home,'driver.sock'),'metadata')).pid;assert.notEqual(currentPID,previousPID);
 await grant(a);assert.notEqual((await cell(a,'await cua.listApps({emit:false})')).isError,true);await end(a);
 add({scenario:'renewal_with_idle_peer_and_old_native_identity',passed:true,helperChanged:true,noReplay:true});
 // Exercise the actual production 60-second idle boundary without a pending cell.
 await cell(b,'let expires=1');console.log(JSON.stringify({progress:'waiting_for_production_idle_deadline'}));
 await until(async()=>!(await status(b)).desktop.busy,3500);
 const afterIdle=await cell(b,'nodeRepl.write(typeof expires)');
 if(afterIdle.isError){assert.equal(afterIdle.structuredContent.error.code,'native_context_reset');assert.equal(afterIdle.structuredContent.error.delivery,'not_dispatched');assert.equal(text(await cell(b,'nodeRepl.write(typeof expires)')),'undefined');}
 else assert.equal(text(afterIdle),'undefined');await release(b);
 add({scenario:'standalone_production_idle_expiry',seconds:60,passed:true});
 // Two disposable crash cases: an idle connection and an active JS-only controller.
 for(const active of [false,true]){
  const q=await variant(active?'crash-active':'crash-idle','2m'),c=await connect(q,'crash',true);await grant(c);
  if(active)await cell(c,'let retained=1');
  c.crashed=true;c.transport.child.kill('SIGKILL');await c.transport.exited;
  let refused=false;try{const unexpected=await connect(q,'after-crash',true);await unexpected.client.close();}catch(error){refused=true;}
  assert.equal(refused,true);assert.equal((await inventory(q)).count,0);
  add({scenario:active?'active_crash_fence':'idle_crash_fence',passed:true});
 }
 report.complete=true;
}catch(error){report.complete=false;report.error=error.message;process.exitCode=1;}
finally{
 let cleanup=true;
 for(const c of clients)if(!c.crashed)try{if(c.grant)await end(c);else if(!c.host)await release(c);await c.client.close();if(c.host)await c.transport.close();}catch(error){cleanup=false;add({scenario:'client_cleanup',name:c.name,error:error.message});}
 for(const p of profiles)try{
  const socket=join(p.home,'driver.sock'),sessions=await inventory(p);assert.equal(sessions.count,0);assert.equal(sessions.unresolved_cleanup,0);
  const meta=await nativeQuery(socket,'metadata');
  const script="import socket,json,sys;s=socket.socket(socket.AF_UNIX);s.connect(sys.argv[1]);s.sendall((json.dumps({'method':'retire_if_quiescent','args':{'expected_pid':int(sys.argv[2])}})+'\\n').encode());print(s.makefile().readline())";
  const proof=JSON.parse(execFileSync('/usr/bin/python3',['-c',script,socket,String(meta.pid)],{encoding:'utf8'}));assert.equal(proof.result.cleanup,'confirmed');execFileSync(join(p.helperApp,'Contents/MacOS/opensky-driver'),['stop','--socket',socket,'--expected-pid',String(meta.pid)]);
 }catch(error){cleanup=false;add({scenario:'helper_cleanup',home:p.home,error:error.message});}
 report.latency=Object.fromEntries(Object.entries(report.measurements).map(([k,v])=>{const sorted=[...v].sort((a,b)=>a-b);return [k,{count:v.length,median:sorted[Math.floor(sorted.length/2)],p95:sorted[Math.max(0,Math.ceil(sorted.length*.95)-1)]}];}));
 report.cleanupConfirmed=cleanup;if(!cleanup)process.exitCode=1;await save(join(root,'report.json'),report);await save('/tmp/companion-multiclient-signed.json',report);console.log(JSON.stringify({complete:report.complete,cleanupConfirmed:cleanup,error:report.error,root}));
}

import assert from 'node:assert/strict';
import {readFile,writeFile,mkdir,symlink,readdir,access} from 'node:fs/promises';
import {join} from 'node:path';import {homedir} from 'node:os';import {randomUUID,createHash} from 'node:crypto';import {execFileSync} from 'node:child_process';
import {Client} from '/Users/aryaveer/Projects/companion-computer-use/node_modules/@modelcontextprotocol/sdk/dist/esm/client/index.js';
import {HostTestTransport} from '/Users/aryaveer/Projects/companion-computer-use/scripts/lib/host-test-transport.mjs';
import {nativeQuery} from '/Users/aryaveer/Projects/companion-computer-use/dist/native-readiness.js';
const read=async p=>JSON.parse(await readFile(p,'utf8')),save=async(p,v)=>writeFile(p,JSON.stringify(v,null,2)+'\n',{mode:0o600}),wait=ms=>new Promise(r=>setTimeout(r,ms));
const installed=join(homedir(),'Library/Application Support/CompanionComputerUse/installed'),base=await read(join(installed,'connection.json')),run=randomUUID(),root='/tmp/cu-clients-'+run.slice(0,8),runtime=join(root,'runtime');
await mkdir(runtime,{recursive:true,mode:0o700});
for(const name of ['dist','node_modules','vendor','package.json','cua-LICENSE.md']){try{await symlink(join(base.runtime,name),join(runtime,name));}catch(error){if(error.code!=='ENOENT')throw error;}}
await writeFile(join(runtime,'bootstrap.py'),await readFile(join(base.runtime,'bootstrap.py')),{mode:0o700});
const manifest=await read(join(base.runtime,'native-manifest.json'));manifest.idle_timeout='8s';manifest.expires_after='5m';await save(join(runtime,'native-manifest.json'),manifest);
const profile={...base,runtime,home:join(root,'personal'),desktopLease:join(root,'desktop.lock'),files:{...base.files,'native-manifest.json':createHash('sha256').update(await readFile(join(runtime,'native-manifest.json'))).digest('hex')}};
const profilePath=join(root,'connection.json');await save(profilePath,profile);
const report={run,root,installedRelease:base.release,rows:[],limits:['Private helper home and ordinary short test policy; production helper/policy/reservations unchanged.','Real signed helper, Python bootstrap, MCP stdio and host channel; cells only enumerate configured browsers or write sentinel output. No browser connection or target input.']};
const live=[];const socket=join(profile.home,'driver.sock');
const add=row=>{report.rows.push(row);console.log(JSON.stringify(row));};
async function inventory(){return nativeQuery(socket,'sessions_list');}
async function lifetime(){return (await nativeQuery(socket,'authorization_status')).capability_manifest.lifetime_state;}
async function idleExpired(){for(let n=0;n<100;n++){if(await lifetime()!=='valid')return;await wait(150);}throw Error('Isolated helper did not expire');}
async function absent(p){try{await access(p);return false;}catch(error){if(error.code==='ENOENT')return true;throw error;}}
async function connect(name){const transport=new HostTestTransport([join(runtime,'bootstrap.py'),'--profile',profilePath],{executable:'/usr/bin/python3',env:{PATH:process.env.PATH,HOME:homedir(),TMPDIR:process.env.TMPDIR,COMPANION_CUA_HOST_FD:'3'}});const client=new Client({name:'client-lifecycle-lab-'+name,version:'1'});await client.connect(transport);const grant=await transport.control('begin',{turnId:run+'-'+name,ttlMs:120000});const c={transport,client,grant,name};live.push(c);return c;}
async function cell(c,code){return c.client.callTool({name:'js',arguments:{lease:c.grant.lease,code,timeout_ms:10000}});}
async function close(c){if(c.closed||c.crashed)return;const receipt=await c.transport.control('end',{lease:c.grant.lease,reason:'turn_end'});assert.equal(receipt.cleanup,'confirmed');await c.client.close();await c.transport.close();c.closed=true;assert.equal(await absent(join(profile.home,'connections',String(c.transport.child.pid)+'.json')),true);}
let helperPID;
try{
 const a=await connect('idle-A');helperPID=(await nativeQuery(socket,'metadata')).pid;const b=await connect('B');
 assert.notEqual((await cell(a,'nodeRepl.write("A_IDLE")')).isError,true);assert.notEqual((await cell(b,'nodeRepl.write("B_IDLE")')).isError,true);assert.equal(await absent(profile.desktopLease),true);
 add({scenario:'valid_authority_two_open_clients',bothCellsSucceeded:true,lockReleasedBetweenCells:true,reservations:(await readdir(join(profile.home,'connections'))).length});
 const pending=cell(a,'await new Promise(()=>{});nodeRepl.write("FORBIDDEN_LATE")');
 for(let n=0;n<100&&await absent(profile.desktopLease);n++)await wait(10);
 assert.equal(await absent(profile.desktopLease),false);
 const blocked=await cell(b,'nodeRepl.write("MUST_NOT_EXECUTE")');assert.equal(blocked.structuredContent.error.code,'competing_client');assert.equal(await absent(profile.desktopLease),false);
 const stop=await a.transport.control('end',{lease:a.grant.lease,reason:'stop'});assert.equal(stop.cleanup,'confirmed');assert.equal((await pending).isError,true);
 a.grant=await a.transport.control('begin',{turnId:run+'-A-fresh',ttlMs:120000});assert.notEqual((await cell(b,'nodeRepl.write("B_AFTER_STOP")')).isError,true);
 add({scenario:'active_cell_other_client',competitorRefusedBeforeEvaluation:true,ownerLockPreserved:true,hostStopCleanup:stop.cleanup,otherClientSucceededAfterStop:true});
 // Separate regression: a refused request must not release another request's lease.
 let firstSettled=false;const firstOverlap=cell(a,'await new Promise(()=>{});nodeRepl.write("FORBIDDEN_OVERLAP_LATE")').then(v=>{firstSettled=true;return v;});
 for(let n=0;n<100&&await absent(profile.desktopLease);n++)await wait(10);
 assert.equal(await absent(profile.desktopLease),false);await wait(60);
 const refusedSame=await cell(a,'nodeRepl.write("OVERLAP_SECOND_MUST_NOT_RUN")');assert.equal(refusedSame.structuredContent.error.code,'competing_client');
 const lost=await absent(profile.desktopLease);let outsider;
 if(lost)outsider=await cell(b,'nodeRepl.write("B_ENTERED_WHILE_A_EVALUATING")');
 add({scenario:'same_connection_overlap_signed_mcp',secondCallRefused:true,firstCellStillEvaluating:!firstSettled,firstLockWasIncorrectlyReleased:lost,otherClientAdmittedWhileFirstActive:!!outsider&&!outsider.isError,defect:lost});
 const overlapStop=await a.transport.control('end',{lease:a.grant.lease,reason:'stop'});assert.equal(overlapStop.cleanup,'confirmed');await firstOverlap;
 a.grant=await a.transport.control('begin',{turnId:run+'-A-after-overlap',ttlMs:120000});
 await idleExpired();const native=await inventory();assert.equal(native.count,0);assert.equal(native.unresolved_cleanup,0);assert.equal(await absent(profile.desktopLease),true);
 const blockedB=await cell(b,'nodeRepl.write("B_EXPIRED_MUST_NOT_RUN")');assert.equal(blockedB.structuredContent.error.code,'competing_client');assert.equal(blockedB.structuredContent.error.delivery,'not_dispatched');
 const blockedA=await cell(a,'nodeRepl.write("A_EXPIRED_MUST_NOT_RUN")');assert.equal(blockedA.structuredContent.error.code,'competing_client');
 add({scenario:'idle_client_blocks_expired_authority',bothClientsRefused:true,nativeSessions:native.count,unresolvedCleanup:native.unresolved_cleanup,desktopWasFree:true,helperPIDUnchanged:(await nativeQuery(socket,'metadata')).pid===helperPID});
 await close(a);
 const renewed=await cell(b,'nodeRepl.write("NO_AUTO_REPLAY")');assert.equal(renewed.structuredContent.error.code,'native_context_reset');assert.equal(renewed.structuredContent.error.delivery,'not_dispatched');assert.ok(!JSON.stringify(renewed.content).includes('NO_AUTO_REPLAY'));
 helperPID=(await nativeQuery(socket,'metadata')).pid;assert.notEqual((await cell(b,'nodeRepl.write("FRESH_B")')).isError,true);
 add({scenario:'normal_other_client_disconnect',markerRemoved:true,remainingClientRenewal:'native_context_reset',freshCellSucceeded:true,noReplay:true});
 const dead=await connect('crash-A');const deadPID=dead.transport.child.pid;dead.transport.child.kill('SIGKILL');await dead.transport.exited;dead.crashed=true;await dead.client.close().catch(()=>{});
 assert.equal(await absent(join(profile.home,'connections',String(deadPID)+'.json')),false);assert.equal(await absent(profile.desktopLease),true);
 const preExpiry=await cell(b,'nodeRepl.write("LIVE_B_AFTER_IDLE_CLIENT_CRASH")');assert.notEqual(preExpiry.isError,true);
 await idleExpired();const crashed=await cell(b,'nodeRepl.write("CRASH_BLOCKED")');assert.equal(crashed.structuredContent.error.code,'competing_client');const after=await inventory();assert.equal(after.count,0);assert.equal(after.unresolved_cleanup,0);
 add({scenario:'crashed_idle_client_reservation',sameBootMarkerRetained:true,otherClientWorkedBeforeExpiry:true,renewalBlockedAfterExpiry:true,nativeSessions:after.count,unresolvedCleanup:after.unresolved_cleanup});
 await close(b);report.complete=true;
}catch(error){report.complete=false;report.error=error.stack;process.exitCode=1;}
finally{
 for(const c of live)try{await close(c);}catch(error){add({scenario:'lab_client_cleanup',client:c.name,confirmed:false,error:error.message});}
 if(helperPID)try{
  const current=await nativeQuery(socket,'metadata');assert.equal(current.pid,helperPID);const zero=await inventory();assert.equal(zero.count,0);assert.equal(zero.unresolved_cleanup,0);
  const code="import json,socket,sys;s=socket.socket(socket.AF_UNIX);s.settimeout(3);s.connect(sys.argv[1]);s.sendall((json.dumps({'method':'retire_if_quiescent','args':{'expected_pid':int(sys.argv[2])}})+'\\n').encode());print(s.makefile().readline())";
  const retired=JSON.parse(execFileSync('/usr/bin/python3',['-c',code,socket,String(helperPID)],{encoding:'utf8'}));assert.equal(retired.result.cleanup,'confirmed');
  execFileSync(join(profile.helperApp,'Contents/MacOS/opensky-driver'),['stop','--socket',socket,'--expected-pid',String(helperPID)]);
  add({scenario:'isolated_helper_retirement',cleanup:'confirmed',productionHelperNotTouched:true,orphanMarkerRetainedForEvidence:true});
 }catch(error){report.cleanupError=error.message;process.exitCode=1;}
 await save(join(root,'report.json'),report);await save('/tmp/companion-client-lifecycle-lab.json',report);console.log(JSON.stringify({root,complete:report.complete,error:report.error,cleanupError:report.cleanupError}));
}

import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash,randomUUID} from 'node:crypto';
import {assertKillIdentity,parseArguments,gatewayCommandKind} from '../scripts/openclaw-owned-recovery-acceptance.mjs';
const hash=value=>createHash('sha256').update(value).digest('hex');
function observation(){
 const token=randomUUID(),boot=randomUUID(),root='/private/test/private-service',node='/private/test/node',serviceMain='/private/test/dist/openclaw-service-main.js',manifestPath='/private/test/manifest.json',manifestDigest=hash('manifest');
 const record={version:1,starterPID:101,manifestPath,manifestDigest,serviceEpoch:randomUUID(),bootSessionUUID:boot,pid:102,processStart:'Fri Oct 30 14:00:01 2026',gateway:{pid:103,processStart:'Fri Oct 30 14:00:02 2026'},activeSession:{sessionId:randomUUID(),controllerSHA256:hash(token)}};
 const manifest={node:'/private/test/release/node',packageRoot:'/private/test/release/package',gatewayPort:32111};
 return {record,desktop:{version:1,pid:101,token,bootSessionUUID:boot},manifestPath,manifestDigest,boot,mcpPID:101,supervisorCommand:[node,serviceMain,root,manifestPath].join(' '),gatewayCommand:[manifest.node,manifest.packageRoot+'/openclaw.mjs','gateway','run','--port',String(manifest.gatewayPort),'--bind','loopback','--allow-unconfigured'].join(' '),supervisorStart:record.processStart,gatewayStart:record.gateway.processStart,supervisorOpenFiles:[node],gatewayOpenFiles:[manifest.node,root+'/owner/gateway.log'],serviceMain,node,manifest,ownerDirectory:root+'/owner',clientStatus:{serviceEpoch:record.serviceEpoch,clients:1,observedWithObserver:2,observerCloseConfirmed:true,active:true,gatewayStarted:true,cleanup:'confirmed'}};
}
test('recovery acceptance refuses implicit execution and malformed paths',()=>{
 assert.throws(()=>parseArguments([]),e=>e.code==='explicit_run_and_descriptor_required');
 assert.throws(()=>parseArguments(['--run','--descriptor','relative']),e=>e.code==='explicit_run_and_descriptor_required');
 assert.throws(()=>parseArguments(['--run','--descriptor','/private/descriptor','--run']),e=>e.code==='duplicate_run');
 assert.deepEqual(parseArguments(['--run','--descriptor','/private/descriptor','--driver','/Applications/Driver.app/driver']),{descriptor:'/private/descriptor',output:undefined,driver:'/Applications/Driver.app/driver'});
});
test('exact identity guard admits only the verified owned supervisor and session',()=>{
 const value=observation(),result=assertKillIdentity(value);
 assert.equal(result.supervisorPID,102);assert.equal(result.gatewayPID,103);assert.equal(result.serviceEpoch,value.record.serviceEpoch);assert.equal(result.sessionId,value.record.activeSession.sessionId);
 assert.ok(!JSON.stringify(result).includes(value.desktop.token),'No raw desktop token belongs in retained fault evidence');
});
for(const [name,mutate,code]of [
 ['foreign desktop PID',v=>v.desktop.pid=200,'foreign_desktop_owner'],
 ['foreign controller',v=>v.record.activeSession.controllerSHA256=hash('other'),'foreign_active_session'],
 ['unknown additional client',v=>v.clientStatus.clients=2,'foreign_or_uncertain_clients'],
 ['observer not closed',v=>v.clientStatus.observerCloseConfirmed=false,'foreign_or_uncertain_clients'],
 ['stale client observation',v=>v.clientStatus.serviceEpoch=randomUUID(),'foreign_or_uncertain_clients'],
 ['changed supervisor command',v=>v.supervisorCommand+=' --other','supervisor_command_mismatch'],
 ['reused supervisor PID',v=>v.supervisorStart='different start','supervisor_identity_mismatch'],
 ['reused Gateway PID',v=>v.gatewayStart='different start','gateway_identity_mismatch'],
 ['different release',v=>v.record.manifestDigest=hash('other release'),'owner_release_mismatch'],
 ['missing owned Gateway log',v=>v.gatewayOpenFiles=[v.manifest.node],'gateway_open_files_mismatch'],
 ['wrong Gateway executable',v=>v.gatewayCommand=v.gatewayCommand.replace(v.manifest.node,'/usr/bin/node'),'gateway_command_mismatch'],
 ['uncertain cleanup',v=>v.clientStatus.cleanup='unconfirmed','foreign_or_uncertain_clients'],
])test('fault guard refuses '+name,()=>{const value=observation();mutate(value);assert.throws(()=>assertKillIdentity(value),e=>e.code===code);});

test('documented Gateway process title remains insufficient without exact ownership and executable/log proof',()=>{
 const value=observation();value.gatewayCommand='openclaw-gateway';assert.equal(gatewayCommandKind(value.gatewayCommand,value.manifest),'upstream-process-title');assert.equal(assertKillIdentity(value).gatewayPID,103);
 value.gatewayOpenFiles=[];assert.throws(()=>assertKillIdentity(value),e=>e.code==='gateway_open_files_mismatch');
 const foreign=observation();foreign.gatewayCommand='openclaw-gateway';foreign.record.activeSession.controllerSHA256=hash('other');assert.throws(()=>assertKillIdentity(foreign),e=>e.code==='foreign_active_session');
 assert.equal(gatewayCommandKind('openclaw-gateway --untrusted',value.manifest),'unrecognized');
});

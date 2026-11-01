#!/usr/bin/env node
/** Acceptance-only destructive fault: exact owned supervisor, never the browser or an arbitrary PID. */
import assert from 'node:assert/strict';
import {spawn,execFileSync} from 'node:child_process';
import {createHash,randomUUID} from 'node:crypto';
import {connect} from 'node:net';
import {createInterface} from 'node:readline';
import {readFile,writeFile,readdir,lstat,mkdir,mkdtemp,realpath} from 'node:fs/promises';
import {isAbsolute,join,resolve} from 'node:path';
import {fileURLToPath} from 'node:url';
import {Client} from '@modelcontextprotocol/sdk/client/index.js';
import {HostTestTransport} from './lib/host-test-transport.mjs';
import {privateBytes,readServiceManifest} from '../dist/openclaw-service-owner.js';

const SHA=/^[a-f\d]{64}$/;
const UUID=/^[a-f\d]{8}(?:-[a-f\d]{4}){3}-[a-f\d]{12}$/i;
const hash=bytes=>createHash('sha256').update(bytes).digest('hex');
const fail=code=>Object.assign(Error(code),{code});
const check=(condition,code)=>{if(!condition)throw fail(code);};
const delay=ms=>new Promise(resolve=>setTimeout(resolve,ms));
export function parseArguments(args){
 const values={};let run=false;
 for(let i=0;i<args.length;i++){
  if(args[i]==='--run'){check(!run,'duplicate_run');run=true;continue;}
  check(['--descriptor','--output','--driver'].includes(args[i])&&args[i+1]&&!args[i+1].startsWith('--'),'invalid_argument');
  check(!values[args[i]],'duplicate_argument');values[args[i]]=args[++i];
 }
 check(run&&isAbsolute(values['--descriptor']??''),'explicit_run_and_descriptor_required');
 for(const value of Object.values(values))check(isAbsolute(value)&&!value.includes('\0'),'absolute_path_required');
 return {descriptor:values['--descriptor'],output:values['--output'],driver:values['--driver']??'/Applications/CuaDriverLocal.app/Contents/MacOS/cua-driver-local'};
}
export function gatewayCommandKind(command,manifest){
 const argv=[manifest.node,join(manifest.packageRoot,'openclaw.mjs'),'gateway','run','--port',String(manifest.gatewayPort),'--bind','loopback','--allow-unconfigured'].join(' ');
 // Upstream run-loop.ts deliberately assigns this title on macOS/BSD.
 // It is only one observation: PID start, private owner and exact open files remain mandatory.
 return command===argv?'launch-argv':command==='openclaw-gateway'?'upstream-process-title':'unrecognized';
}
/** Pure pre-signal guard. All identity observations are re-read immediately before signalling. */
export function assertKillIdentity(value){
 const {record,desktop,manifestPath,manifestDigest,boot,mcpPID,supervisorCommand,gatewayCommand,supervisorStart,gatewayStart,supervisorOpenFiles,gatewayOpenFiles,serviceMain,node,manifest,ownerDirectory,clientStatus}=value;
 check(Number.isSafeInteger(mcpPID)&&mcpPID>1,'invalid_mcp_pid');
 check(record?.version===1&&record.starterPID===mcpPID&&record.manifestPath===manifestPath&&record.manifestDigest===manifestDigest&&SHA.test(manifestDigest),'owner_release_mismatch');
 check(UUID.test(record.serviceEpoch??'')&&record.bootSessionUUID===boot&&UUID.test(boot??''),'owner_epoch_mismatch');
 check(desktop?.version===1&&desktop.pid===mcpPID&&UUID.test(desktop.token??'')&&desktop.bootSessionUUID===boot,'foreign_desktop_owner');
 check(UUID.test(record.activeSession?.sessionId??'')&&record.activeSession.controllerSHA256===hash(desktop.token),'foreign_active_session');
 check(Number.isSafeInteger(record.pid)&&record.pid>1&&record.pid!==mcpPID&&record.processStart===supervisorStart&&supervisorStart,'supervisor_identity_mismatch');
 check(Number.isSafeInteger(record.gateway?.pid)&&record.gateway.pid>1&&![mcpPID,record.pid].includes(record.gateway.pid)&&record.gateway.processStart===gatewayStart&&gatewayStart,'gateway_identity_mismatch');
 check(supervisorCommand===[node,serviceMain,ownerDirectory.slice(0,-'/owner'.length),manifestPath].join(' '),'supervisor_command_mismatch');
 check(gatewayCommandKind(gatewayCommand,manifest)!=='unrecognized','gateway_command_mismatch');
 check(supervisorOpenFiles.includes(node),'supervisor_open_files_mismatch');
 check(gatewayOpenFiles.includes(manifest.node)&&gatewayOpenFiles.includes(join(ownerDirectory,'gateway.log')),'gateway_open_files_mismatch');
 check(clientStatus?.serviceEpoch===record.serviceEpoch&&clientStatus.clients===1&&clientStatus.observedWithObserver===2&&clientStatus.observerCloseConfirmed===true&&clientStatus.active===true&&clientStatus.gatewayStarted===true&&clientStatus.cleanup==='confirmed','foreign_or_uncertain_clients');
 return {supervisorPID:record.pid,gatewayPID:record.gateway.pid,serviceEpoch:record.serviceEpoch,sessionId:record.activeSession.sessionId,controllerSHA256:record.activeSession.controllerSHA256};
}
function processValue(pid,column){try{return execFileSync('/bin/ps',['-p',String(pid),'-o',column+'='],{encoding:'utf8',stdio:['ignore','pipe','ignore']}).trim();}catch{return undefined;}}
function openedFiles(pid){try{return execFileSync('/usr/sbin/lsof',['-p',String(pid),'-Fn'],{encoding:'utf8',stdio:['ignore','pipe','ignore']}).split('\n').filter(s=>s.startsWith('n')).map(s=>s.slice(1));}catch{throw fail('process_open_files_unavailable');}}
async function absent(path){try{await lstat(path);return false;}catch(error){if(error.code==='ENOENT')return true;throw error;}}
async function portClosed(port){return new Promise(resolve=>{const socket=connect(port,'127.0.0.1');const finish=closed=>{socket.destroy();resolve(closed);};socket.once('connect',()=>finish(false));socket.once('error',()=>finish(true));socket.setTimeout(500,()=>finish(false));});}
async function waitFor(predicate,code,timeout=10000){const until=performance.now()+timeout;while(performance.now()<until){if(await predicate())return;await delay(30);}throw fail(code);}
async function executionIdentity(root){const paths=['scripts/openclaw-owned-recovery-acceptance.mjs','scripts/lib/host-test-transport.mjs','tests/fixtures/openclaw-parity.py',...(await readdir(join(root,'dist'),{recursive:true})).filter(p=>p.endsWith('.js')).map(p=>'dist/'+p)].sort(),files={};for(const path of paths)files[path]=hash(await readFile(join(root,path)));return {files,sha256:hash(JSON.stringify(files)),nodeSHA256:hash(await readFile(process.execPath))};}

/** A bounded idle observer verifies client count and closes only its own registration. */
async function inspectExclusiveClient(socketPath,manifestDigest,epoch){
 const socket=connect(socketPath);let sequence=0,buffer='',closed=false;const pending=new Map();
 socket.on('error',()=>{});socket.on('data',bytes=>{buffer+=bytes.toString();if(buffer.length>65536){socket.destroy();return;}for(;;){const end=buffer.indexOf('\n');if(end<0)break;const line=buffer.slice(0,end);buffer=buffer.slice(end+1);let value;try{value=JSON.parse(line);}catch{socket.destroy();return;}const p=pending.get(value.id);if(!p)continue;pending.delete(value.id);clearTimeout(p.timer);value.error?p.reject(fail('observer_request_refused')):p.resolve(value.result);}});
 socket.once('close',()=>{closed=true;for(const p of pending.values()){clearTimeout(p.timer);p.reject(fail('observer_disconnected'));}pending.clear();});
 const call=(method,args={})=>new Promise((resolve,reject)=>{const id=++sequence,timer=setTimeout(()=>{pending.delete(id);reject(fail('observer_timeout'));},3000);pending.set(id,{resolve,reject,timer});socket.write(JSON.stringify({id,method,...args})+'\n');});
 try{
  await new Promise((resolve,reject)=>{const timer=setTimeout(()=>reject(fail('observer_connect_timeout')),3000);socket.once('connect',()=>{clearTimeout(timer);resolve();});socket.once('error',()=>{clearTimeout(timer);reject(fail('observer_connect_failed'));});});
  const hello=await call('hello',{manifestDigest});check(hello.serviceEpoch===epoch&&hello.clients===2&&hello.active===true,'foreign_browser_client');
  const status=await call('status');check(status.serviceEpoch===epoch&&status.clients===2&&status.active===true&&status.cleanup==='confirmed','foreign_browser_client');
  const close=await call('close');check(close.closed===true&&close.last===false&&close.serviceEpoch===epoch,'observer_close_mismatch');
  await waitFor(()=>closed,'observer_close_unconfirmed',3000);
  return {...status,clients:1,observedWithObserver:2,observerCloseConfirmed:true};
 }finally{socket.destroy();}
}

export async function runAcceptance(config){
 const checkout=resolve(fileURLToPath(new URL('..',import.meta.url))),ownerRoot=await realpath(checkout),run=randomUUID();
 const root=config.output?(await mkdir(config.output,{mode:0o700}),config.output):await mkdtemp('/private/tmp/openclaw-owned-recovery-');
 const persist=(name,value)=>writeFile(join(root,name),JSON.stringify(value,null,2)+'\n',{mode:0o600,flag:'wx'});
 const trace=[],checks=[],gaps=['The disabled-click request is observed as pending locally; no test barrier proves upstream actionability admission. This does not qualify held-key or held-mouse release.','Client exclusivity is observed immediately before the fault; this cooperating-client test does not make OS process signals atomic with future idle-client registration.'];
 const identity=await executionIdentity(ownerRoot);await persist('frozen-inputs.json',identity);
 const descriptor=JSON.parse((await privateBytes(config.descriptor,16384)).toString()),loaded=await readServiceManifest(descriptor.manifestPath),manifest=loaded.manifest;
 const serviceRoot=descriptor.serviceRoot,ownerDirectory=join(serviceRoot,'owner'),desktopPath=manifest.desktopLeasePath,serviceMain=join(ownerRoot,'dist/openclaw-service-main.js');
 check(isAbsolute(serviceRoot)&&isAbsolute(desktopPath)&&await absent(desktopPath)&&await absent(ownerDirectory),'existing_control_or_service_owner');
 check((await lstat(config.driver)).isFile(),'driver_unavailable');
 const boot=execFileSync('/usr/sbin/sysctl',['-n','kern.bootsessionuuid'],{encoding:'utf8'}).trim();
 const fixture=spawn('/usr/bin/python3',[join(ownerRoot,'tests/fixtures/openclaw-parity.py')],{stdio:['ignore','pipe','pipe']});let fixtureStderrBytes=0;fixture.stderr.on('data',v=>fixtureStderrBytes+=v.length);
 let fixtureBase,transport,client,lease,hostCleanup,failure,currentStep='fixture-start',faultIdentity,signalSent=false,pending,fixtureCleanupConfirmed=false;
 let interrupted=false,signalRetirement;
 const stop=()=>{interrupted=true;if(lease&&transport)signalRetirement=transport.control('end',{lease,reason:'stop'}).then(v=>{hostCleanup=v;return v;});signalRetirement?.catch(()=>{});};
 process.once('SIGINT',stop);process.once('SIGTERM',stop);
 const events=async()=>{const r=await fetch(fixtureBase+'/state?run='+run,{signal:AbortSignal.timeout(3000)});check(r.ok,'fixture_oracle_unavailable');return r.json();};
 const cell=async(code,label,expectError=false)=>{
  check(!interrupted,'trial_interrupted');currentStep=label;const started=performance.now();const result=await client.callTool({name:'js',arguments:{lease,code,timeout_ms:90000}},undefined,{timeout:110000});
  trace.push({label,elapsedMs:performance.now()-started,isError:result.isError===true,structured:result.structuredContent});await persist(String(trace.length).padStart(2,'0')+'-'+label+'.json',{isError:result.isError===true,structured:result.structuredContent});check((result.isError===true)===expectError,'unexpected_cell_outcome');return result;
 };
 try{
  fixtureBase=await new Promise((resolve,reject)=>{const timer=setTimeout(()=>reject(fail('fixture_start_timeout')),5000);const lines=createInterface({input:fixture.stdout});lines.once('line',line=>{clearTimeout(timer);if(!line.startsWith('PARITY_FIXTURE_READY ')){reject(fail('fixture_start_invalid'));return;}resolve(line.slice('PARITY_FIXTURE_READY '.length));});fixture.once('exit',()=>{clearTimeout(timer);reject(fail('fixture_start_failed'));});});
  const url=fixtureBase+'/?run='+run;
  transport=new HostTestTransport([join(ownerRoot,'dist/server.js')],{cwd:ownerRoot,env:{HOME:process.env.HOME,PATH:process.env.PATH,TMPDIR:process.env.TMPDIR,COMPANION_CUA_HOME:root+'/runtime',COMPANION_CUA_NATIVE_PROVIDER:'upstream',COMPANION_CUA_UPSTREAM_EXECUTABLE:config.driver,COMPANION_CUA_COORDINATES:'deny',COMPANION_CUA_HOST_FD:'3',COMPANION_CUA_DESKTOP_LEASE:desktopPath,COMPANION_CUA_BOOT_SESSION_UUID:boot,COMPANION_CUA_BROWSER_MODE:'openclaw-api',COMPANION_CUA_OPENCLAW_URL:'http://127.0.0.1:'+manifest.apiPort,COMPANION_CUA_OPENCLAW_TOKEN_FILE:join(ownerDirectory,'gateway.json'),COMPANION_CUA_OPENCLAW_PROFILE:manifest.profile,COMPANION_CUA_OPENCLAW_VERSION:manifest.upstreamVersion,COMPANION_CUA_OPENCLAW_MANIFEST:descriptor.manifestPath,COMPANION_CUA_OPENCLAW_SERVICE_ROOT:serviceRoot}});
  client=new Client({name:'openclaw-owned-recovery-acceptance',version:'1'});await client.connect(transport);lease=(await transport.control('begin',{turnId:'recovery-fault-'+run,ttlMs:600000})).lease;
  const fixtureGuard='function fixtureState(s){if(s.url!=='+JSON.stringify(url)+')throw Error("Foreign fixture target refused");return s;}function ref(s,role,name){fixtureState(s);const rows=Object.entries(s.refs||{}).filter(([id,r])=>r.role===role&&r.name===name);if(rows.length!==1)throw Error("Fixture reference unavailable");return rows[0][0];}';
  await cell('var browser=await cua.getBrowser({id:"chrome"});var a=await cua.createBrowserTab("chrome",'+JSON.stringify(url)+');var state=await a.getState({emit:false});'+fixtureGuard+'fixtureState(state);var rememberedRecovery=42;','create-exact-fixture');
  currentStep='capture-exclusive-ownership';
  const initialRecord=JSON.parse((await privateBytes(join(ownerDirectory,'owner.json'),8192)).toString());
  const clientStatus=await inspectExclusiveClient(join(serviceRoot,'control.sock'),loaded.digest,initialRecord.serviceEpoch);
  const beforeOwner=await privateBytes(join(ownerDirectory,'owner.json'),8192),beforeDesktop=await privateBytes(join(desktopPath,'owner.json'),2048),record=JSON.parse(beforeOwner),desktop=JSON.parse(beforeDesktop);
  const observed={record,desktop,manifestPath:descriptor.manifestPath,manifestDigest:loaded.digest,boot,mcpPID:transport.child.pid,supervisorCommand:processValue(record.pid,'command'),gatewayCommand:processValue(record.gateway?.pid,'command'),supervisorStart:processValue(record.pid,'lstart'),gatewayStart:processValue(record.gateway?.pid,'lstart'),supervisorOpenFiles:openedFiles(record.pid),gatewayOpenFiles:openedFiles(record.gateway?.pid),serviceMain,node:await realpath(process.execPath),manifest,ownerDirectory,clientStatus};
  await persist('process-identity-categories.json',{supervisorCommandKind:observed.supervisorCommand===[observed.node,serviceMain,serviceRoot,descriptor.manifestPath].join(' ')?'exact-launch-argv':'unrecognized',gatewayCommandKind:gatewayCommandKind(observed.gatewayCommand,manifest),supervisorStartMatches:observed.supervisorStart===record.processStart,gatewayStartMatches:observed.gatewayStart===record.gateway?.processStart,supervisorHasExactNode:observed.supervisorOpenFiles.includes(observed.node),gatewayHasExactNode:observed.gatewayOpenFiles.includes(manifest.node),gatewayHasOwnedLog:observed.gatewayOpenFiles.includes(join(ownerDirectory,'gateway.log')),observedClientCountWithObserver:clientStatus.observedWithObserver});
  faultIdentity=assertKillIdentity(observed);await persist('fault-identity.json',{...faultIdentity,manifestSHA256:loaded.digest,release:manifest.release,supervisorStart:record.processStart,gatewayStart:record.gateway.processStart,ownerRecordSHA256:hash(beforeOwner),desktopRecordSHA256:hash(beforeDesktop),clientExclusivity:clientStatus});
  pending=cell('await a.click(ref(state,"button","Stop checkpoint"));','pending-disabled-click',true);pending.catch(()=>{});await delay(600);
  check(!interrupted,'trial_interrupted');check(hash(await privateBytes(join(ownerDirectory,'owner.json'),8192))===hash(beforeOwner)&&hash(await privateBytes(join(desktopPath,'owner.json'),2048))===hash(beforeDesktop),'ownership_changed_before_fault');
  check(processValue(record.pid,'lstart')===record.processStart&&processValue(record.pid,'command')===observed.supervisorCommand&&processValue(record.gateway.pid,'lstart')===record.gateway.processStart,'process_changed_before_fault');
  currentStep='kill-exact-supervisor';process.kill(record.pid,'SIGKILL');signalSent=true;trace.push({label:'exact-supervisor-sigkill',at:new Date().toISOString(),pid:record.pid});
  await waitFor(()=>!processValue(record.pid,'lstart'),'supervisor_exit_unconfirmed');await pending;
  currentStep='host-retirement';const retirementStarted=performance.now();hostCleanup=await transport.control('end',{lease,reason:'stop'});trace.push({label:'host-retirement',elapsedMs:performance.now()-retirementStarted,receipt:hostCleanup});check(hostCleanup.cleanup==='confirmed','host_retirement_unconfirmed');lease=undefined;
  const receiptPath=join(serviceRoot,'receipts',record.serviceEpoch+'-'+record.activeSession.sessionId+'.json'),journalPath=receiptPath.replace(/\.json$/,'.recovery.json');
  const receipt=JSON.parse((await privateBytes(receiptPath,4096)).toString()),journal=JSON.parse((await privateBytes(journalPath,16384)).toString());
  check(receipt.cleanup==='confirmed'&&receipt.recovery==='exact_surviving_gateway'&&receipt.serviceEpoch===faultIdentity.serviceEpoch&&receipt.sessionId===faultIdentity.sessionId&&receipt.manifestDigest===loaded.digest,'recovery_receipt_mismatch');
  check(journal.phase==='stop_acknowledged'&&journal.serviceEpoch===faultIdentity.serviceEpoch&&journal.sessionId===faultIdentity.sessionId&&journal.manifestDigest===loaded.digest&&journal.controllerSHA256===faultIdentity.controllerSHA256&&journal.gatewayPID===record.gateway.pid&&journal.gatewayStart===record.gateway.processStart&&journal.profile===manifest.profile&&typeof journal.stopped==='boolean','stop_journal_mismatch');
  await persist('recovery-proof.json',{receipt,journal:{phase:journal.phase,serviceEpoch:journal.serviceEpoch,sessionId:journal.sessionId,manifestDigest:journal.manifestDigest,controllerSHA256:journal.controllerSHA256,gatewayPID:journal.gatewayPID,gatewayStart:journal.gatewayStart,profile:journal.profile,stopped:journal.stopped}});
  check(await absent(desktopPath)&&!processValue(record.gateway.pid,'lstart'),'owned_cleanup_incomplete');for(const port of [manifest.gatewayPort,manifest.apiPort,manifest.relayPort])check(await portClosed(port),'owned_listener_survived');
  // Exact recovery reconnects an idle supervisor to verify the old receipt.
  // That new generation may stay warm; it must not inherit old work or a Gateway.
  if(!await absent(ownerDirectory)){
   const replacement=JSON.parse((await privateBytes(join(ownerDirectory,'owner.json'),8192)).toString());
   check(replacement.serviceEpoch!==record.serviceEpoch&&UUID.test(replacement.serviceEpoch??'')&&replacement.starterPID===transport.child.pid&&replacement.manifestDigest===loaded.digest&&!replacement.activeSession&&!replacement.gateway,'replacement_owner_not_idle');
   await persist('idle-replacement-owner.json',{serviceEpoch:replacement.serviceEpoch,pid:replacement.pid,manifestDigest:replacement.manifestDigest,active:false,gatewayStarted:false});
  }
  checks.push('Exact supervisor crash recovered through production host retirement with durable public Stop proof before old Gateway termination; old process and three listeners are absent, and any replacement supervisor is a fresh idle generation.');
  await fetch(fixtureBase+'/release?run='+run+'&allow=1',{signal:AbortSignal.timeout(3000)});await delay(1000);check((await events()).filter(e=>e.event==='stop-late').length===0,'late_old_input_effect');
  checks.push('Released disabled fixture receives zero old click effects in the one-second observation window.');
  lease=(await transport.control('begin',{turnId:'fresh-recovery-'+run,ttlMs:600000})).lease;
  await cell('if(typeof a!=="undefined"||typeof rememberedRecovery!=="undefined")throw Error("Old bindings survived");var browser=await cua.getBrowser({id:"chrome"});var exact=(await browser.tabs.list()).filter(t=>t.url==='+JSON.stringify(url)+');if(exact.length!==1)throw Error("Exact fixture absent");var a=await browser.tabs.get(exact[0].id);var state=await a.getState({emit:false});'+fixtureGuard+'await a.click(ref(state,"button","Stop checkpoint"));','fresh-turn-positive-control');
  await waitFor(async()=>(await events()).filter(e=>e.event==='stop-late').length===1,'fresh_effect_missing');checks.push('Fresh host turn clears old bindings, reacquires the existing exact fixture and delivers one intentional click.');
  await cell('state=await a.getState({emit:false});fixtureState(state);await a.close();','explicit-exact-fixture-close');
  hostCleanup=await transport.control('end',{lease,reason:'turn_end'});check(hostCleanup.cleanup==='confirmed','final_host_retirement_unconfirmed');lease=undefined;fixtureCleanupConfirmed=true;
 }catch(error){failure={code:typeof error.code==='string'?error.code:'acceptance_failure',step:currentStep};}
 finally{
  if(signalRetirement)try{await signalRetirement;}catch{gaps.push('Signal-triggered exact retirement unconfirmed.');}
  if(lease&&transport)try{hostCleanup=await transport.control('end',{lease,reason:'stop'});if(hostCleanup.cleanup!=='confirmed')gaps.push('Exact host cleanup remains fenced; no ownership files were removed.');}catch{gaps.push('Exact host cleanup unavailable; no ownership files were removed.');}
  try{await client?.close();await transport?.close();}catch{gaps.push('MCP transport closure unconfirmed.');}
  if(hostCleanup?.cleanup==='confirmed'&&transport)try{
   check(await absent(ownerDirectory)&&await absent(desktopPath),'last_client_owner_survived');
   for(const port of [manifest.gatewayPort,manifest.apiPort,manifest.relayPort])check(await portClosed(port),'last_client_listener_survived');
   checks.push('Last MCP client closure removes the idle replacement owner and closes all owned listeners.');
  }catch(error){failure??={code:typeof error.code==='string'?error.code:'final_cleanup_unconfirmed',step:'last-client-close'};}
  if(fixtureBase){try{await persist('fixture-events.json',await events());}catch{gaps.push('Independent final fixture evidence unavailable.');}}
  // Only a confirmed retired controller permits independent fixture cleanup.
  if(!fixtureCleanupConfirmed&&hostCleanup?.cleanup==='confirmed'&&fixtureBase)try{
   const code='const app=Application("Google Chrome");const exact='+JSON.stringify(fixtureBase+'/?run='+run)+';for(const w of app.windows())for(const t of w.tabs())if(t.url()===exact)t.close();JSON.stringify(app.windows().flatMap(w=>w.tabs().map(t=>t.url())).filter(url=>url===exact).length);';
   fixtureCleanupConfirmed=JSON.parse(execFileSync('/usr/bin/osascript',['-l','JavaScript','-e',code],{encoding:'utf8'}))===0;gaps.push('Independent native cleanup was used for this failed trial; it is not public API close evidence.');
  }catch{gaps.push('Disposable fixture closure unconfirmed.');}
  process.removeListener('SIGINT',stop);process.removeListener('SIGTERM',stop);
  if(hostCleanup?.cleanup==='confirmed'||!transport){fixture.kill('SIGTERM');await new Promise(resolve=>{if(fixture.exitCode!==null||fixture.signalCode!==null)resolve();else fixture.once('exit',resolve);});}else{fixture.stdout.destroy();fixture.stderr.destroy();fixture.unref();gaps.push('Fixture server retained for uncertain-effect inspection.');}
  const after=await executionIdentity(ownerRoot),executionBuildUnchanged=after.sha256===identity.sha256&&after.nodeSHA256===identity.nodeSHA256;
  if(!executionBuildUnchanged)failure??={code:'execution_identity_changed',step:'final-freeze'};
  const report={version:1,name:'supervisor-crash',root,run,release:manifest.release,manifestSHA256:loaded.digest,executionBuildUnchanged,checks,gaps,trace,hostCleanup,signalSent,faultIdentity,failure,fixtureCleanupConfirmed,fixturePID:fixture.pid,fixtureStderrBytes,scope:'Real MCP/host control, private owned Gateway/relay, disposable existing-profile fixture; no Chrome restart or app installation.'};
  await persist('report.json',report);return report;
 }
}
if(process.argv[1]&&resolve(process.argv[1])===fileURLToPath(import.meta.url)){
 try{const report=await runAcceptance(parseArguments(process.argv.slice(2)));console.log(JSON.stringify({report:join(report.root,'report.json'),checks:report.checks.length,failure:report.failure??null,cleanup:report.hostCleanup?.cleanup??'unconfirmed',fixtureCleanupConfirmed:report.fixtureCleanupConfirmed}));if(report.failure||report.hostCleanup?.cleanup!=='confirmed'||!report.fixtureCleanupConfirmed)process.exitCode=1;}catch(error){console.error(JSON.stringify({code:typeof error.code==='string'?error.code:'acceptance_setup_failure'}));process.exitCode=1;}
}

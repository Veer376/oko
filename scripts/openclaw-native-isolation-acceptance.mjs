#!/usr/bin/env node
/** Read-only native inventory survives a browser configuration failure in the same host turn. */
import {createHash,randomUUID} from 'node:crypto';
import {execFileSync} from 'node:child_process';
import {readFile,writeFile,readdir,lstat,mkdir,mkdtemp,realpath} from 'node:fs/promises';
import {isAbsolute,join,resolve} from 'node:path';
import {fileURLToPath} from 'node:url';
import {Client} from '@modelcontextprotocol/sdk/client/index.js';
import {HostTestTransport} from './lib/host-test-transport.mjs';

const fail=code=>Object.assign(Error(code),{code});
const check=(condition,code)=>{if(!condition)throw fail(code);};
const hash=bytes=>createHash('sha256').update(bytes).digest('hex');
export function parseArguments(args){
 const values={};let run=false;
 for(let i=0;i<args.length;i++){
  if(args[i]==='--run'){check(!run,'duplicate_run');run=true;continue;}
  check(['--output','--driver','--desktop-lease'].includes(args[i])&&args[i+1]&&!args[i+1].startsWith('--'),'invalid_argument');check(!values[args[i]],'duplicate_argument');values[args[i]]=args[++i];
 }
 check(run,'explicit_run_required');for(const value of Object.values(values))check(isAbsolute(value)&&!value.includes('\0'),'absolute_path_required');
 return {output:values['--output'],driver:values['--driver']??'/Applications/CuaDriverLocal.app/Contents/MacOS/cua-driver-local',desktopLease:values['--desktop-lease']??join(process.env.HOME,'Library/Application Support/CompanionComputerUse/desktop-control.lock')};
}
export function nativeCount(result,marker){
 check(result?.isError!==true,'native_inventory_failed');
 const values=(result.content??[]).flatMap(part=>{if(part.type!=='text')return [];try{return [JSON.parse(part.text)];}catch{return [];}}).filter(value=>value?.isolationProbe===marker);
 check(values.length===1&&Number.isSafeInteger(values[0].appCount)&&values[0].appCount>0,'native_inventory_empty_or_unobserved');
 return values[0].appCount;
}
export function assertNativeDispatchRecords(records){
 const starts=records.filter(e=>e.event==='native_start'&&e.method==='list_apps');
 const ends=records.filter(e=>e.event==='native_end'&&e.method==='list_apps'&&e.outcome==='completed');
 check(starts.length===2&&ends.length===2&&new Set(starts.map(e=>e.execution)).size===2,'native_inventory_dispatch_unproven');
 for(const start of starts)check(typeof start.operationId==='string'&&ends.some(end=>end.operationId===start.operationId&&end.execution===start.execution),'native_inventory_dispatch_unproven');
 return {observedStarts:starts.length,observedCompletedEnds:ends.length,distinctExecutions:2};
}
async function diagnosticRecords(home){
 const records=[];
 for(const entry of await readdir(join(home,'diagnostics'),{withFileTypes:true}))if(entry.isDirectory())for(const line of (await readFile(join(home,'diagnostics',entry.name,'events.jsonl'),'utf8')).trim().split('\n'))if(line){const e=JSON.parse(line);if(e.method==='list_apps'&&['native_start','native_end'].includes(e.event))records.push({event:e.event,method:e.method,outcome:e.outcome,execution:e.execution,operationId:e.operationId});}
 return records;
}
export function assertBrowserRefusal(result){
 check(result?.isError===true&&result.structuredContent?.error?.delivery==='not_dispatched','browser_failure_not_no_dispatch');
 check((result.structuredContent?.browserCalls??[]).some(call=>call.operation==='tabs'),'browser_operation_unobserved');
 return {code:result.structuredContent.error.code,phase:result.structuredContent.error.phase,delivery:result.structuredContent.error.delivery};
}
async function absent(path){try{await lstat(path);return false;}catch(error){if(error.code==='ENOENT')return true;throw error;}}
async function identity(checkout,driver){const files={};for(const path of ['scripts/openclaw-native-isolation-acceptance.mjs','scripts/lib/host-test-transport.mjs',...(await readdir(join(checkout,'dist'),{recursive:true})).filter(p=>p.endsWith('.js')).map(p=>'dist/'+p)].sort())files[path]=hash(await readFile(join(checkout,path)));return {files,sha256:hash(JSON.stringify(files)),nodeSHA256:hash(await readFile(process.execPath)),driverSHA256:hash(await readFile(driver))};}
export async function runAcceptance(config){
 const checkout=await realpath(fileURLToPath(new URL('..',import.meta.url))),root=config.output?(await mkdir(config.output,{mode:0o700}),config.output):await mkdtemp('/private/tmp/openclaw-native-isolation-');
 const info=await lstat(root);check(info.isDirectory()&&!info.isSymbolicLink()&&info.uid===process.getuid?.()&&!(info.mode&0o077),'private_output_required');
 const persist=(name,value)=>writeFile(join(root,name),JSON.stringify(value,null,2)+'\n',{mode:0o600,flag:'wx'});
 check(await absent(config.desktopLease),'desktop_already_owned');check((await lstat(config.driver)).isFile(),'driver_unavailable');
 const before=await identity(checkout,config.driver);await persist('frozen-inputs.json',before);
 const serviceRoot=join(root,'unavailable-browser'),manifestPath=join(root,'intentionally-missing-release','manifest.json');check(await absent(serviceRoot)&&await absent(manifestPath),'browser_configuration_must_start_missing');
 const boot=execFileSync('/usr/sbin/sysctl',['-n','kern.bootsessionuuid'],{encoding:'utf8'}).trim();
 const transport=new HostTestTransport([join(checkout,'dist/server.js')],{cwd:checkout,env:{HOME:process.env.HOME,PATH:process.env.PATH,TMPDIR:process.env.TMPDIR,COMPANION_CUA_HOME:join(root,'native-runtime'),COMPANION_CUA_NATIVE_PROVIDER:'upstream',COMPANION_CUA_UPSTREAM_EXECUTABLE:config.driver,COMPANION_CUA_COORDINATES:'deny',COMPANION_CUA_HOST_FD:'3',COMPANION_CUA_DESKTOP_LEASE:config.desktopLease,COMPANION_CUA_BOOT_SESSION_UUID:boot,COMPANION_CUA_BROWSER_MODE:'openclaw-api',COMPANION_CUA_OPENCLAW_URL:'http://127.0.0.1:1',COMPANION_CUA_OPENCLAW_TOKEN_FILE:join(serviceRoot,'owner/gateway.json'),COMPANION_CUA_OPENCLAW_PROFILE:'chrome',COMPANION_CUA_OPENCLAW_VERSION:'2026.10.8',COMPANION_CUA_OPENCLAW_MANIFEST:manifestPath,COMPANION_CUA_OPENCLAW_SERVICE_ROOT:serviceRoot}});
 const client=new Client({name:'openclaw-native-isolation-acceptance',version:'1'}),run=randomUUID(),trace=[],checks=[];let lease,hostCleanup,failure,currentStep='connect',nativeBeforeCount,nativeAfterCount,browserRefusal,nativeDispatchProof,interrupted=false,signalRetirement;
 const stop=()=>{interrupted=true;if(lease)signalRetirement=transport.control('end',{lease,reason:'stop'}).then(value=>{hostCleanup=value;return value;});signalRetirement?.catch(()=>{});};process.once('SIGINT',stop);process.once('SIGTERM',stop);
 const cell=async(code,label,expectError=false)=>{
  check(!interrupted,'trial_interrupted');currentStep=label;const start=performance.now(),result=await client.callTool({name:'js',arguments:{lease,code,timeout_ms:30000}},undefined,{timeout:45000});
  const summary={label,elapsedMs:performance.now()-start,isError:result.isError===true,structured:result.structuredContent};trace.push(summary);await persist(String(trace.length).padStart(2,'0')+'-'+label+'.json',summary);check((result.isError===true)===expectError,'unexpected_cell_outcome');return result;
 };
 try{
  await client.connect(transport);lease=(await transport.control('begin',{turnId:'native-isolation-'+run,ttlMs:120000})).lease;
  nativeBeforeCount=nativeCount(await cell('var isolationSentinel='+JSON.stringify(run)+';var nativeBefore=await cua.listApps({emit:false});nodeRepl.write({isolationProbe:"native-before",appCount:nativeBefore.length});','native-before'),'native-before');checks.push('Actual CuaDriver native inventory returns nonempty before browser setup.');
  browserRefusal=assertBrowserRefusal(await cell('var browser=await cua.getBrowser({id:"chrome"});await browser.tabs.list();','missing-browser-configuration',true));
  check(await absent(join(serviceRoot,'owner'))&&await absent(manifestPath),'browser_owner_started_from_missing_release');checks.push('Missing private browser manifest refuses before dispatch; no browser service owner is created.');
  nativeAfterCount=nativeCount(await cell('if(isolationSentinel!=='+JSON.stringify(run)+')throw Error("Same-turn binding lost");var nativeAfter=await cua.listApps({emit:false});nodeRepl.write({isolationProbe:"native-after",appCount:nativeAfter.length});','native-after-same-turn'),'native-after');checks.push('Same host lease and persistent binding remain usable; actual CuaDriver inventory succeeds after browser failure.');
  currentStep='host-retirement';hostCleanup=await transport.control('end',{lease,reason:'turn_end'});check(hostCleanup.cleanup==='confirmed','host_retirement_unconfirmed');lease=undefined;
 }catch(error){failure={code:typeof error.code==='string'?error.code:'acceptance_failure',step:currentStep};}
 finally{
  if(signalRetirement)try{await signalRetirement;}catch{failure??={code:'signal_retirement_unconfirmed',step:'cleanup'};}
  if(lease)try{hostCleanup=await transport.control('end',{lease,reason:'stop'});if(hostCleanup.cleanup!=='confirmed')failure??={code:'host_retirement_unconfirmed',step:'cleanup'};}catch{failure??={code:'host_retirement_unavailable',step:'cleanup'};}
  try{await client.close();await transport.close();}catch{failure??={code:'transport_close_unconfirmed',step:'cleanup'};}
  if(nativeBeforeCount&&nativeAfterCount)try{
   const records=await diagnosticRecords(join(root,'native-runtime'));nativeDispatchProof=assertNativeDispatchRecords(records);await persist('native-dispatch-evidence.json',{proof:nativeDispatchProof,records});
  }catch{failure??={code:'native_inventory_dispatch_unproven',step:'cleanup'};}
  const noDesktopOwner=await absent(config.desktopLease),noBrowserOwner=await absent(join(serviceRoot,'owner')),noManifest=await absent(manifestPath);
  if(!noDesktopOwner||!noBrowserOwner||!noManifest)failure??={code:'owner_or_browser_artifact_survived',step:'cleanup'};
  if(hostCleanup?.cleanup==='confirmed'&&noDesktopOwner&&noBrowserOwner&&noManifest)checks.push('Host retirement and MCP closure are confirmed; no desktop/browser owner or supplied browser release remains.');
  process.removeListener('SIGINT',stop);process.removeListener('SIGTERM',stop);
  const after=await identity(checkout,config.driver),executionBuildUnchanged=after.sha256===before.sha256&&after.nodeSHA256===before.nodeSHA256&&after.driverSHA256===before.driverSHA256;if(!executionBuildUnchanged)failure??={code:'execution_identity_changed',step:'cleanup'};
  const report={version:1,name:'native-isolation',root,run,executionBuildUnchanged,nativeBeforeCount,nativeAfterCount,browserRefusal,nativeDispatchProof,trace,checks,hostCleanup,noDesktopOwner,noBrowserOwner,noManifest,failure,scope:'Actual Driver native application inventory only; no page attachment, native input, app installation, profile modification or permission change.'};await persist('report.json',report);return report;
 }
}
if(process.argv[1]&&resolve(process.argv[1])===fileURLToPath(import.meta.url)){
 try{const report=await runAcceptance(parseArguments(process.argv.slice(2)));console.log(JSON.stringify({report:join(report.root,'report.json'),checks:report.checks.length,failure:report.failure??null,cleanup:report.hostCleanup?.cleanup??'unconfirmed'}));if(report.failure||report.hostCleanup?.cleanup!=='confirmed')process.exitCode=1;}catch(error){console.error(JSON.stringify({code:typeof error.code==='string'?error.code:'acceptance_setup_failure'}));process.exitCode=1;}
}

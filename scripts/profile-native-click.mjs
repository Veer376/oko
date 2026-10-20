#!/usr/bin/env node
// Explicit disposable-fixture profiling; never starts a helper or retries input.
import {Client} from '@modelcontextprotocol/sdk/client/index.js';
import {StdioClientTransport} from '@modelcontextprotocol/sdk/client/stdio.js';
import {StdioServerTransport} from '@modelcontextprotocol/sdk/server/stdio.js';
import {CuaDriverClient} from 'opensky-cua';
import {DaemonSocketDriverClient} from '../dist/daemon-driver.js';
import {OpenSkyProvider} from '../dist/provider.js';
import {createServer} from '../dist/server.js';
import {readFile,writeFile,appendFile,mkdir,chmod,readdir,open,unlink} from 'node:fs/promises';
import {createHash,randomUUID} from 'node:crypto';
import {fileURLToPath} from 'node:url';
import {dirname,join} from 'node:path';
import assert from 'node:assert/strict';
const root=dirname(dirname(fileURLToPath(import.meta.url)));
const arg=name=>{const i=process.argv.indexOf(name);return i<0?undefined:process.argv[i+1];};
const config=JSON.parse(await readFile(join(root,'build/fixture-runtime.json'),'utf8'));
const pause=ms=>new Promise(r=>setTimeout(r,ms));
const read=async p=>JSON.parse(await readFile(p,'utf8'));
const write=(p,v)=>writeFile(p,JSON.stringify(v,null,2)+'\n');
if(process.argv.includes('--server')){
 const log=arg('--native-log');if(!log)throw new Error('Exact native log required');
 const Driver=process.argv.includes('--daemon-native')?DaemonSocketDriverClient:CuaDriverClient;
 const raw=new Driver({...config,env:{...process.env,CUA_HOME:config.homeDir},autoStart:false,autoInstall:false,timeoutMs:null});
 const driver={sessionOwnership:raw.sessionOwnership,status:()=>raw.status(),async call(tool,args){
  const started=performance.now();let value,failure;
  try{value=await raw.call(tool,args);return value;}catch(error){failure=true;throw error;}
  finally{if(['click','get_window_state','list_windows'].includes(tool))await appendFile(log,JSON.stringify({tool,elapsedMs:performance.now()-started,outcome:failure?'unknown':'returned',...(value?.structured?.diagnostic_click_timing?{timing:value.structured.diagnostic_click_timing}:{})})+'\n');}
 }};
 const {server,closeRuntime}=createServer(new OpenSkyProvider(config,driver));
 for(const signal of ['SIGINT','SIGTERM'])process.once(signal,()=>void closeRuntime().then(()=>process.exit(0),()=>process.exit(1)));
 await server.connect(new StdioServerTransport());
}else{
 if(!process.argv.includes('--run'))throw new Error('Use --run with the explicitly launched profiling helper and disposable fixture');
 const phaseLog=arg('--phase-log');assert.ok(phaseLog,'Explicit daemon phase log required');
 const trials=Number(arg('--trials')??10);assert.ok(Number.isInteger(trials)&&trials>0&&trials<=30);
 // LaunchServices startup is asynchronous. A read-only readiness precondition
 // avoids admitting a trial against a not-yet-serving owned helper.
 const probe=new CuaDriverClient({...config,env:{...process.env,CUA_HOME:config.homeDir},autoStart:false,autoInstall:false,timeoutMs:null});
 let ready=false;for(let i=0;i<50;i++){if((await probe.status()).running){ready=true;break;}await pause(100);}assert.ok(ready,'Already-launched helper is not ready');
 const oracle=join(root,'research/evidence/refetch-pilot-fixture');
 const lock=await open(join(oracle,'coordinator.lock'),'wx');await lock.writeFile(JSON.stringify({pid:process.pid,mode:'click_profile'}));
 const directory=join(root,'research/evidence/native-click-profile',new Date().toISOString().replaceAll(':','-')+'-'+randomUUID());
 await mkdir(join(directory,'artifacts'),{recursive:true});
 const artifacts=[],results=[];let failure;
 const digest=bytes=>createHash('sha256').update(bytes).digest('hex');
 async function compiled(dir){const out=[];for(const e of await readdir(dir,{withFileTypes:true})){const p=join(dir,e.name);if(e.isDirectory())out.push(...await compiled(p));else if(e.isFile()&&p.endsWith('.js'))out.push(p);}return out;}
 async function command(action,extra={}){const id=randomUUID();await write(join(oracle,'command.json'),{id,action,...extra});for(let i=0;i<100;i++){const s=await read(join(oracle,'state.json'));if(s.lastCommand===id)return s;await pause(30);}throw new Error('Fixture mailbox not acknowledged');}
 const files=[...await compiled(join(root,'dist')),...await compiled(join(root,'vendor/opensky/dist')),config.binaryPath,join(config.appPath,'Contents/Resources/native-build.json'),join(config.appPath,'Contents/Resources/native-source.patch'),join(root,'patches/opensky-launch-env.patch'),join(root,'package-lock.json'),join(root,'vendor/opensky/package-lock.json'),join(root,'sources.lock.json'),join(root,'build/Companion Native Fixture.app/Contents/MacOS/fixture'),join(root,'tests/NativeFixture.swift'),fileURLToPath(import.meta.url)];
 try{
  for(const [i,path] of files.entries()){const bytes=await readFile(path),snapshot=join(directory,'artifacts',String(i));await writeFile(snapshot,bytes);await chmod(snapshot,0o400);artifacts.push({path,sha256:digest(bytes),snapshot});}
  for(let iteration=0;iteration<trials;iteration++)for(const variant of ['normal','reordered_retained']){
   const trial=join(directory,`${variant}-${iteration}`);await mkdir(trial);const nativeLog=join(trial,'native.jsonl');
   const transport=new StdioClientTransport({command:process.execPath,args:[fileURLToPath(import.meta.url),'--server','--native-log',nativeLog],cwd:root,stderr:'pipe'});
   const client=new Client({name:'native-click-profile',version:'0.1'},{capabilities:{}});
   try{
    await command('resetRefetch');await command('showRefetch');const before=await command('snapshot');assert.ok(before.active&&before.refetch.key&&before.refetch.actions.length===0);await write(join(trial,'before.json'),before);
    await client.connect(transport);
    const setup='let app=await cua.getApp("dev.macvoicecompanion.computeruse.fixture");let state=await app.getAXState({emit:false,disableDiffing:true});let rows=state.split("\\n").filter(line=>line.includes("id=fixture.refetch.target"));if(rows.length!==1)throw new Error("Need exact target");let index=Number(/\\[(\\d+)\\]/.exec(rows[0])[1]);';
    await writeFile(join(trial,'setup.js'),setup);const setupReceipt=await client.callTool({name:'js',arguments:{code:setup}});await write(join(trial,'setup-receipt.json'),setupReceipt);assert.ok(!setupReceipt.isError,'Setup refused; input will not be attempted');
    const perturbed=variant==='normal'?await command('snapshot'):await command('mutateRefetch',{variant});await write(join(trial,'perturbed.json'),perturbed);
    const action='let started=performance.now();await app.click(index);nodeRepl.write({elapsedMs:performance.now()-started});';await writeFile(join(trial,'action.js'),action);
    const phaseOffset=(await readFile(phaseLog)).byteLength;
    const receipt=await client.callTool({name:'js',arguments:{code:action}});await write(join(trial,'action-receipt.json'),receipt);
    const after=await command('snapshot');await pause(1000);const final=await command('snapshot');await write(join(trial,'after.json'),after);await write(join(trial,'final.json'),final);
    assert.ok(!receipt.isError,'Click failed; no replay');assert.equal(final.pid,before.pid);assert.equal(final.refetch.generation,before.refetch.generation);assert.equal(final.refetch.actionsDropped,0);
    const changes=Object.entries(final.refetch.actionCounts).filter(([id,count])=>count>(perturbed.refetch.actionCounts[id]??0));assert.equal(changes.length,1);assert.equal(changes[0][0],before.refetch.originalInstance);assert.equal(changes[0][1]-(perturbed.refetch.actionCounts[changes[0][0]]??0),1);assert.deepEqual(after.refetch.actionCounts,final.refetch.actionCounts);
    const native=(await readFile(nativeLog,'utf8')).trim().split('\n').map(JSON.parse);const clicks=native.filter(r=>r.tool==='click');const success=clicks.at(-1);const phaseLines=(await readFile(phaseLog)).subarray(phaseOffset).toString('utf8').split('\n').filter(line=>line.includes('COMPANION_CLICK_PHASES '));assert.equal(phaseLines.length,1,'Expected exactly one successful indexed AX profile; no inferred timing');const timing=JSON.parse(phaseLines[0].split('COMPANION_CLICK_PHASES ')[1]);await write(join(trial,'phases.json'),timing);success.timing=timing;assert.equal(clicks.length,variant==='normal'?1:2);
    const sample={variant,iteration,elapsedMs:JSON.parse(receipt.content.find(b=>b.type==='text').text).elapsedMs,nativeClicks:clicks,targetEffect:'original_once',lateEffects:false};results.push(sample);await write(join(trial,'report.json'),sample);process.stdout.write(JSON.stringify({variant,iteration,elapsedMs:sample.elapsedMs,phases:success.timing.phases_ms})+'\n');
   }finally{await client.close();}
  }
 }catch(error){failure=String(error.stack??error);process.exitCode=1;}
 finally{
  const drift=[];for(const a of artifacts)if(digest(await readFile(a.path))!==a.sha256)drift.push(a.path);
  if(drift.length)process.exitCode=1;
  const summary={status:failure||drift.length?'incomplete_profile':'profile_complete_not_acceptance',results,artifacts,drift,failure,limits:['Opt-in successful indexed AX branch only; other native routes and refusals have no phase timings.','Same host/fixture and sequential fresh MCP connections; not reference parity or agent reasoning timing.','Input receipt is separate from independent target counters; post-return late-effect window is one second.']};
  await write(join(directory,'summary.json'),summary);await write(join(root,'research/native-click-profile.json'),{...summary,evidence:directory});
  await lock.close();await unlink(join(oracle,'coordinator.lock'));process.stdout.write(JSON.stringify({directory,status:summary.status,trials:results.length,failure})+'\n');
 }
}

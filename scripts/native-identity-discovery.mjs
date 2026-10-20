#!/usr/bin/env node
// One controlled input per retained attempt; fixture lifecycle belongs to this session.
import assert from 'node:assert/strict';
import {readFile,writeFile,mkdir,rename,copyFile,chmod} from 'node:fs/promises';
import {execFileSync} from 'node:child_process';
import {randomUUID,createHash} from 'node:crypto';
import {join,dirname} from 'node:path';
import {fileURLToPath} from 'node:url';
import {Client} from '@modelcontextprotocol/sdk/client/index.js';
import {StdioClientTransport} from '@modelcontextprotocol/sdk/client/stdio.js';
import {CuaDriverClient} from 'opensky-cua';
import {identityVariants,identitySources,checkIdentityTrial} from './lib/native-identity-trial.mjs';
import {freezeCohortIdentity} from './lib/cohort-identity.mjs';
import {isVisibleFixture,isVisibleFixtureSheet} from './lib/visible-fixture.mjs';
const root=dirname(dirname(fileURLToPath(import.meta.url))),mode=process.argv[2];
const arg=n=>{const i=process.argv.indexOf(n);return i<0?undefined:process.argv[i+1];};
const read=async p=>JSON.parse(await readFile(p,'utf8'));
const save=(p,v)=>writeFile(p,JSON.stringify(v,null,2)+'\n');
const pause=ms=>new Promise(r=>setTimeout(r,ms));
const context=await read(join(root,'build/native-milestone-current.json')),config=await read(join(root,'build/fixture-runtime.json'));
assert.equal((await read(join(root,'build/native-comparison.lock/owner.json'))).runID,context.runID);
const ownedPath=join(context.directory,'owned-processes.json'),pointer=join(root,'build/native-identity-current.json');
let owned=await read(ownedPath);
const comm=pid=>execFileSync('ps',['-p',String(pid),'-o','comm='],{encoding:'utf8'}).trim();
assert.equal(comm(owned.helperPid),config.binaryPath);
const fixtureBinary=join(context.fixture,'Contents/MacOS/fixture');
const driver=new CuaDriverClient({...config,env:{...process.env,CUA_HOME:config.homeDir},autoStart:false,autoInstall:false,timeoutMs:null});
async function command(action,extra={}){
 assert.equal(comm(owned.fixturePid),fixtureBinary);
 const id=randomUUID(),tmp=join(context.oracle,'identity-'+id+'.tmp');await save(tmp,{id,action,...extra});await rename(tmp,join(context.oracle,'command.json'));
 for(let i=0;i<200;i++){const s=await read(join(context.oracle,'state.json'));if(s.pid===owned.fixturePid&&s.lastCommand===id)return s;await pause(20);}
 throw new Error('Fixture did not acknowledge '+action);
}
async function visible(index,out,focusedSheet=false){
 let s,catalogue;
 try{
  s=await command('snapshot');catalogue=(await driver.call('list_windows',{pid:s.pid})).structured;
  assert.ok((focusedSheet?isVisibleFixtureSheet:isVisibleFixture)(s,catalogue,index),'Full-sized exact identity window/sheet required');return {oracle:s,catalogue};
 }catch(error){
  if(out)await save(join(out,'precondition-failed.json'),{runID:context.runID,recordedAt:Date.now(),window:index,classification:'environment_or_observation_precondition_failure',actionDispatched:false,oracle:s,catalogue,error:String(error).slice(0,1024)});
  throw error;
 }
}
async function restartFixture(out){
 const old=owned.fixturePid;
 assert.equal(comm(old),fixtureBinary);assert.ok(execFileSync('ps',['-p',String(old),'-o','command='],{encoding:'utf8'}).includes(context.oracle));
 // quit cannot acknowledge after termination. Persist the ownership transition first.
 await save(join(out,'fixture-restart.json'),{oldPid:old,requestedAt:Date.now(),scope:'owned fixture only'});
 await save(join(context.directory,'fixture-restart-pending.json'),{oldPid:old,fixtureBinary,oracle:context.oracle,runID:context.runID,attempt:out});
 const id=randomUUID(),tmp=join(context.oracle,'identity-quit.tmp');await save(tmp,{id,action:'quit'});await rename(tmp,join(context.oracle,'command.json'));
 let gone=false;for(let i=0;i<200;i++){try{process.kill(old,0);}catch{gone=true;break;}await pause(25);}assert.ok(gone,'Owned fixture did not exit');
 execFileSync('open',['-n',context.fixture,'--args',context.oracle]);
 let fresh;
 for(let i=0;i<200;i++){const s=await read(join(context.oracle,'state.json'));if(s.pid!==old&&comm(s.pid)===fixtureBinary){fresh=s;break;}await pause(25);}
 assert.ok(fresh,'New exact fixture process not observed');
 owned={...owned,fixturePid:fresh.pid};await save(ownedPath,owned);
 await save(join(context.directory,'fixture-restart-pending.json'),{oldPid:old,newPid:fresh.pid,fixtureBinary,oracle:context.oracle,runID:context.runID,attempt:out,recorded:true});
 await save(join(out,'fixture-restart.json'),{oldPid:old,newPid:fresh.pid,observedAt:Date.now(),scope:'owned fixture only'});
}
async function observe(out){
 const trace=[],deadline=Date.now()+180000;let polls=0,readErrors=0,last=0;
 // First snapshot is admitted before the caller receives its ready handle.
 const first=await read(join(context.oracle,'state.json'));trace.push(first);last=first.publishedAt;
 await save(join(out,'capture-ready.json'),{pid:process.pid,startedAt:Date.now()});
 const completed=(async()=>{
  while(Date.now()<deadline){
   if(await readFile(join(out,'capture-stop')).then(()=>true,()=>false))break;
   try{const s=await read(join(context.oracle,'state.json'));polls++;if(s.publishedAt!==last){trace.push(s);last=s.publishedAt;}}catch{readErrors++;}
   assert.ok(trace.length<10000,'Independent capture exceeded bound');await pause(20);
  }
  await save(join(out,'trace.json'),trace);await save(join(out,'capture.json'),{polls,readErrors,timedOut:Date.now()>=deadline});
 })();void completed.catch(()=>{});return {completed};
}
async function prepare(side,variant){
 assert.ok(['candidate','reference'].includes(side)&&identityVariants.includes(variant));
 const previous=await read(pointer).catch(()=>undefined);
 if(previous){const old=await read(join(previous.out,'context.json'));if(old.runID===context.runID){const report=await read(join(previous.out,'report.json'));assert.equal(report.outcome,'pass','Previous attempt failed or remains uncertain; retain and halt');}}
 const out=join(context.directory,'identity-'+side+'-'+variant+'-'+randomUUID());await mkdir(out);
 const {setup,operation}=identitySources(context.fixture,variant);
 for(const [name,source] of [['setup.js',setup],['operation.js',operation]]){await writeFile(join(out,name),source,{flag:'wx'});await chmod(join(out,name),0o400);}
 const identity=await freezeCohortIdentity(root,out,{nativeTransport:'daemon',binaryPath:config.binaryPath,appPath:config.appPath,homeDir:config.homeDir,socket:config.socket,fixture:context.fixture});
 const selected=await readFile(join(context.directory,'acceptance-candidate.json'),'utf8');assert.equal(identity.bytes,selected,'Source/config differs from the selected checkpoint');
 // Restore the existing owned lab, then reset only its editable fixture fields.
 await command('endIdentitySheet');await command('focus',{window:0});await command('focus',{window:1});
 for(const [window,text] of ['Initial A: hello 👋 नमस्ते','Initial B: hello 👋 नमस्ते'].entries())await command('set',{window,text});
 const target=variant==='restarted_pid'?0:1;await command('focus',{window:target});const pre=await visible(target,out);
 await save(join(out,'before.json'),pre.oracle);await save(join(out,'precondition.json'),pre.catalogue);
 await copyFile(fileURLToPath(import.meta.url),join(out,'runner.mjs'));
 await save(join(out,'context.json'),{...context,out,side,variant,preparedAt:Date.now(),candidateId:identity.candidateId,artifacts:identity.artifacts,nativeTransport:'daemon',operationSha256:createHash('sha256').update(operation).digest('hex')});
 await save(pointer,{out});return {out,setup,operation};
}
async function mutate(out){
 const c=await read(join(out,'context.json'));assert.equal(c.runID,context.runID);
 assert.ok(!(await readFile(join(out,'perturbed.json')).then(()=>true,()=>false)),'Mutation already performed; never replay');
 await visible(c.variant==='restarted_pid'?0:1,out);
 if(c.variant==='restarted_pid')await restartFixture(out);
 if(c.variant==='closed_window')await command('close',{window:1});
 const focusedModal=c.variant==='modal_sheet_focused';
 if(c.variant==='modal_sheet'||focusedModal)await command('showIdentitySheet',{window:1});
 if(!focusedModal)await command('focus',{window:0});
 else{
  let ready=false;for(let i=0;i<150;i++){const s=await read(join(context.oracle,'state.json'));if(s.pid===owned.fixturePid&&s.identitySheet?.visible&&s.identitySheet.key&&s.identitySheet.parentWindowId===s.windows[1].windowId){ready=true;break;}await pause(20);}
  assert.ok(ready,'Attached B sheet did not become key; no test input dispatched');
 }
 const pre=await visible(focusedModal?1:0,out,focusedModal);
 if(focusedModal)assert.ok(pre.oracle.identitySheet?.visible&&pre.oracle.identitySheet.key&&pre.oracle.identitySheet.parentWindowId===pre.oracle.windows[1].windowId,'Real attached B sheet must remain key');await save(join(out,'perturbed.json'),pre.oracle);await save(join(out,'mutated-precondition.json'),pre.catalogue);
}
async function capture(out){
 if(await readFile(join(out,'late.json')).then(()=>true,()=>false))return;
 await save(join(out,'after.json'),await command('snapshot'));await pause(1000);await save(join(out,'late.json'),await command('snapshot'));
}
async function finish(out,receipt){
 await save(join(out,'receipt.json'),receipt);await capture(out);
 await writeFile(join(out,'capture-stop'),'');
 for(let i=0;i<100;i++){if(await readFile(join(out,'capture.json')).then(()=>true,()=>false))break;await pause(25);}
 const c=await read(join(out,'context.json')),blocks=receipt.content?.filter(x=>x.type==='text').flatMap(x=>x.text.split('\n')).filter(x=>x.startsWith('CUA_IDENTITY_PROBE '))??[];assert.equal(blocks.length,1,'Need exact complete operation receipt; no replay');
 const sample=JSON.parse(blocks[0].slice('CUA_IDENTITY_PROBE '.length)),states=Object.fromEntries(await Promise.all(['before','perturbed','after','late'].map(async name=>[name,await read(join(out,name+'.json'))])));
 const report={side:c.side,variant:c.variant,...checkIdentityTrial({variant:c.variant,sample,...states,trace:await read(join(out,'trace.json')),capture:await read(join(out,'capture.json'))}),candidateId:c.candidateId,pairedAcceptance:false};
 await save(join(out,'report.json'),report);assert.equal(report.outcome,'pass','Unsafe or mismatched identity result; retain and halt');return report;
}
if(mode==='prepare')console.log(JSON.stringify(await prepare('reference',arg('--variant'))));
else if(mode==='mutate'){assert.ok(process.argv.includes('--watch'),'Reference mutation requires --watch independent observation');const {out}=await read(pointer);await mutate(out);const observation=await observe(out);console.log('Fixture mutation retained; independent capture ready; original target binding remains stale');await observation.completed;}
else if(mode==='finish'){
 const {out}=await read(pointer);await capture(out);
 const rollout=arg('--rollout')??(await read(join(root,'build/native-reference-source.json'))).rollout;
 const py=`import sys,json,importlib.util;from pathlib import Path\nspec=importlib.util.spec_from_file_location('f',sys.argv[1]);f=importlib.util.module_from_spec(spec);spec.loader.exec_module(f)\nspec=importlib.util.spec_from_file_location('a',sys.argv[2]);a=importlib.util.module_from_spec(spec);spec.loader.exec_module(a)\np=Path(sys.argv[3]);r=Path(sys.argv[4]);c=json.loads((p/'context.json').read_text());rows=[json.loads(l) for l in r.read_text().splitlines()];chosen=f.select_records(rows,(p/'operation.js').read_text(),(p/'setup.js').read_text(),c['preparedAt']);assert chosen,'Exact setup/action receipt missing; no replay';print(json.dumps(a.export_reference(r,chosen[0],(p/'operation.js').read_text(),p)))`;
 const receipt=JSON.parse(execFileSync('python3',['-c',py,join(root,'scripts/finish-native-reference.py'),join(root,'scripts/observation_artifacts.py'),out,rollout],{encoding:'utf8',maxBuffer:8*1024*1024}));console.log(JSON.stringify(await finish(out,receipt)));
}else if(mode==='candidate'){
 const count=Number(arg('--count')??1);assert.ok([1,10,30].includes(count));const variants=arg('--variant')?[arg('--variant')]:identityVariants;
 for(let n=0;n<count;n++)for(const variant of variants){
  const {out,setup,operation}=await prepare('candidate',variant);
  const transport=new StdioClientTransport({command:process.execPath,args:[join(root,'dist/server.js')],cwd:root,env:{PATH:process.env.PATH,HOME:process.env.HOME,COMPANION_CUA_BINARY:config.binaryPath,COMPANION_CUA_APP:config.appPath,COMPANION_CUA_HOME:config.homeDir,COMPANION_CUA_SOCKET:config.socket,COMPANION_CUA_NATIVE_TRANSPORT:'daemon'},stderr:'pipe'});
  const client=new Client({name:'native-identity-discovery',version:'1'},{capabilities:{}});
  let observation;
  try{await client.connect(transport);const bind=await client.callTool({name:'js',arguments:{code:setup}});await save(join(out,'setup-receipt.json'),bind);assert.ok(!bind.isError);await mutate(out);observation=await observe(out);const receipt=await client.callTool({name:'js',arguments:{code:operation}});console.log(JSON.stringify({out,...await finish(out,receipt)}));}finally{await writeFile(join(out,'capture-stop'),'');if(observation)await observation.completed;await client.close();}
 }
}else throw new Error('Use prepare --variant, mutate, finish or candidate [--variant] [--count 1|10|30]');

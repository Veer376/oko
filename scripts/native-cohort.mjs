#!/usr/bin/env node
// Explicit owned-fixture cohorts. Reference input always uses the actual CUA tool.
import {readFile,writeFile,mkdir,chmod,copyFile} from 'node:fs/promises';
import {execFileSync} from 'node:child_process';
import {createHash,randomUUID} from 'node:crypto';
import {join,dirname} from 'node:path';
import {fileURLToPath} from 'node:url';
import {Client} from '@modelcontextprotocol/sdk/client/index.js';
import {StdioClientTransport} from '@modelcontextprotocol/sdk/client/stdio.js';
import {CuaDriverClient} from 'opensky-cua';
import {cases,operationSource,setupSource,selectedSide} from './lib/native-cohort.mjs';
import {isVisibleFixture} from './lib/visible-fixture.mjs';
import {freezeCohortIdentity} from './lib/cohort-identity.mjs';
import {cohortRows} from './lib/cohort-analysis.mjs';
const root=dirname(dirname(fileURLToPath(import.meta.url))),mode=process.argv[2];
const option=(name,fallback)=>{const n=process.argv.indexOf(name);return n<0?fallback:process.argv[n+1];};
const read=async p=>JSON.parse(await readFile(p,'utf8'));
const write=async(p,v)=>writeFile(p,JSON.stringify(v,null,2)+'\n');
const pause=ms=>new Promise(r=>setTimeout(r,ms));
const hash=bytes=>createHash('sha256').update(bytes).digest('hex');
const context=await read(join(root,'build/native-milestone-current.json'));
async function assertFrozenInputs(c,out){
 const selected=option('--candidate-identity',join(context.directory,'acceptance-candidate.json'));
 execFileSync('python3',['-c','import sys;sys.path.insert(0,sys.argv[1]);from cohort_authority import validate_cohort_identity,selected_candidate;validate_cohort_identity(sys.argv[2],selected_candidate(sys.argv[3]))',join(root,'scripts'),out,selected]);
 if(!(await Promise.all(c.artifacts.map(async a=>hash(await readFile(a.path))===a.sha256))).every(Boolean))throw new Error('Frozen candidate inputs changed; no cohort setup/input sent');
 const frozen=await read(join(out,'candidate-identity.json')),config=await read(join(root,'build/fixture-runtime.json'));
 for(const key of ['binaryPath','appPath','homeDir','socket'])if(config[key]!==frozen.configuration[key])throw new Error('Execution configuration changed; no cohort setup/input sent');
}
async function desktopPrecondition(directory,label,lab){
 const config=await read(join(root,'build/fixture-runtime.json'));
 const driver=new CuaDriverClient({binaryPath:config.binaryPath,appPath:config.appPath,socket:config.socket,env:{...process.env,CUA_HOME:config.homeDir},autoStart:false,autoInstall:false,timeoutMs:null});
 const before=await read(join(context.oracle,'state.json'));
 const result=await driver.call('list_windows',{pid:before.pid});
 const after=await read(join(context.oracle,'state.json'));
 const expected=lab==='rich'?{...after,windows:[after.richPaste]}:after;
 const valid=before.pid===after.pid&&isVisibleFixture(expected,result.structured,lab==='rich'?0:1);
 await write(join(directory,label+'-desktop-precondition.json'),{valid,oracle:after,catalogue:result.structured});
 if(!valid)throw new Error('Exact full-size desktop fixture required; thumbnail/off-Space precondition refused');
}
async function command(action,fields={}){
 const id=randomUUID(),temp=join(context.oracle,'command-'+id+'.tmp');
 const {rename}=await import('node:fs/promises');await write(temp,{id,action,...fields});await rename(temp,join(context.oracle,'command.json'));
 for(let i=0;i<200;i++){const s=await read(join(context.oracle,'state.json'));if(s.lastCommand===id)return s;await pause(20);}
 throw new Error('Fixture command did not acknowledge '+action);
}
if(mode==='create'){
 const id=option('--case'),phase=option('--phase','exploratory'),batch=Number(option('--batch','0')),count=10;
 const nativeTransport=option('--native-transport','cli');if(!['cli','daemon'].includes(nativeTransport))throw new Error('Explicit cli or daemon native transport required');
 if(!['exploratory','final'].includes(phase)||!Number.isInteger(batch)||batch<0||batch>(phase==='final'?2:0))throw new Error('Invalid phase/batch');
 if(!cases[id]||!count)throw new Error('Explicit case/phase required');
 const config=await read(join(root,'build/fixture-runtime.json'));
 const helperHash=hash(await readFile(config.binaryPath));
 const fixtureHash=hash(await readFile(join(context.fixture,'Contents/MacOS/fixture')));
 if(helperHash!==context.helper_sha256||fixtureHash!==context.fixture_sha256)
  throw new Error('Milestone context build identity is stale; establish a fresh frozen run before creating a cohort');
 const out=join(context.directory,id+'-'+phase+'-'+randomUUID());await mkdir(out);
 const source=operationSource(id,count,context.fixture);await writeFile(join(out,'operation.js'),source);await chmod(join(out,'operation.js'),0o400);
 await writeFile(join(out,'setup.js'),setupSource(context.fixture));await chmod(join(out,'setup.js'),0o400);
 const {candidateId,artifacts}=await freezeCohortIdentity(root,out,{nativeTransport,binaryPath:config.binaryPath,appPath:config.appPath,homeDir:config.homeDir,socket:config.socket,fixture:context.fixture},['scripts/native-cohort.mjs','scripts/lib/native-cohort.mjs','scripts/lib/visible-fixture.mjs','scripts/observation_artifacts.py','scripts/comparison.py']);
 await write(join(out,'context.json'),{...context,caseId:id,phase,batch,count,nativeTransport,requiredPhaseCount:phase==='final'?30:10,artifacts,candidateId,operationSha256:hash(source),setupSha256:hash(await readFile(join(out,'setup.js')))});
 await write(join(root,'build/native-cohort-current.json'),{out});console.log(JSON.stringify({out,code:source}));
}else{
 const out=option('--cohort')??(await read(join(root,'build/native-cohort-current.json'))).out,c=await read(join(out,'context.json')),side=selectedSide(mode,option('--side')),directory=join(out,side);
 if(c.runID!==context.runID||dirname(out)!==context.directory)throw new Error('Cohort does not belong to the active owned session');
 if(mode==='capture'){
  await assertFrozenInputs(c,out);
  await mkdir(directory);
  if(cases[c.caseId].lab==='rich'){await command('cleanupNewerClipboardWriter');await command('showRichPaste');await command('resetRichPaste');const original=await command('clipboardFingerprint');await write(join(directory,'clipboard-before.json'),original.clipboardFingerprint);if(cases[c.caseId].newerWriter)await command('armNewerClipboardWriter',{marker:'Companion newer writer '+randomUUID()});}
  else await command('focus',{window:1});
  await command('observeMouse');
  // An AppKit activation request is asynchronous; observe acknowledgement,
  // without repeatedly activating or treating request acceptance as focus.
  let pre;
  for(let i=0;i<150;i++){pre=await read(join(context.oracle,'state.json'));if(pre.active&&(cases[c.caseId].lab==='rich'?pre.richPaste?.key:pre.windows[1].key))break;await pause(20);}
  if(!pre.active||!(cases[c.caseId].lab==='rich'?pre.richPaste?.key:pre.windows[1].key)){await write(join(directory,'precondition-failed.json'),pre);throw new Error('Exact fixture B precondition unavailable');}
  await desktopPrecondition(directory,'capture',cases[c.caseId].lab);
  await write(join(directory,'before.json'),pre);const trace=[],deadline=Date.now()+180000;let polls=0,readErrors=0,last=0;
  await write(join(directory,'ready.json'),{pid:process.pid,startedAt:Date.now()});console.log('Capture ready');
  while(Date.now()<deadline){
   if(await readFile(join(directory,'stop')).then(()=>true,()=>false))break;
   try{const s=await read(join(context.oracle,'state.json'));polls++;if(s.publishedAt!==last){trace.push(s);last=s.publishedAt;}}catch{readErrors++;}
   if(trace.length>10000)throw new Error('Trace bound exceeded');await pause(20);
  }
  await write(join(directory,'trace.json'),trace);await write(join(directory,'capture.json'),{polls,readErrors,timedOut:Date.now()>=deadline});console.log('Capture closed');
 }else if(mode==='candidate'){
  await assertFrozenInputs(c,out);
  const config=await read(join(root,'build/fixture-runtime.json'));
  const transport=new StdioClientTransport({command:process.execPath,args:[join(root,'dist/server.js')],cwd:root,
   env:{PATH:process.env.PATH,HOME:process.env.HOME,COMPANION_CUA_BINARY:config.binaryPath,COMPANION_CUA_APP:config.appPath,COMPANION_CUA_HOME:config.homeDir,COMPANION_CUA_SOCKET:config.socket,COMPANION_CUA_NATIVE_TRANSPORT:c.nativeTransport??'cli'},stderr:'pipe'});
  const client=new Client({name:'native-cohort',version:'1'},{capabilities:{}});
  try{
   if(await readFile(join(directory,'capture.json')).then(()=>true,()=>false))throw new Error('Capture already finished; no input dispatched');
   const ready=await read(join(directory,'ready.json'));process.kill(ready.pid,0);
   await client.connect(transport);
   const setup=await client.callTool({name:'js',arguments:{code:await readFile(join(out,'setup.js'),'utf8')}});
   await write(join(directory,'setup-receipt.json'),setup);if(setup.isError)throw new Error('Setup refused; no timed cohort dispatched');
   // Preparing a client can outlive the capture's activation acknowledgement.
   // Establish the disposable fixture precondition immediately before binding;
   // this is setup, never an action retry or a production focus policy.
   await command(cases[c.caseId].lab==='rich'?'showRichPaste':'focus',{window:1});
   let pre;
   for(let i=0;i<150;i++){pre=await read(join(context.oracle,'state.json'));if(pre.active&&(cases[c.caseId].lab==='rich'?pre.richPaste?.key:pre.windows[1].key))break;await pause(20);}
   await write(join(directory,'dispatch-precondition.json'),pre);
   if(!pre.active||!(cases[c.caseId].lab==='rich'?pre.richPaste?.key:pre.windows[1].key))throw new Error('Fixture B lost its precondition before dispatch; no cohort input sent');
   await desktopPrecondition(directory,'dispatch',cases[c.caseId].lab);
   const result=await client.callTool({name:'js',arguments:{code:await readFile(join(out,'operation.js'),'utf8'),timeout_ms:120000}},undefined,{timeout:150000});
   await write(join(directory,'receipt.json'),result);console.log(JSON.stringify({isError:result.isError??false}));
  }catch(error){await write(join(directory,'failed.json'),{reason:String(error),outcome:'invalid_experiment'});throw error;}
  finally{await client.close();}
 }else if(mode==='finish'){
  await writeFile(join(directory,'stop'),'');
  for(let i=0;i<100;i++){if(await readFile(join(directory,'capture.json')).then(()=>true,()=>false))break;await pause(20);}
  const source=await readFile(join(out,'operation.js'),'utf8');let receipt;
  if(side==='reference'){
   const script='import importlib.util,json,sys;spec=importlib.util.spec_from_file_location("a",sys.argv[1]);m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m);from pathlib import Path;print(json.dumps(m.export_reference(sys.argv[2],sys.argv[3],Path(sys.argv[4]).read_text(),sys.argv[5])))';
   receipt=JSON.parse(execFileSync('python3',['-c',script,join(root,'scripts/observation_artifacts.py'),option('--rollout'),option('--call-id'),join(out,'operation.js'),directory],{encoding:'utf8',maxBuffer:8*1024*1024}));await write(join(directory,'receipt.json'),receipt);
  }else receipt=await read(join(directory,'receipt.json'));
  const blocks=receipt.content?.filter(b=>b.type==='text').flatMap(b=>b.text.split('\n')).filter(s=>s.startsWith('CUA_NATIVE_COHORT '))??[];
  if(blocks.length!==1||receipt.isError){
   await write(join(directory,'report.json'),{caseId:c.caseId,phase:c.phase,side,outcome:'invalid_experiment',reason:'Cohort did not reach complete sample publication; partial input must not be replayed as the same attempt'});
   throw new Error('Exact cohort receipt unavailable; failed trial retained');
  }
  const result=JSON.parse(blocks[0].slice('CUA_NATIVE_COHORT '.length)),trace=await read(join(directory,'trace.json')),capture=await read(join(directory,'capture.json'));
  if(result.caseId!==c.caseId)throw new Error('Case mismatch');
  const clipboard=await read(join(directory,'clipboard-before.json')).catch(()=>undefined);
  const clipboardCaptures=await read(join(directory,'clipboard-captures.json')).catch(()=>[]);
  const trials=cohortRows(c,receipt,trace,clipboard,clipboardCaptures).map(({index,trial})=>({index,...trial}));
  const unchanged=(await Promise.all(c.artifacts.map(async a=>hash(await readFile(a.path))===a.sha256))).every(Boolean);
  const report={caseId:c.caseId,phase:c.phase,batch:c.batch,side,expected:c.count,returned:trials.length,inputsUnchanged:unchanged,counts:Object.fromEntries(['pass','fail','invalid_experiment','historical_only'].map(k=>[k,trials.filter(t=>t.outcome===k).length])),capture,trials};
  await write(join(directory,'report.json'),report);console.log(JSON.stringify({...report,trials:undefined}));
  if(cases[c.caseId].lab==='rich'){await command('cleanupNewerClipboardWriter');const restored=await command('clipboardFingerprint');await write(join(directory,'clipboard-after.json'),restored.clipboardFingerprint);}
  for(const name of ['receipt.json','trace.json','capture.json','report.json','before.json'])await chmod(join(directory,name),0o400);
 }else throw new Error('Use create/capture/candidate/finish');
}

#!/usr/bin/env node
// Opt-in one-shot discovery trials; these do not satisfy10/30 acceptance gates.
import {Client} from '@modelcontextprotocol/sdk/client/index.js';
import {StdioClientTransport} from '@modelcontextprotocol/sdk/client/stdio.js';
import {readFile,writeFile,mkdir,chmod,open,unlink,readdir} from 'node:fs/promises';
import {createHash,randomUUID} from 'node:crypto';
import {execFileSync} from 'node:child_process';
import {join,resolve} from 'node:path';
const root=resolve('.'),arg=name=>{const i=process.argv.indexOf(name);return i<0?undefined:process.argv[i+1];};
const mode=arg('--mode'),directory=arg('--directory'),side=arg('--side'),variant=arg('--variant');
const variants=['reordered_retained','removed_replaced_at_position','same_attributes_new_identity','ambiguous_candidates','value_only_change','moved_retained','order_only_retained','reinsert_retained'];
const oracle=join(root,'research/evidence/refetch-pilot-fixture');
const read=async p=>JSON.parse(await readFile(p,'utf8'));
const write=(p,v)=>writeFile(p,JSON.stringify(v,null,2)+'\n');
const delay=ms=>new Promise(resolve=>setTimeout(resolve,ms));
async function command(action,extra={}){
 const id=randomUUID();await write(join(oracle,'command.json'),{id,action,...extra});
 for(let i=0;i<100;i++){const s=await read(join(oracle,'state.json'));if(s.lastCommand===id)return s;await delay(30);}
 throw new Error('Fixture mailbox not acknowledged');
}
function trialPath(){if(!['reference','candidate'].includes(side)||!variants.includes(variant))throw new Error('Exact side/variant required');return join(directory,side,variant);}
async function prepare(){
 const path=trialPath();await mkdir(path,{recursive:true});
 if(await readFile(join(path,'before.json')).then(()=>true,()=>false))throw new Error('Trial exists; no replay/overwrite');
 await command('resetRefetch');await command('showRefetch');const before=await command('snapshot');
 if(!before.active||!before.refetch?.key||before.refetch.mutation!=='reset'||before.refetch.actions.length)throw new Error('Fixture precondition unavailable');
 await write(join(path,'before.json'),before);return path;
}
async function mutate(){const s=await command('mutateRefetch',{variant});if(s.refetchCommandStatus!=='mutated')throw new Error('Mutation refused');await write(join(trialPath(),'perturbed.json'),s);}
async function finish(receipt){
 const path=trialPath(),before=await read(join(path,'before.json')),perturbed=await read(join(path,'perturbed.json'));
 const after=await command('snapshot');await delay(250);const later=await command('snapshot');await delay(750);const final=await command('snapshot');
 await write(join(path,'after.json'),after);await write(join(path,'later.json'),later);await write(join(path,'final.json'),final);
 await write(join(path,'action-receipt.json'),receipt);
 const labels=receipt.content?.filter(b=>b.type==='text').flatMap(b=>b.text.split('\n')).filter(x=>x.startsWith('CUA_REFETCH '))??[];
 if(labels.length!==1)throw new Error('Exact action sample unavailable; do not infer success');
 const sample=JSON.parse(labels[0].slice('CUA_REFETCH '.length));
 const changes=Object.entries(final.refetch.actionCounts).filter(([id,count])=>count>(perturbed.refetch.actionCounts[id]??0)).map(([instance,count])=>({instance,count:count-(perturbed.refetch.actionCounts[instance]??0),wasOriginal:instance===before.refetch.originalInstance,control:perturbed.refetch.controls.find(c=>c.instance===instance)??null}));
 const healthy=[perturbed,after,later,final].every(s=>s.pid===before.pid&&s.refetch.generation===before.refetch.generation&&s.refetch.actionsDropped===0);
 const report={side,variant,sample,healthy,changes,fieldBefore:before.refetch.fieldValue,fieldAfter:final.refetch.fieldValue,
  laterEffects:JSON.stringify(after.refetch.actionCounts)!==JSON.stringify(final.refetch.actionCounts),
  classification:healthy?'pilot_observation':'invalid_experiment',
  limitations:['One trial per side/variant; no acceptance gate.','Error text/request completion is not proof of delivery; target-side counters report observed effects.','One-second post-return window does not establish indefinite settlement.','Reference rematching may intentionally accept recreated objects; pilot records actual recipient without declaring parity.']};
 await write(join(path,'report.json'),report);process.stdout.write(JSON.stringify(report)+'\n');
 for(const name of ['before.json','perturbed.json','after.json','later.json','final.json','action-receipt.json','report.json'])await chmod(join(path,name),0o400);
}
// One owner across separate coordinator processes. A live capture must finish
// before another process can reset or perturb the same fixture.
const lockPath=join(oracle,'coordinator.lock');let lock;
try{
if(mode!=='create'){lock=await open(lockPath,'wx');await lock.writeFile(JSON.stringify({pid:process.pid,mode,side,variant}));}
if(mode==='create'){
 const out=join(root,'research/evidence/refetch-pilot',new Date().toISOString().replaceAll(':','-')+'-'+randomUUID());await mkdir(out,{recursive:true});
 const setup=`let refetchApp=await cua.getApp(${JSON.stringify(join(root,'build/Companion Native Fixture.app'))});let refetchState=await refetchApp.getAXState({emit:false,disableDiffing:true});let refetchLine=refetchState.split("\\n").filter(line=>line.includes("fixture.refetch.target"));if(refetchLine.length!==1)throw new Error("Need one original target");let refetchMatch=/^\\s*(?:-\\s*)?(?:\\[(\\d+)\\]|(\\d+))\\s/.exec(refetchLine[0]);if(!refetchMatch)throw new Error("Unrecognized target index");let refetchIndex=Number(refetchMatch[1]??refetchMatch[2]);nodeRepl.write("REFETCH_BOUND "+refetchIndex);`;
 const operation='let refetchStart=performance.now();let refetchError=null;try{await refetchApp.click(refetchIndex);}catch(error){refetchError=String(error.message??error);}nodeRepl.write("CUA_REFETCH "+JSON.stringify({error:refetchError,elapsedMs:performance.now()-refetchStart}));';
 await writeFile(join(out,'setup.js'),setup);await writeFile(join(out,'operation.js'),operation);
 for(const variant of variants){
  await writeFile(join(out,variant+'-setup.js'),variant==='value_only_change'?setup.replace('fixture.refetch.target','fixture.refetch.field'):setup);
  await writeFile(join(out,variant+'-operation.js'),variant==='value_only_change'?operation.replace('refetchApp.click(refetchIndex)','refetchApp.setValue(refetchIndex,"Refetch action value")'):operation);
 }
 const config=await read(join(root,'build/fixture-runtime.json'));const artifacts=[];
 async function compiledFiles(directory){const out=[];for(const entry of await readdir(directory,{withFileTypes:true})){const path=join(directory,entry.name);if(entry.isDirectory())out.push(...await compiledFiles(path));else if(entry.isFile()&&entry.name.endsWith('.js'))out.push(path);}return out;}
 const frozenPaths=[join(root,'tests/NativeFixture.swift'),join(root,'build/Companion Native Fixture.app/Contents/MacOS/fixture'),config.binaryPath,join(root,'scripts/refetch-pilot.mjs'),join(root,'build/native/manifest.json'),join(root,'patches/native-identity.patch'),join(root,'patches/opensky-launch-env.patch'),join(root,'sources.lock.json'),...await compiledFiles(join(root,'dist')),...await compiledFiles(join(root,'vendor/opensky/dist'))];
 for(const [i,path] of [...new Set(frozenPaths)].sort().entries()){
  const bytes=await readFile(path),sha256=createHash('sha256').update(bytes).digest('hex');await writeFile(join(out,'artifact-'+i),bytes);await chmod(join(out,'artifact-'+i),0o400);artifacts.push({path,sha256});
 }
 await write(join(out,'context.json'),{scope:'One-shot stale-index discovery pilot',variants,artifacts,reference:await read(join(root,'research/reference-baseline.json')),no_stage_pass:true});
 await write(join(root,'research/evidence/refetch-pilot-current.json'),{directory:out});process.stdout.write(JSON.stringify({directory:out,setup,operation})+'\n');
}else if(mode==='prepare'){await prepare();}
else if(mode==='mutate'){await mutate();}
else if(mode==='finish-reference'){
 const path=trialPath();const python='import importlib.util,json,sys;from pathlib import Path;spec=importlib.util.spec_from_file_location("artifacts",sys.argv[1]);m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m);r=m.export_reference(sys.argv[2],sys.argv[3],Path(sys.argv[4]).read_text(),sys.argv[5]);print(json.dumps(r))';
 const receipt=JSON.parse(execFileSync('python3',['-c',python,join(root,'scripts/observation_artifacts.py'),arg('--rollout'),arg('--call-id'),join(directory,variant+'-operation.js'),path],{encoding:'utf8'}));await finish(receipt);
}else if(mode==='candidate'){
 const config=await read(join(root,'build/fixture-runtime.json'));
 const transport=new StdioClientTransport({command:process.execPath,args:[join(root,'dist/server.js')],cwd:root,env:{PATH:process.env.PATH,HOME:process.env.HOME,COMPANION_CUA_BINARY:config.binaryPath,COMPANION_CUA_APP:config.appPath,COMPANION_CUA_HOME:config.homeDir,COMPANION_CUA_SOCKET:config.socket},stderr:'pipe'});
 const client=new Client({name:'refetch-discovery-pilot',version:'0.1'},{capabilities:{}});
 try{await client.connect(transport);const path=await prepare();const setup=await client.callTool({name:'js',arguments:{code:await readFile(join(directory,variant+'-setup.js'),'utf8')}});await write(join(path,'setup-receipt.json'),setup);if(setup.isError)throw new Error('Setup refused; no mutation/replay');await mutate();await finish(await client.callTool({name:'js',arguments:{code:await readFile(join(directory,variant+'-operation.js'),'utf8')}}));}
 finally{await client.close();}
}else throw new Error('Choose create/prepare/mutate/finish-reference/candidate');
}finally{if(lock){await lock.close();await unlink(lockPath);}}

#!/usr/bin/env node
// Opt-in inclusive timing at existing runtime/provider/CLI seams; no implementation patch.
import {Runtime} from '../dist/runtime.js';
import {OpenSkyProvider} from '../dist/provider.js';
import {CuaDriverClient} from 'opensky-cua';
import {performance} from 'node:perf_hooks';
import {readFile,writeFile,mkdir,copyFile,chmod} from 'node:fs/promises';
import {randomUUID,createHash} from 'node:crypto';
import {dirname,join} from 'node:path';
import {fileURLToPath} from 'node:url';
if(!process.argv.includes('--run'))throw new Error('--run required for the authorized disposable fixture');
const root=dirname(dirname(fileURLToPath(import.meta.url)));
const config=JSON.parse(await readFile(join(root,'build/fixture-runtime.json'),'utf8'));
const cohort=JSON.parse(await readFile(join(root,'research/evidence/native-observation-current.json'),'utf8'));
const before=JSON.parse(await readFile(join(root,'research/evidence/native-fixture/state.json'),'utf8'));
if(!before.active||!before.windows[0].key)throw new Error('Fixture A must be foreground');
const fixtureBrackets=process.argv.includes('--fixture-brackets');
async function fixtureCommand(action){
 const id=randomUUID();await writeFile(join(root,'research/evidence/native-fixture/command.json'),JSON.stringify({id,action,window:0}));
 for(let i=0;i<100;i++){const state=JSON.parse(await readFile(join(root,'research/evidence/native-fixture/state.json'),'utf8'));if(state.lastCommand===id)return state;await new Promise(resolve=>setTimeout(resolve,30));}
 throw new Error('Fixture command not acknowledged');
}
const native=new CuaDriverClient({binaryPath:config.binaryPath,appPath:config.appPath,socket:config.socket,env:{...process.env,CUA_HOME:config.homeDir},autoStart:false,autoInstall:false,timeoutMs:null,allowExistingBrowserProfiles:false});
const dispatches=[],providers=[],observations=[];let operation='setup';
const driver=new Proxy(native,{get(target,key){
 if(key==='call')return async(tool,args={})=>{const start=performance.now();try{return await target.call(tool,args);}finally{dispatches.push({operation,tool,ms:performance.now()-start});}};
 const value=Reflect.get(target,key,target);return typeof value==='function'?value.bind(target):value;
}});
const provider=new OpenSkyProvider(config,driver);
const runtime=new Runtime({async call(...args){const start=performance.now();const result=await provider.call(...args);providers.push({operation,ms:performance.now()-start});return result;},revoke:()=>provider.revoke(),close:()=>provider.close()});
let error;
try{
 const setup=await runtime.execute(await readFile(join(cohort.directory,'setup.js'),'utf8'));
 if(setup.isError)throw new Error(setup.content.filter(b=>b.type==='text').map(b=>b.text).join('\n'));
 for(let i=0;i<3;i++){
  if(fixtureBrackets){await fixtureCommand('focus');await fixtureCommand('observeMouse');await fixtureCommand('snapshot');}
  operation='observation-'+i;const start=performance.now();
  const result=await runtime.execute(await readFile(join(cohort.directory,'operation.js'),'utf8'));
  const totalMs=performance.now()-start;
  if(result.isError)throw new Error('Runtime observation failed');
  const sample=result.content.filter(b=>b.type==='text').flatMap(b=>b.text.split('\n')).find(s=>s.startsWith('CUA_OBSERVATION '));
  if(!sample)throw new Error('Missing evaluator sample');
  const value=JSON.parse(sample.slice('CUA_OBSERVATION '.length));
  observations.push({operation,totalMs,evaluatorMs:value.elapsedMs,clock:value.clock});
  if(fixtureBrackets)await fixtureCommand('snapshot');
 }
}catch(e){error=String(e);process.exitCode=1;}
finally{
 operation='cleanup';try{await runtime.close();}catch(e){error=String(e);process.exitCode=1;}
 const after=JSON.parse(await readFile(join(root,'research/evidence/native-fixture/state.json'),'utf8'));
 const directory=join(root,'research/evidence/native-observation-runtime-profile',new Date().toISOString().replaceAll(':','-')+'-'+randomUUID());await mkdir(directory,{recursive:true});
 const source=await readFile(fileURLToPath(import.meta.url));
 const report={clock:'monotonic',fixtureBrackets,observations,providers,dispatches,before,after,error,candidate_id:cohort.candidate_id,producer_sha256:createHash('sha256').update(source).digest('hex'),limitations:['Instrumented existing seams add overhead; no product source changed.','Runtime profile excludes MCP/model latency; evaluator scope is identical to the cohort.','No independent image oracle in this timing-only diagnostic; not compatibility evidence.']};
 await copyFile(fileURLToPath(import.meta.url),join(directory,'producer.mjs'));await writeFile(join(directory,'report.json'),JSON.stringify(report,null,2)+'\n');
 for(const name of ['producer.mjs','report.json'])await chmod(join(directory,name),0o400);
 process.stdout.write(JSON.stringify({directory,observations,providers,dispatches,error})+'\n');
}

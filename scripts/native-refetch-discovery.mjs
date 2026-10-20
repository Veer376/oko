#!/usr/bin/env node
// Controlled stale-index discovery. Each attempt is retained; input is never retried.
import assert from 'node:assert/strict';
import {readFile,writeFile,mkdir,rename,copyFile} from 'node:fs/promises';
import {execFileSync} from 'node:child_process';
import {randomUUID,createHash} from 'node:crypto';
import {join,dirname} from 'node:path';
import {fileURLToPath} from 'node:url';
import {Client} from '@modelcontextprotocol/sdk/client/index.js';
import {StdioClientTransport} from '@modelcontextprotocol/sdk/client/stdio.js';
import {CuaDriverClient} from 'opensky-cua';
import {exactIndex} from './lib/native-cohort.mjs';
import {checkRefetchTrial} from './lib/refetch-trial.mjs';
const root=dirname(dirname(fileURLToPath(import.meta.url))),mode=process.argv[2];
const arg=n=>{const i=process.argv.indexOf(n);return i<0?undefined:process.argv[i+1];};
const variants=['reordered_retained','removed_replaced_at_position','same_attributes_new_identity','ambiguous_candidates','value_only_change','moved_retained','order_only_retained','reinsert_retained'];
const read=async p=>JSON.parse(await readFile(p,'utf8')),save=async(p,v)=>writeFile(p,JSON.stringify(v,null,2)+'\n'),pause=ms=>new Promise(r=>setTimeout(r,ms));
const c=await read(join(root,'build/native-milestone-current.json')),config=await read(join(root,'build/fixture-runtime.json'));
assert.equal((await read(join(root,'build/native-comparison.lock/owner.json'))).runID,c.runID);
const owned=await read(join(c.directory,'owned-processes.json'));
assert.equal(execFileSync('ps',['-p',String(owned.helperPid),'-o','comm='],{encoding:'utf8'}).trim(),config.binaryPath);
const driver=new CuaDriverClient({...config,env:{...process.env,CUA_HOME:config.homeDir},autoStart:false,autoInstall:false,timeoutMs:null});
const pointer=join(root,'build/native-refetch-current.json');
async function command(action,extra={}){const id=randomUUID(),tmp=join(c.oracle,'refetch-'+id+'.tmp');await save(tmp,{id,action,...extra});await rename(tmp,join(c.oracle,'command.json'));for(let i=0;i<200;i++){const s=await read(join(c.oracle,'state.json'));if(s.lastCommand===id)return s;await pause(20);}throw new Error('Fixture command did not acknowledge '+action);}
async function guard(s){
 assert.equal(s.pid,owned.fixturePid);assert.ok(s.active&&s.refetch.key&&s.refetch.visible);
 const r=await driver.call('list_windows',{pid:s.pid}),w=r.structured.windows.filter(w=>w.window_id===s.refetch.windowId);assert.equal(w.length,1);assert.ok(w[0].is_on_screen&&w[0].on_current_space&&w[0].layer===0&&r.structured.focused_window_id===s.refetch.windowId&&Math.abs(w[0].bounds.width-520)<=2&&w[0].bounds.height>=280&&w[0].bounds.height<=320,'Full-sized exact refetch lab required');return r.structured;
}
async function prepare(side,variant){
 const previous=await read(pointer).catch(()=>undefined);
 if(previous){const ctx=await read(join(previous.out,'context.json'));if(ctx.runID===c.runID){const report=await read(join(previous.out,'report.json')).catch(()=>undefined);assert.ok(report,'Previous trial is unfinished; do not reset its independent oracle');assert.ok(!report.unsafe&&!report.afterActionError&&report.matchesReference!==false,'Previous trial had unsafe, uncertain or mismatched input; halt discovery');}}
 assert.ok(['reference','candidate'].includes(side)&&variants.includes(variant));await command('showRefetch');await command('resetRefetch');const before=await command('snapshot');const catalogue=await guard(before);
 assert.equal(before.refetch.mutation,'reset');assert.equal(before.refetch.actions.length,0);
 const out=join(c.directory,'refetch-'+side+'-'+variant+'-'+randomUUID());await mkdir(out);await save(join(out,'before.json'),before);await save(join(out,'desktop-precondition.json'),catalogue);
 const setup=`var refetchApp=await cua.getApp(${JSON.stringify(c.fixture)});var refetchState=await refetchApp.getAXState({emit:false,disableDiffing:true});var refetchIndex=(${exactIndex.toString()})(refetchState,"fixture.refetch.target");nodeRepl.write("CUA_REFETCH_BOUND "+JSON.stringify({variant:${JSON.stringify(variant)},capturedAt:Date.now(),index:refetchIndex,state:refetchState}));`;
 const operation=`var refetchStarted=performance.now(),refetchWall=Date.now(),refetchError=null;try{await refetchApp.click(refetchIndex);}catch(e){refetchError=String(e.message??e).slice(0,512);}var refetchElapsed=performance.now()-refetchStarted,refetchActionWallEnd=Date.now();var refetchAfter=await refetchApp.getAXState({emit:false,disableDiffing:true});nodeRepl.write("CUA_REFETCH_PROBE "+JSON.stringify({variant:${JSON.stringify(variant)},wallStart:refetchWall,actionWallEnd:refetchActionWallEnd,wallEnd:Date.now(),elapsedMs:refetchElapsed,error:refetchError,state:refetchAfter}));`;
 await writeFile(join(out,'setup.js'),setup);await writeFile(join(out,'operation.js'),operation);await copyFile(fileURLToPath(import.meta.url),join(out,'runner.mjs'));
 const hash=async p=>createHash('sha256').update(await readFile(p)).digest('hex');
 const context={...c,out,side,variant,preparedAt:Date.now(),helperSha256:await hash(config.binaryPath),fixtureSha256:await hash(join(c.fixture,'Contents/MacOS/fixture')),scriptSha256:await hash(fileURLToPath(import.meta.url)),setupSha256:createHash('sha256').update(setup).digest('hex'),operationSha256:createHash('sha256').update(operation).digest('hex')};assert.equal(context.helperSha256,c.helper_sha256);assert.equal(context.fixtureSha256,c.fixture_sha256);await save(join(out,'context.json'),context);await save(pointer,{out});return {out,setup,operation};
}
async function mutate(out){const ctx=await read(join(out,'context.json'));assert.equal(ctx.runID,c.runID);const s=await command('snapshot');await guard(s);assert.equal(s.refetch.originalInstance,(await read(join(out,'before.json'))).refetch.originalInstance);assert.equal(s.refetch.mutation,'reset');const state=await command('mutateRefetch',{variant:ctx.variant});assert.equal(state.refetchCommandStatus,'mutated');await save(join(out,'perturbed.json'),state);}
async function captureAfter(out){
 const existing=await read(join(out,'late.json')).catch(()=>undefined);if(existing)return;
 const after=await command('snapshot');await save(join(out,'after.json'),after);await pause(1000);await save(join(out,'late.json'),await command('snapshot'));
}
async function finish(out,receipt){
 // Retain a delivered operation's receipt even if oracle capture or validation
 // fails. An unfinished report blocks the next reset; input is never replayed.
 await save(join(out,'receipt.json'),receipt);
 const ctx=await read(join(out,'context.json'));assert.equal(ctx.runID,c.runID);
 await captureAfter(out);const after=await read(join(out,'after.json')),late=await read(join(out,'late.json'));
 const before=await read(join(out,'before.json')),perturbed=await read(join(out,'perturbed.json'));
 const blocks=receipt.content.filter(x=>x.type==='text').flatMap(x=>x.text.split('\n')).filter(x=>x.startsWith('CUA_REFETCH_PROBE '));assert.equal(blocks.length,1);const sample=JSON.parse(blocks[0].slice('CUA_REFETCH_PROBE '.length));assert.equal(sample.variant,ctx.variant);
 const checked=checkRefetchTrial({variant:ctx.variant,before,perturbed,after,late,sample});
 const {classification,delta,unsafe}=checked;
 const report={side:ctx.side,variant:ctx.variant,...checked,error:sample.error,elapsedMs:sample.elapsedMs,afterActionError:delta.length>0&&sample.error!==null,unsafe,candidateOnly:ctx.side==='candidate',pairedAcceptance:false,limits:['One controlled AppKit lab; logical replacement behavior requires reference comparison.','No full ten/thirty trial gate; latency is discovery only.']};await save(join(out,'receipt.json'),receipt);await save(join(out,'report.json'),report);assert.ok(!unsafe,'Wrong/multiple-target mutation; retain and halt');assert.ok(checked.matchesReference,'Reference behavior mismatch; retain and halt');return report;
}
if(mode==='prepare'){console.log(JSON.stringify(await prepare('reference',arg('--variant'))));}
else if(mode==='mutate'){const {out}=await read(pointer);await mutate(out);console.log('Mutation acknowledged; original binding deliberately remains stale');}
else if(mode==='finish'){
 const {out}=await read(pointer),rollout=arg('--rollout')??(await read(join(root,'build/native-reference-source.json'))).rollout;await captureAfter(out);
 const py=`import sys,json,importlib.util;from pathlib import Path\nspec=importlib.util.spec_from_file_location('finish',sys.argv[1]);m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)\nspec=importlib.util.spec_from_file_location('artifact',sys.argv[2]);a=importlib.util.module_from_spec(spec);spec.loader.exec_module(a)\np=Path(sys.argv[3]);r=Path(sys.argv[4]);rows=[json.loads(l) for l in r.read_text().splitlines()];ctx=json.loads((p/'context.json').read_text());chosen=m.select_records(rows,(p/'operation.js').read_text().strip(),(p/'setup.js').read_text().strip(),ctx['preparedAt']);assert chosen,'Need exact completed setup and operation; no replay';print(json.dumps(a.export_reference(r,chosen[0],(p/'operation.js').read_text(),p)))`;
 const receipt=JSON.parse(execFileSync('python3',['-c',py,join(root,'scripts/finish-native-reference.py'),join(root,'scripts/observation_artifacts.py'),out,rollout],{encoding:'utf8',maxBuffer:8*1024*1024}));console.log(JSON.stringify(await finish(out,receipt)));
}else if(mode==='candidate'){
 const count=Number(arg('--count')??1);assert.ok([1,10,30].includes(count),'Explicit one/ten/thirty trials required');
 const variantsToRun=arg('--variant')?[arg('--variant')]:variants;
 for(let iteration=0;iteration<count;iteration++)for(const variant of variantsToRun){
  const {out,setup,operation}=await prepare('candidate',variant);
  const serverArgs=process.argv.includes('--profile-rpc')?[join(root,'scripts/profile-native-click.mjs'),'--server','--native-log',join(out,'native-rpcs.jsonl'),...(process.argv.includes('--daemon-native')?['--daemon-native']:[])]:[join(root,'dist/server.js')];
  assert.ok(!process.argv.includes('--daemon-native')||process.argv.includes('--profile-rpc'),'Daemon trial requires profiled explicit transport');
  await save(join(out,'transport.json'),{command:process.execPath,args:serverArgs,profiled:process.argv.includes('--profile-rpc')});
  const transport=new StdioClientTransport({command:process.execPath,args:serverArgs,cwd:root,env:{PATH:process.env.PATH,HOME:process.env.HOME,COMPANION_CUA_BINARY:config.binaryPath,COMPANION_CUA_APP:config.appPath,COMPANION_CUA_HOME:config.homeDir,COMPANION_CUA_SOCKET:config.socket},stderr:'pipe'});const client=new Client({name:'refetch-discovery',version:'1'},{capabilities:{}});
  try{await client.connect(transport);const bind=await client.callTool({name:'js',arguments:{code:setup}});await save(join(out,'setup-receipt.json'),bind);assert.ok(!bind.isError);await mutate(out);const receipt=await client.callTool({name:'js',arguments:{code:operation}});console.log(JSON.stringify({out,...await finish(out,receipt)}));}finally{await client.close();}
 }
}else throw new Error('Use prepare --variant, mutate, finish or candidate');

#!/usr/bin/env node
// Read-only transport comparison on an already owned fixture/helper lifetime.
import assert from 'node:assert/strict';
import {readFile,writeFile,mkdir,copyFile} from 'node:fs/promises';
import {execFileSync} from 'node:child_process';
import {createHash,randomUUID} from 'node:crypto';
import {join,dirname} from 'node:path';
import {fileURLToPath} from 'node:url';
import {CuaDriverClient,StdioMcpDriverClient} from 'opensky-cua';
assert.ok(process.argv.includes('--run'),'Explicit --run required');
const root=dirname(dirname(fileURLToPath(import.meta.url)));
const read=async p=>JSON.parse(await readFile(p,'utf8'));
const save=(p,v)=>writeFile(p,JSON.stringify(v,null,2)+'\n');
const context=await read(join(root,'build/native-milestone-current.json'));
assert.equal((await read(join(root,'build/native-comparison.lock/owner.json'))).runID,context.runID);
const owned=await read(join(context.directory,'owned-processes.json')),config=await read(join(root,'build/fixture-runtime.json'));
assert.equal(execFileSync('ps',['-p',String(owned.helperPid),'-o','comm='],{encoding:'utf8'}).trim(),config.binaryPath);
const hash=async p=>createHash('sha256').update(await readFile(p)).digest('hex');
assert.equal(await hash(config.binaryPath),context.helper_sha256);
const out=join(context.directory,'transport-profile-'+randomUUID());await mkdir(out);
await copyFile(fileURLToPath(import.meta.url),join(out,'runner.mjs'));await save(join(out,'context.json'),context);
const options={...config,env:{...process.env,CUA_HOME:config.homeDir},autoStart:false,autoInstall:false,timeoutMs:5000};
const clients={cli:new CuaDriverClient(options),persistent:new StdioMcpDriverClient(options)};
const samples=[];let failure,closure;
try{
 const before=await read(join(context.oracle,'state.json'));assert.equal(before.pid,owned.fixturePid);
 const expected=before.refetch.windowId;
 for(let iteration=-1;iteration<30;iteration++){
  // Alternate order to avoid assigning a single consistent temporal advantage.
  const order=iteration%2===0?['persistent','cli']:['cli','persistent'];
  for(const transport of order){
   const started=performance.now();const result=await clients[transport].call('list_windows',{pid:owned.fixturePid});
   const elapsedMs=performance.now()-started;
   assert.ok(result.structured.windows.some(w=>w.window_id===expected),'Exact fixture window missing');
   const row={iteration,transport,elapsedMs,initialization:iteration===-1};samples.push(row);
   await save(join(out,'samples.json'),samples);
  }
 }
 const after=await read(join(context.oracle,'state.json'));await save(join(out,'before.json'),before);await save(join(out,'after.json'),after);
 assert.equal(after.pid,before.pid);assert.deepEqual(after.refetch.actionCounts,before.refetch.actionCounts);
 assert.deepEqual(after.windows.map(w=>[w.windowId,w.text,w.clicks]),before.windows.map(w=>[w.windowId,w.text,w.clicks]));
 assert.equal(await hash(config.binaryPath),context.helper_sha256);
}catch(error){failure=String(error.stack??error);process.exitCode=1;}
finally{
 try{closure=await clients.persistent.closeTransport();assert.equal(closure.verified,true);}catch(error){failure??=String(error.stack??error);process.exitCode=1;}
 const percentile=(values,q)=>[...values].sort((a,b)=>a-b)[Math.ceil(values.length*q)-1];
 const distributions=Object.fromEntries(['cli','persistent'].map(transport=>{
  const values=samples.filter(s=>s.transport===transport&&!s.initialization).map(s=>s.elapsedMs);
  return [transport,{count:values.length,medianMs:percentile(values,.5),p95Ms:percentile(values,.95),initialCallMs:samples.find(s=>s.transport===transport&&s.initialization)?.elapsedMs}];
 }));
 const summary={status:failure?'failed_profile':'read_only_profile_complete',context,samples,distributions,closure,...(failure?{failure}:{}),
  limits:['Read-only list_windows comparison on our helper, not reference parity or input acceptance.',
   'No production transport changed. Persistent transport serializes requests: independent Stop and exact session ownership require separate acceptance before adoption.',
   'Initialization is retained separately; thirty subsequent samples per transport share one helper lifetime.']};
 await save(join(out,'report.json'),summary);await save(join(root,'research/native-transport-profile.json'),{evidence:join(out,'report.json'),...summary});
 console.log(JSON.stringify({out,status:summary.status,distributions,failure,closure},null,2));
}

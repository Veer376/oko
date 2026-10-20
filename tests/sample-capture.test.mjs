import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,writeFile,rm} from 'node:fs/promises';
import {join} from 'node:path';
import {tmpdir} from 'node:os';
import {startSampleCapture} from '../scripts/lib/sample-capture.mjs';

test('readiness precedes completion and remains fixed after later progress', {timeout:5000},async()=>{
 const dir=await mkdtemp(join(tmpdir(),'sample-capture-'));let capture;
 try{
  const file=join(dir,'release');
  const code=`const fs=require('node:fs');process.stdout.write('Sampling process ready\\n');const timer=setInterval(()=>{if(fs.existsSync(process.argv[1])){clearInterval(timer);process.stdout.write('Sampling process completed\\n');}},5);`;
  capture=await startSampleCapture(process.execPath,['-e',code,file],{timeoutMs:2000});
  const first=capture.readyAt;let complete=false;void capture.completed.then(()=>complete=true);
  await new Promise(resolve=>setImmediate(resolve));assert.equal(complete,false,'child awaits independent release after admission');
  await new Promise(resolve=>setTimeout(resolve,20));
  await writeFile(file,'release');const result=await capture.completed;
  assert.equal(result.code,0);assert.equal(result.readyAt,first);assert.ok(result.finishedAt>=first);assert.match(result.output,/completed/);
 }finally{await rm(dir,{recursive:true,force:true});if(capture)await capture.completed;}
});
test('exit before readiness refuses without admitting an operation',async()=>{
 await assert.rejects(startSampleCapture(process.execPath,['-e',`process.stderr.write('unavailable');process.exitCode=2;`]),/unavailable before input/);
});
test('oversized pre-admission output is bounded and rejected',async()=>{
 await assert.rejects(startSampleCapture(process.execPath,['-e',`process.stdout.write('x'.repeat(1000));setInterval(()=>{},100);`],{maxOutput:32}),/exceeded bound/);
});
test('deadline after admission retires the owned child and retains the first timestamp',{timeout:5000},async()=>{
 const capture=await startSampleCapture(process.execPath,['-e',`process.stdout.write('Sampling process ready\\n');setInterval(()=>{},100);`],{timeoutMs:500});
 const result=await capture.completed;
 assert.equal(result.captureFailure,'deadline');assert.equal(result.signal,'SIGTERM');assert.equal(result.readyAt,capture.readyAt);
});

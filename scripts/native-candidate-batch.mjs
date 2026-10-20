#!/usr/bin/env node
// One coordinator, sequential candidate UI only. A failed attempt is retained;
// no input is retried and no later cohort is dispatched after failure.
import {spawn} from 'node:child_process';
import {readFile,writeFile} from 'node:fs/promises';
import {join,dirname} from 'node:path';
import {fileURLToPath} from 'node:url';
const root=dirname(dirname(fileURLToPath(import.meta.url)));
const manifest=process.argv[2];if(!manifest)throw new Error('Explicit immutable cohort list required');
const entries=JSON.parse(await readFile(manifest,'utf8'));const reports=[];
function command(args){return new Promise((resolve,reject)=>{const child=spawn(process.execPath,args,{cwd:root,stdio:['ignore','pipe','pipe']});let out='',err='';child.stdout.on('data',b=>out+=b);child.stderr.on('data',b=>err+=b);child.on('error',reject);child.on('exit',code=>code===0?resolve({out,err}):reject(Object.assign(new Error('Candidate stage failed; no replay: '+err),{out,err,code})));});}
async function capture(cohort){const child=spawn(process.execPath,['scripts/native-cohort.mjs','capture','--side','candidate','--cohort',cohort],{cwd:root,stdio:['ignore','pipe','pipe']});let out='',err='';await new Promise((resolve,reject)=>{const deadline=setTimeout(()=>reject(new Error('Capture did not acknowledge readiness')),15000);child.stdout.on('data',b=>{out+=b;if(out.includes('Capture ready')){clearTimeout(deadline);resolve();}});child.stderr.on('data',b=>err+=b);child.on('error',e=>{clearTimeout(deadline);reject(e);});child.on('exit',code=>{clearTimeout(deadline);if(!out.includes('Capture ready'))reject(new Error('Capture failed: '+code+' '+err));});});return child;}
for(const cohort of entries){
 let observer;
 try{
  const pre=JSON.parse(await readFile(join(cohort,'reference/report.json'),'utf8'));
  if(pre.returned!==pre.expected||pre.capture.timedOut||pre.capture.readErrors)throw new Error('Incomplete reference capture; no candidate input dispatched');
  observer=await capture(cohort);
  const input=await command(['scripts/native-cohort.mjs','candidate','--cohort',cohort]);
  const finish=await command(['scripts/native-cohort.mjs','finish','--side','candidate','--cohort',cohort]);
  const summary=await command(['scripts/native-cohort-summary.mjs','--cohort',cohort]);
  reports.push({cohort,status:'completed',input,finish,summary:JSON.parse(summary.out)});
  process.stdout.write(JSON.stringify({cohort,status:'completed',results:reports.at(-1).summary.results.map(r=>({status:r.status,pairs:r.paired_trials}))})+'\n');
 }catch(error){reports.push({cohort,status:'failed',error:String(error),out:error.out,err:error.err});process.exitCode=1;break;}
 finally{
  // End only this recorder; runtime/session cleanup is owned by candidate().
  if(observer&&observer.exitCode===null){await writeFile(join(cohort,'candidate/stop'),'');await new Promise(resolve=>{if(observer.exitCode!==null)return resolve();const timer=setTimeout(()=>{observer.kill('SIGTERM');resolve();},3000);observer.once('exit',()=>{clearTimeout(timer);resolve();});});}
 }
 await writeFile(manifest+'.report.json',JSON.stringify(reports,null,2)+'\n');
}
await writeFile(manifest+'.report.json',JSON.stringify(reports,null,2)+'\n');

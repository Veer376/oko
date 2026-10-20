import {spawn} from 'node:child_process';

// Admission and completion are distinct. The first readiness timestamp belongs
// to this child lifetime and remains immutable as subsequent output arrives.
export async function startSampleCapture(command,args,{readyMarker='Sampling process',timeoutMs=6000,maxOutput=32768}={}) {
 const child=spawn(command,args,{stdio:['ignore','pipe','pipe']});
 const startedAt=Date.now();let readyAt,output='',captureFailure;
 let resolveReady,rejectReady;
 const ready=new Promise((resolve,reject)=>{resolveReady=resolve;rejectReady=reject;});
 const completed=new Promise((resolve,reject)=>{
  child.once('error',error=>{rejectReady(error);reject(error);});
  child.once('close',(code,signal)=>{
   const result={code,signal,startedAt,readyAt,finishedAt:Date.now(),output};
   if(readyAt===undefined)rejectReady(new Error('Sampler unavailable before input: '+output));
   resolve({...result,...(captureFailure?{captureFailure}:{})});
  });
 });
 const deadline=setTimeout(()=>{captureFailure='deadline';child.kill('SIGTERM');rejectReady(new Error('Sampler readiness deadline'));},timeoutMs);
 void completed.finally(()=>clearTimeout(deadline)).catch(()=>{});
 const append=bytes=>{
  if(captureFailure)return;
  output+=bytes.toString();
  if(output.length>maxOutput){output=output.slice(0,maxOutput);captureFailure='output_bound';child.kill('SIGTERM');rejectReady(new Error('Sampler output exceeded bound'));return;}
  if(readyAt===undefined&&output.includes(readyMarker)){readyAt=Date.now();resolveReady();}
 };
 child.stdout.on('data',append);child.stderr.on('data',append);
 try{await ready;}catch(error){await completed.catch(()=>{});throw error;}
 return {startedAt,readyAt,completed};
}

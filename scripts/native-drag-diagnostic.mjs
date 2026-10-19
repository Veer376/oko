#!/usr/bin/env node
// Opt-in controlled route comparison; no automatic retry or public API change.
import {CuaDriverClient} from 'opensky-cua';
import {OpenSkyProvider} from '../dist/provider.js';
import {readFile,writeFile,mkdir,copyFile} from 'node:fs/promises';
import {join,dirname} from 'node:path';
import {fileURLToPath} from 'node:url';
import {randomUUID} from 'node:crypto';
import assert from 'node:assert/strict';
if(!process.argv.includes('--run'))throw new Error('Use --run only for disposable gesture fixture route diagnosis');
const root=dirname(dirname(fileURLToPath(import.meta.url))),c=JSON.parse(await readFile(join(root,'build/fixture-runtime.json'),'utf8'));
const dir=join(root,'research/evidence/drag-diagnostic',new Date().toISOString().replaceAll(':','-')+'-'+randomUUID());await mkdir(dir,{recursive:true});
for(const [i,path] of [fileURLToPath(import.meta.url),c.binaryPath,join(c.appPath,'Contents/Resources/native-build.json'),join(c.appPath,'Contents/Resources/native-source.patch'),join(root,'build/Companion Native Fixture.app/Contents/MacOS/fixture'),join(root,'build/Companion Native Fixture.app/Contents/Resources/fixture-source.swift')].entries())await copyFile(path,join(dir,`${i}-${path.split('/').at(-1)}`));
const oracle=async()=>JSON.parse(await readFile(join(root,'research/evidence/native-fixture/state.json'),'utf8'));
const rows=[],results=[];let mode='background';
const raw=new CuaDriverClient({binaryPath:c.binaryPath,appPath:c.appPath,socket:c.socket,env:{...process.env,CUA_HOME:c.homeDir},autoStart:false,autoInstall:false,timeoutMs:null});
const driver={sessionOwnership:raw.sessionOwnership,status:()=>raw.status(),ensureDaemon:()=>raw.ensureDaemon(),async call(tool,args){
 const actual=tool==='drag'?{...args,delivery_mode:mode}:args;
 const r=await raw.call(tool,actual);if(tool==='drag')rows.push({tool,args:actual,result:r});return r;
}};
const p=new OpenSkyProvider(c,driver),context=()=>({operationId:randomUUID(),generation:0,signal:new AbortController().signal});let failure;
try{
 for(const action of ['showGestures','observeMouse']){
  const id=randomUUID();await writeFile(join(root,'research/evidence/native-fixture/command.json'),JSON.stringify({id,action,window:0}));
  let acknowledged=false;for(let i=0;i<100;i++){if((await oracle()).lastCommand===id){acknowledged=true;break;}await new Promise(resolve=>setTimeout(resolve,50));}
  assert.equal(acknowledged,true,'Fixture diagnostic capture must acknowledge');
 }
 const before=await oracle();assert.equal(before.gestures.key,true);assert.equal(before.gestures.held,false);
 for(const [route,from,to] of [['background',[0.25,0.88],[0.6,0.88]],['foreground',[0.3,0.78],[0.65,0.78]]]){
  mode=route;
  const s=await p.call('get_app_state',{app:'dev.macvoicecompanion.computeruse.fixture',disableDiff:true},context());assert.match(s.text,/Companion Native Fixture — Gestures/);
  const png=Buffer.from(s.screenshotBytes);await writeFile(join(dir,route+'-before.png'),png);const w=png.readUInt32BE(16),h=png.readUInt32BE(20),prior=await oracle();
  await p.call('drag',{app:s.targetHandle,from_x:w*from[0],from_y:h*from[1],to_x:w*to[0],to_y:h*to[1]},context());
  await new Promise(resolve=>setTimeout(resolve,750));const after=await oracle();
  results.push({route,diagnosticOverride:true,before:prior,after,newEvents:after.gestures.events.slice(prior.gestures.events.length),newMouseEvents:after.mouseEvents.slice(prior.mouseEvents.length)});
 }
}catch(error){failure=String(error.stack??error);process.exitCode=1;}
finally{await p.close();await writeFile(join(dir,'report.json'),JSON.stringify({results,rows,failure,limitations:['Explicit driver route override, not exposed MCP API parity','Distinct gestures; foreground comparison is not retry of the uncertain background request','One AppKit fixture and host']},null,2)+'\n');process.stdout.write(JSON.stringify({evidence:dir,failure,results:results.map(r=>({route:r.route,newEvents:r.newEvents,held:r.after.gestures.held}))})+'\n');}

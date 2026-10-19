#!/usr/bin/env node
import {globSync} from 'node:fs';
// Opt-in disposable fixture only. No helper startup, signing, TCC or user-app changes.
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js';
import { StdioServerTransport } from '@modelcontextprotocol/sdk/server/stdio.js';
import { CuaDriverClient } from 'opensky-cua';
import { OpenSkyProvider } from '../dist/provider.js';
import { createServer } from '../dist/server.js';
import { readFile, writeFile, appendFile, mkdir, copyFile, chmod } from 'node:fs/promises';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { randomUUID, createHash } from 'node:crypto';
import assert from 'node:assert/strict';
const root=dirname(dirname(fileURLToPath(import.meta.url)));
const argument=name=>{const i=process.argv.indexOf(name);return i<0?undefined:process.argv[i+1];};
const configPath=argument('--config')??join(root,'build/fixture-runtime.json');
const config=JSON.parse(await readFile(configPath,'utf8'));
const operation=argument('--operation')??'set_value';
const nativeTools={set_value:'set_value',paste:'native_paste',type_text:'type_text',select_text:'select_text',press_key:'press_key',hotkey:'hotkey',click:'click',secondary:'click',drag:'drag',scroll:'scroll',scroll_indexed:'scroll'};
if(!Object.hasOwn(nativeTools,operation))throw new Error('Unsupported Stop test operation');
const stoppedTool=nativeTools[operation];
const gestureOperation=['drag','scroll','scroll_indexed'].includes(operation);
const scrollOperation=operation.startsWith('scroll');
const reportName=({set_value:'native-stop',paste:'native-paste-stop',type_text:'native-typing-stop',select_text:'native-selection-stop',press_key:'native-key-stop',hotkey:'native-hotkey-stop',click:'native-click-stop',secondary:'native-secondary-stop',drag:'native-drag-stop',scroll:'native-scroll-stop',scroll_indexed:'native-indexed-scroll-stop'})[operation];
const pause=ms=>new Promise(resolve=>setTimeout(resolve,ms));
const clipboardContents=({changeCount,...content})=>content;
if(process.argv.includes('--server')){
 const log=argument('--native-log');if(!log)throw new Error('Expected owned native log');
 const raw=new CuaDriverClient({binaryPath:config.binaryPath,appPath:config.appPath,socket:config.socket,env:{...process.env,CUA_HOME:config.homeDir},autoStart:false,autoInstall:false,timeoutMs:null});
 const record=async entry=>appendFile(log,JSON.stringify({at:Date.now(),...entry})+'\n');
 const driver={sessionOwnership:raw.sessionOwnership,status:()=>raw.status(),ensureDaemon:()=>raw.ensureDaemon(),async call(tool,args){
  if(['paste','select_text','press_key','hotkey','click','secondary'].includes(operation)&&tool===stoppedTool){
   // Some operations perform SDK window checks first. Stall after those checks,
   // so the real native compound operation owns the delayed AX request.
   const oracleDir=join(root,'research/evidence/native-fixture'),id=randomUUID();
   // Stay below the AX preparation timeout: the target must recover and
   // reach its Stop checkpoint, rather than fail only because AX timed out.
   await writeFile(join(oracleDir,'command.json'),JSON.stringify({id,action:'block',window:0,durationMs:1500}));
   let blocked=false;
   for(let i=0;i<100;i++){
    const state=JSON.parse(await readFile(join(oracleDir,'state.json'),'utf8'));
    if(state.lastCommand===id&&state.blocked===true){blocked=true;break;}
    await pause(25);
   }
   assert.equal(blocked,true,'Fixture mutation stall must be acknowledged');
   await record({phase:'fixture_gate',tool,session:args.session,command:id});
  }
  await record({phase:'dispatch',tool,session:args.session});
  try{const result=await raw.call(tool,args);await record({phase:'result',tool,session:args.session,receipt:result.structured});return result;}
  catch(error){await record({phase:'error',tool,session:args.session,code:error.code,details:error.details,message:String(error)});throw error;}
 }};
 const provider=new OpenSkyProvider(config,driver),{server,closeRuntime}=createServer(provider);
 process.once('SIGTERM',()=>void closeRuntime().then(()=>process.exit(0),()=>process.exit(1)));
 await server.connect(new StdioServerTransport());
}else{
 if(!process.argv.includes('--run'))throw new Error('Use --run only after reviewing/building/installing the Stop-capable helper and rebuilding/relaunching the disposable fixture');
 const directory=join(root,'research/evidence',reportName,new Date().toISOString().replaceAll(':','-')+'-'+randomUUID());await mkdir(directory,{recursive:true});
 // Retain the exact tested implementation rather than only hashes of mutable
 // source/build paths. Evidence directories are unique and never reused.
 const runtimeArtifacts=[...globSync('**/*.js',{cwd:join(root,'dist')}).map(path=>join(root,'dist',path)),...globSync('**/*.js',{cwd:join(root,'vendor/opensky/dist')}).map(path=>join(root,'vendor/opensky/dist',path)),...['package-lock.json','sources.lock.json','patches/opensky-launch-env.patch','vendor/opensky/package-lock.json'].map(path=>join(root,path))];
 const artifactPaths=[...runtimeArtifacts,config.binaryPath,join(root,'build/Companion Native Fixture.app/Contents/MacOS/fixture'),join(root,'build/Companion Native Fixture.app/Contents/Resources/fixture-source.swift'),join(root,'build/Companion Native Fixture.app/Contents/Resources/fixture-build.json'),fileURLToPath(import.meta.url),join(root,'dist/provider.js'),join(root,'dist/dispatch-driver.js'),join(root,'dist/runtime.js'),join(root,'dist/server.js'),join(config.appPath,'Contents/Resources/native-build.json'),join(config.appPath,'Contents/Resources/native-source.patch'),configPath];
 const artifacts=[];await mkdir(join(directory,'artifacts'));
 for(const [index,path] of artifactPaths.entries()){
  const snapshot=join(directory,'artifacts',`${index}-${path.split('/').at(-1)}`);
  await copyFile(path,snapshot);await chmod(snapshot,0o400);
  artifacts.push({path,snapshot,sha256:createHash('sha256').update(await readFile(snapshot)).digest('hex')});
 }
 const nativeLog=join(directory,'native.ndjson');await writeFile(nativeLog,'');
 const oracleDir=join(root,'research/evidence/native-fixture');
 const oracle=async()=>JSON.parse(await readFile(join(oracleDir,'state.json'),'utf8'));
 const native=async()=>{const source=await readFile(nativeLog,'utf8');return source.trim()?source.trim().split('\n').map(line=>JSON.parse(line)):[];};
 const waitFor=async(read,predicate,label,timeout=12000)=>{const end=Date.now()+timeout;do{const value=await read();if(predicate(value))return value;await pause(25);}while(Date.now()<end);throw new Error(`Timed out: ${label}`);};
 const command=async(action,extra={})=>{const id=randomUUID();await writeFile(join(oracleDir,'command.json'),JSON.stringify({id,action,window:0,...extra}));return waitFor(oracle,s=>s.lastCommand===id,action);};
 const transport=new StdioClientTransport({command:process.execPath,args:[fileURLToPath(import.meta.url),'--server','--config',configPath,'--operation',operation,'--native-log',nativeLog],cwd:root,stderr:'pipe'});
 const client=new Client({name:'native-stop-acceptance',version:'0.1.0'},{capabilities:{}});
 const cells=[],checks=[];
 const cell=async(code,label,options)=>{const result=await client.callTool({name:'js',arguments:{code,timeout_ms:30000}},undefined,{timeout:35000,...options});cells.push({label,code,result});return result;};
 let failure;
 try{
  await client.connect(transport);await command(gestureOperation?'showGestures':'focus');
  const bindCode=gestureOperation
   ? 'let app=await cua.getApp("dev.macvoicecompanion.computeruse.fixture");let shot=await app.getAXStateAndScreenshot({emit:false,disableDiffing:true});if(!shot.state.includes("Companion Native Fixture — Gestures"))throw new Error("Expected gesture window");let bytes=shot.screenshot;let width=new DataView(bytes.buffer,bytes.byteOffset,bytes.byteLength).getUint32(16);let height=new DataView(bytes.buffer,bytes.byteOffset,bytes.byteLength).getUint32(20);'
   : 'let app=await cua.getApp("dev.macvoicecompanion.computeruse.fixture");let observed=await app.getAXState({emit:false,disableDiffing:true});let line=observed.split("\\n").find(line=>line.includes("id=fixture.field.A"));if(!line)throw new Error("Expected fixture A field");let index=Number(/\\[(\\d+)\\]/.exec(line)[1]);';
  const bound=await cell(bindCode,'bind');
  assert.equal(!!bound.isError,false);
  if(['type_text','select_text','press_key','hotkey'].includes(operation)){
   const seed=operation==='type_text'?'':'Stop selection target';
   assert.equal(!!(await cell(`await app.setValue(index,${JSON.stringify(seed)});observed=await app.getAXState({emit:false,disableDiffing:true});index=Number(/\\[(\\d+)\\]/.exec(observed.split("\\n").find(line=>line.includes("id=fixture.field.A")))[1]);`,'seed-own-field')).isError,false);
   await waitFor(oracle,s=>s.windows[0].text===seed,'seed field oracle');
  }
  if(['click','secondary'].includes(operation)){
   const button=await cell('observed=await app.getAXState({emit:false,disableDiffing:true});let buttonLine=observed.split("\\n").find(line=>line.includes("id=fixture.button.A"));if(!buttonLine)throw new Error("Expected fixture A button");let buttonIndex=Number(/\\[(\\d+)\\]/.exec(buttonLine)[1]);','bind-own-button');
   assert.equal(!!button.isError,false);
  }
  if(scrollOperation){
   const reset=await cell('await app.scroll([width*0.5,height*0.3],"up",5);','reset-own-scroll');assert.equal(!!reset.isError,false);
   await waitFor(oracle,s=>s.gestures.scrollY===0,'scroll viewport at top');
  }
  if(operation==='scroll_indexed'){
   const target=await cell('let scrollState=await app.getAXState({emit:false,disableDiffing:true});let targetOffset=scrollState.indexOf("id=fixture.scroll.text");if(targetOffset<0)throw new Error("Expected own scroll text target");let indexedHeaders=[...scrollState.slice(0,targetOffset).matchAll(/^\\s*- \\[(\\d+)\\]/gm)];if(!indexedHeaders.length)throw new Error("Expected indexed multiline scroll target");let scrollIndex=Number(indexedHeaders.at(-1)[1]);','bind-indexed-scroll');assert.equal(!!target.isError,false);
  }
  if(gestureOperation)await command('observeMouse');
  const beforeClipboard=operation==='paste'?(await command('clipboardFingerprint')).clipboardFingerprint:undefined;
  if(beforeClipboard)assert.equal(beforeClipboard.status,'captured');
  const before=await oracle();
  if(gestureOperation)assert.equal(before.gestures.held,false,'Do not start a gesture over an unreleased fixture button');
  if(operation==='set_value'){
   const block=await command('block',{durationMs:3000});assert.equal(block.blocked,true,'Fixture must publish stall proof before testing');
  }
  const controller=new AbortController();
  const typedPayload='a'.repeat(256);
  const code=operation==='paste'?'await app.paste("STOPPED PASTE MUST NOT LAND");':operation==='type_text'?`await app.typeText(${JSON.stringify(typedPayload)});`:operation==='select_text'?'await app.selectText(index,"selection");':operation==='press_key'?'await app.pressKey("Right");':operation==='hotkey'?'await app.pressKey("CMD+a");':operation==='click'?'await app.click(buttonIndex);':operation==='secondary'?'await app.performSecondaryAction(buttonIndex,"press");':operation==='drag'?'await app.drag([width*0.2,height*0.82],[width*0.7,height*0.82]);':operation==='scroll'?'await app.scroll([width*0.5,height*0.3],"down",5);':operation==='scroll_indexed'?'await app.scroll(scrollIndex,"down",50);':'await app.setValue(index,"STOPPED WRITE MUST NOT LAND");';
  const pending=cell(code,`stopped-${operation}`,{signal:controller.signal}).then(result=>({result}),error=>({error:String(error)}));
  const dispatched=await waitFor(native,rows=>rows.some(r=>r.phase==='dispatch'&&r.tool===stoppedTool),`${stoppedTool} reaches native transport`);
  const oldSession=dispatched.find(r=>r.phase==='dispatch'&&r.tool===stoppedTool).session;
  // This wait is not the proof of native admission. A matching native pending
  // receipt below is mandatory; without it this trial fails, never passes.
  // The CLI performs startup verification before dispatch (~600ms on this
  // host). Allow admission while the fixture's 3s stall remains active. The
  // matching pending receipt, never this delay, is the acceptance proof.
  let observedPartial;
  if(operation==='type_text')observedPartial=await waitFor(oracle,s=>s.windows[0].text.length>0&&s.windows[0].text.length<typedPayload.length,'independent partial typing proof');
  else if(operation==='drag')observedPartial=await waitFor(oracle,s=>s.gestures.held&&s.gestures.events.slice(before.gestures.events.length).some(event=>event.kind==='dragged'),'independent held partial drag');
  else if(scrollOperation)observedPartial=await waitFor(oracle,s=>(operation==='scroll_indexed'||s.mouseEvents.some(event=>event.kind==='scroll'))&&s.gestures.scrollY>before.gestures.scrollY,'independent partial scroll');
  else await pause(1000);
  controller.abort();await pending;
  const pendingRows=await waitFor(native,rows=>rows.some(r=>r.tool==='end_session'&&r.session===oldSession&&r.code==='session_cleanup_pending'),'native session pending receipt');
  const pendingReceipt=pendingRows.find(r=>r.tool==='end_session'&&r.session===oldSession&&r.code==='session_cleanup_pending');
  assert.equal(pendingReceipt.details?.session,oldSession);
  await waitFor(oracle,s=>s.blocked===false,'fixture unblocks');
  const cleanupRows=await waitFor(native,rows=>rows.some(r=>r.phase==='result'&&r.tool==='end_session'&&r.session===oldSession&&r.receipt?.session===oldSession&&r.receipt.active===false),'old exact cleanup confirmed');
  const cleanupReceipt=cleanupRows.find(r=>r.phase==='result'&&r.tool==='end_session'&&r.session===oldSession&&r.receipt?.active===false);
  const terminal=(await native()).find(r=>r.phase==='error'&&r.tool===stoppedTool&&r.session===oldSession);
  if(['paste','select_text','press_key','hotkey','click','secondary','drag','scroll','scroll_indexed'].includes(operation)){
   assert.equal(terminal?.code,'session_ended','Mutation must reach the cooperative Stop check, not only an AX timeout refusal');
   if(operation==='paste')assert.equal(terminal.details?.clipboard_restore_status,'not_mutated');
  }
  let after=operation==='scroll_indexed'
   ? await command('snapshot')
   : await oracle();
  if(operation==='scroll_indexed'){assert.ok(after.publishedAt>=cleanupReceipt.at);await writeFile(join(directory,'indexed-scroll-boundaries.json'),JSON.stringify({before,observedPartial,cleanupReceipt,after},null,2)+'\n');}
  if(gestureOperation){
   assert.equal(terminal?.details?.stage,'mutation_checkpoint');assert.equal(after.mouseEventsDropped,0,'Mouse capture cannot overflow');
   if(operation==='drag'){
    const events=after.gestures.events.slice(before.gestures.events.length),moves=events.filter(event=>event.kind==='dragged');
    assert.equal(events.filter(event=>event.kind==='down').length,1);assert.equal(events.filter(event=>event.kind==='up').length,1);
    assert.ok(moves.length>0&&moves.length<20,'Stop must cut the default20-step path short');
    assert.equal(after.gestures.held,false);assert.equal(events.at(-1)?.kind,'up');
    assert.deepEqual([events.at(-1).x,events.at(-1).y],[moves.at(-1).x,moves.at(-1).y],'Release stays at the last delivered point');
   }else if(operation==='scroll'){
    const distance=after.mouseEvents.filter(event=>event.kind==='scroll').reduce((sum,event)=>sum+Math.abs(event.deltaY),0);
    assert.ok(distance>0&&distance<before.gestures.windowHeight*5,'Stop must cut requested page distance short');
   }
   if(operation==='scroll_indexed'){assert.ok(after.gestures.scrollY>before.gestures.scrollY);assert.ok(after.gestures.scrollY<after.gestures.documentHeight-after.gestures.viewportHeight,'Observe a partial AX scroll before viewport end');}
   const stoppedOffset=after.gestures.scrollY;
   const stoppedActionCount=after.scrollerActionCount;
   const eventCount=after.mouseEvents.filter(event=>operation==='scroll'?event.kind==='scroll':event.type.includes('rawValue: 6')).length;
   await pause(750);after=await oracle();
   if(operation==='scroll_indexed')await writeFile(join(directory,'indexed-scroll-settled.json'),JSON.stringify(after,null,2)+'\n');
   assert.equal(after.mouseEvents.filter(event=>operation==='scroll'?event.kind==='scroll':event.type.includes('rawValue: 6')).length,eventCount,'No late gesture input after exact cleanup');
   if(operation==='scroll_indexed'){
    // AXPress may start an AppKit animation that outlives dispatch retirement.
    // Check actual new actions separately from sampled viewport movement.
    assert.equal(after.scrollerProbeHealthy,true);assert.equal(after.scrollerActionsDropped,0);assert.equal(after.viewportSamplesDropped,0);
    const started=after.scrollerActions.filter(action=>action.phase==='begin');
    const completed=after.scrollerActions.filter(action=>action.phase==='end');
    assert.ok(started.length>0&&started.length<50,'Positive action capture and shortened50-page request');
    assert.equal(completed.length,started.length);assert.ok(completed.every(action=>action.forwarded===true));
    assert.ok(started.every(action=>action.at<pendingReceipt.at),'Every captured action precedes native Stop acknowledgement');
    assert.equal(after.scrollerActionCount,stoppedActionCount,'No new scroller action after exact cleanup');
    const settledOffset=after.gestures.scrollY;await pause(500);after=await command('snapshot');
    assert.equal(after.scrollerProbeHealthy,true);assert.equal(after.scrollerActionsDropped,0);assert.equal(after.viewportSamplesDropped,0);
    assert.equal(after.scrollerActionCount,stoppedActionCount);assert.equal(after.gestures.scrollY,settledOffset,'Previously-started animation eventually settles');
    checks.push({scenario:'indexed-scroll-action-retirement-and-animation-settling',status:'pass',cleanupReceipt,offsetAtCleanupSample:stoppedOffset,settledOffset,scrollerActions:after.scrollerActions,viewportSamples:after.viewportSamples,limitation:'AppKit animation may continue after the last AX action before native Stop acknowledgement; inactive session is not instantaneous viewport freeze'});
   }
   assert.equal(after.gestures.held,false);assert.deepEqual(after.windows.map(w=>w.text),before.windows.map(w=>w.text));
  }else if(operation==='type_text'){
   assert.equal(terminal?.code,'session_ended');assert.equal(terminal.details?.stage,'mutation_checkpoint');
   const stoppedText=after.windows[0].text;assert.ok(stoppedText.length>0&&stoppedText.length<typedPayload.length);assert.equal(stoppedText,typedPayload.slice(0,stoppedText.length));
   await pause(750);after=await oracle();
   if(operation==='scroll_indexed')await writeFile(join(directory,'indexed-scroll-settled.json'),JSON.stringify(after,null,2)+'\n');assert.equal(after.windows[0].text,stoppedText,'No late typing after confirmed cleanup');
   assert.equal(after.windows[1].text,before.windows[1].text);
   const lastKey=after.keyEvents?.filter(event=>event.keyCode===0).at(-1);assert.match(lastKey?.type??'',/rawValue: 11/,'Started text unit must deliver its key-up');
  }else{
   assert.deepEqual(after.windows.map(w=>w.text),before.windows.map(w=>w.text),'Stopped write must not change either window');
   if(['click','secondary'].includes(operation))assert.equal(after.clicks,before.clicks,'Stopped click must not invoke the fixture button');
   if(['press_key','hotkey'].includes(operation))assert.equal(after.keyEventCount,before.keyEventCount,'Stopped key action must not send a new fixture key event');
   if(operation==='select_text')assert.deepEqual(after.windows[0].selection,before.windows[0].selection,'Stopped selection must preserve the existing range');
  }
  const afterClipboard=operation==='paste'?(await command('clipboardFingerprint')).clipboardFingerprint:undefined;
  if(beforeClipboard)assert.deepEqual(clipboardContents(afterClipboard),clipboardContents(beforeClipboard),'Stopped paste must preserve supported clipboard representations');
  checks.push({scenario:`${operation==='type_text'?'mid-string':gestureOperation?'mid-gesture':'delayed'}-native-${operation}-stop`,status:'pass',before,after,pendingReceipt,terminal,...(observedPartial?{observedPartial}:{}),...(beforeClipboard?{beforeClipboard,afterClipboard}:{})});
  // A subsequent turn binds fresh handles only after the old generation has
  // retired. Never revive the ended label or replay the stopped mutation.
  await pause(100);if(gestureOperation)await command('focus');
  const fresh=await cell('let fresh=await cua.getApp("dev.macvoicecompanion.computeruse.fixture");let state=await fresh.getAXState({emit:false,disableDiffing:true});let field=state.split("\\n").find(line=>line.includes("id=fixture.field.A"));let newIndex=Number(/\\[(\\d+)\\]/.exec(field)[1]);await fresh.setValue(newIndex,"Fresh generation after confirmed Stop");','fresh-generation');
  assert.equal(!!fresh.isError,false);
  const final=await waitFor(oracle,s=>s.windows[0].text==='Fresh generation after confirmed Stop','fresh edit');assert.equal(final.windows[1].text,before.windows[1].text);
  const rows=await native(),sessions=new Set(rows.filter(r=>[stoppedTool,'set_value'].includes(r.tool)&&r.phase==='dispatch').map(r=>r.session));assert.equal(sessions.size,2);assert.equal(rows.some(r=>r.tool==='start_session'),false);
  checks.push({scenario:'new-generation-after-confirmed-cleanup',status:'pass',after:final});
 }catch(error){failure=String(error.stack??error);process.exitCode=1;}
 finally{
  await client.close();
  const report={date:new Date().toISOString(),operation,checks,...(failure?{failure}:{}),artifacts,limitations:['Single AppKit fixture and host',`Cooperative ${operation} checkpoints, not recall of an OS call already sent`,'Scoped gesture release where tested; no universal native route or held-key coverage',...(operation==='scroll_indexed'?['Already-started AppKit scroll animation may continue after session retirement; action capture and bounded settling are tested separately']:[]),...(operation==='paste'?['This stall exercises Stop before clipboard write; after-write restoration/newer-writer branches have hermetic coverage only']:[])]};
  await writeFile(join(directory,'report.json'),JSON.stringify(report,null,2)+'\n');await writeFile(join(directory,'cells.json'),JSON.stringify(cells,null,2)+'\n');
  await writeFile(join(root,`research/${reportName}-acceptance.json`),JSON.stringify({...report,evidence:directory},null,2)+'\n');process.stdout.write(JSON.stringify({...report,evidence:directory},null,2)+'\n');
 }
}

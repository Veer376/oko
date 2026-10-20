#!/usr/bin/env node
import {globSync} from 'node:fs';
// Explicit opt-in. Operates only the signed disposable gesture fixture.
import {Client} from '@modelcontextprotocol/sdk/client/index.js';
import {StdioClientTransport} from '@modelcontextprotocol/sdk/client/stdio.js';
import {readFile,writeFile,mkdir,copyFile,chmod} from 'node:fs/promises';
import {dirname,join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {randomUUID,createHash} from 'node:crypto';
import assert from 'node:assert/strict';
import {settledObservation} from './lib/settled-observation.mjs';
if(!process.argv.includes('--run'))throw new Error('Use --run for disposable native gesture acceptance');
const root=dirname(dirname(fileURLToPath(import.meta.url))),configPath=join(root,'build/fixture-runtime.json'),config=JSON.parse(await readFile(configPath,'utf8'));
const directory=join(root,'research/evidence/native-gestures',new Date().toISOString().replaceAll(':','-')+'-'+randomUUID());await mkdir(join(directory,'artifacts'),{recursive:true});
const runtimeArtifacts=[...globSync('**/*.js',{cwd:join(root,'dist')}).map(path=>join(root,'dist',path)),...globSync('**/*.js',{cwd:join(root,'vendor/opensky/dist')}).map(path=>join(root,'vendor/opensky/dist',path)),...['package-lock.json','sources.lock.json','patches/opensky-launch-env.patch','vendor/opensky/package-lock.json'].map(path=>join(root,path))];
const artifacts=[];
for(const [index,path] of [...runtimeArtifacts,config.binaryPath,join(config.appPath,'Contents/Resources/native-build.json'),join(config.appPath,'Contents/Resources/native-source.patch'),join(root,'build/Companion Native Fixture.app/Contents/MacOS/fixture'),join(root,'build/Companion Native Fixture.app/Contents/Resources/fixture-source.swift'),join(root,'build/Companion Native Fixture.app/Contents/Resources/fixture-build.json'),fileURLToPath(import.meta.url),...['server','runtime','worker','facade','provider','dispatch-driver','contract'].map(name=>join(root,'dist',name+'.js')),configPath].entries()){
 const snapshot=join(directory,'artifacts',`${index}-${path.split('/').at(-1)}`);await copyFile(path,snapshot);await chmod(snapshot,0o400);artifacts.push({path,snapshot,sha256:createHash('sha256').update(await readFile(snapshot)).digest('hex')});
}
const oracleDir=join(root,'research/evidence/native-fixture'),oracle=async()=>JSON.parse(await readFile(join(oracleDir,'state.json'),'utf8'));
const pause=ms=>new Promise(resolve=>setTimeout(resolve,ms));
async function waitFor(predicate,label){for(let i=0;i<160;i++){const value=await oracle();if(predicate(value))return value;await pause(50);}throw new Error('Timed out: '+label);}
async function command(action){const id=randomUUID();await writeFile(join(oracleDir,'command.json'),JSON.stringify({id,action,window:0}));return waitFor(s=>s.lastCommand===id,action);}
const transport=new StdioClientTransport({command:process.execPath,args:[join(root,'dist/server.js')],cwd:root,env:{PATH:process.env.PATH,HOME:process.env.HOME,COMPANION_CUA_BINARY:config.binaryPath,COMPANION_CUA_APP:config.appPath,COMPANION_CUA_HOME:config.homeDir,COMPANION_CUA_SOCKET:config.socket,COMPANION_CUA_NATIVE_TRANSPORT:config.nativeTransport??'cli'},stderr:'pipe'});
const client=new Client({name:'native-gesture-acceptance',version:'0.1.0'},{capabilities:{}}),cells=[],checks=[];let images=0,failure;
async function cell(code,label){const startedWall=Date.now(),started=performance.now();const result=await client.callTool({name:'js',arguments:{code,timeout_ms:30000}},undefined,{timeout:35000});cells.push({label,code,result,startedWall,returnedWall:Date.now(),elapsedMs:performance.now()-started});for(const block of result.content??[])if(block.type==='image')await writeFile(join(directory,`image-${++images}.png`),Buffer.from(block.data,'base64'));assert.equal(!!result.isError,false,label);return result;}
try{
 await command('showGestures');const initial=await waitFor(s=>s.gestures.visible&&s.gestures.key,'gesture window key');assert.equal(initial.gestures.held,false);
 await client.connect(transport);
 await cell('let app=await cua.getApp("dev.macvoicecompanion.computeruse.fixture");let shot=await app.getAXStateAndScreenshot({disableDiffing:true});if(!shot.state.includes("Companion Native Fixture — Gestures"))throw new Error("Expected gesture window");if(!shot.screenshot)throw new Error("Expected screenshot");let bytes=shot.screenshot;let width=new DataView(bytes.buffer,bytes.byteOffset,bytes.byteLength).getUint32(16);let height=new DataView(bytes.buffer,bytes.byteOffset,bytes.byteLength).getUint32(20);nodeRepl.write({width,height});','observe-gestures');
 // Positions are fractions of the observed full-window image. This deterministic
 // fixture has its scroll viewport above its drag pad; no desktop coordinates.
 await cell('await app.scroll([width*0.5,height*0.3],"up",5);','reset-scroll-to-top');
 await waitFor(s=>s.gestures.scrollY===0,'viewport at top');
 await command('observeMouse');
 const beforeScroll=await oracle();
 await cell('await app.scroll([width*0.5,height*0.3],"down",1);','scroll-down-one-page');
 const pageSettlement=await settledObservation(oracle,s=>s.gestures.scrollY,beforeScroll.gestures.scrollY+beforeScroll.gestures.windowHeight);
 const scrolled=pageSettlement.state;
 assert.equal(scrolled.gestures.scrollY-beforeScroll.gestures.scrollY,beforeScroll.gestures.windowHeight,'One coordinate page equals the observed full-window logical height');
 assert.equal(scrolled.mouseEventsDropped,0,'Mouse capture must not overflow');
 assert.deepEqual(scrolled.windows.map(w=>w.text),initial.windows.map(w=>w.text));
 checks.push({scenario:'coordinate-page-matches-reference-window-height',status:'pass',before:beforeScroll,after:scrolled,settlement:pageSettlement});
 await cell('await app.scroll([width*0.5,height*0.3],"up",5);','reset-before-half-page');
 await waitFor(s=>s.gestures.scrollY===0,'viewport reset for half page');
 const beforeHalf=await oracle();
 await cell('await app.scroll([width*0.5,height*0.3],"down",0.5);','fractional-half-page');
 const halfSettlement=await settledObservation(oracle,s=>s.gestures.scrollY,Math.round(beforeHalf.gestures.windowHeight*0.5));
 const half=halfSettlement.state;
 assert.equal(half.gestures.scrollY,Math.round(beforeHalf.gestures.windowHeight*0.5));
 checks.push({scenario:'coordinate-half-page-preserves-fraction',status:'pass',before:beforeHalf,after:half,settlement:halfSettlement});
 await cell('await app.getAXStateAndScreenshot({disableDiffing:true});','observe-after-scroll');
 const beforeDrag=await oracle();
 await cell('await app.drag([width*0.2,height*0.82],[width*0.7,height*0.82]);','drag-within-pad');
 const dragged=await waitFor(s=>s.gestures.events.length>beforeDrag.gestures.events.length&&s.gestures.events.at(-1)?.kind==='up'&&!s.gestures.held,'balanced gesture oracle');
 const events=dragged.gestures.events.slice(beforeDrag.gestures.events.length);
 assert.equal(events[0]?.kind,'down');assert.ok(events.some(event=>event.kind==='dragged'));assert.equal(events.at(-1)?.kind,'up');assert.ok(events.at(-1).x>events[0].x);
 assert.equal(events.filter(event=>event.kind==='down').length,1);assert.equal(events.filter(event=>event.kind==='up').length,1);
 assert.ok(events.every(event=>event.x>=0&&event.x<=dragged.gestures.padScreenFrame.width&&event.y>=0&&event.y<=dragged.gestures.padScreenFrame.height),'Every delivered pad event must stay inside the requested pad');
 assert.deepEqual(dragged.windows.map(w=>w.text),initial.windows.map(w=>w.text));
 checks.push({scenario:'native-drag-delivers-down-move-up',status:'pass',before:beforeDrag,after:dragged,events});
 await cell('await app.getAXStateAndScreenshot({disableDiffing:true});','observe-after-drag');
}catch(error){failure=String(error.stack??error);process.exitCode=1;}
finally{
 await client.close();
 const report={date:new Date().toISOString(),checks,artifacts,...(failure?{failure}:{}),limitations:['One signed AppKit fixture and primary-display geometry','Normal routes and measured coordinate page/half-page behavior only; no mid-gesture Stop, held-button interruption, indexed page parity, multi-display or arbitrary-app claim']};
 await writeFile(join(directory,'report.json'),JSON.stringify(report,null,2)+'\n');await writeFile(join(directory,'cells.json'),JSON.stringify(cells,null,2)+'\n');await writeFile(join(root,'research/native-gesture-acceptance.json'),JSON.stringify({...report,evidence:directory},null,2)+'\n');
 process.stdout.write(JSON.stringify({checks:checks.map(c=>({scenario:c.scenario,status:c.status})),failure,evidence:directory})+'\n');
}

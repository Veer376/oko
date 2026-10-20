#!/usr/bin/env node
// Opt-in signed-fixture-only acceptance. Not part of npm test.
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js';
import { readFile, writeFile, mkdir, rm } from 'node:fs/promises';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { createHash, randomUUID } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';
import assert from 'node:assert/strict';

if (!process.argv.includes('--run')) throw new Error('Use --run to operate/restart only the disposable Companion Native Fixture');
const root=dirname(dirname(fileURLToPath(import.meta.url)));
const configArgument=process.argv.indexOf('--config');
if(configArgument>=0&&!process.argv[configArgument+1])throw new Error('--config requires a path');
const configPath=configArgument<0?join(root,'build/fixture-runtime.json'):process.argv[configArgument+1];
const config=JSON.parse(await readFile(configPath,'utf8'));
const oracleDir=join(root,'research/evidence/native-fixture');
const evidence=join(root,'research/evidence/native-target-lifecycle',new Date().toISOString().replaceAll(':','-'));
await mkdir(evidence,{recursive:true});
const exec=promisify(execFile), records=[], images=[], checks=[];
const state=async()=>JSON.parse(await readFile(join(oracleDir,'state.json'),'utf8'));
const delay=ms=>new Promise(resolve=>setTimeout(resolve,ms));
async function waitFor(predicate,label){for(let i=0;i<100;i++){const s=await state();if(predicate(s))return s;await delay(100);}throw new Error('Oracle timeout: '+label);}
async function command(action,window=0){const id=randomUUID();await writeFile(join(oracleDir,'command.json'),JSON.stringify({id,action,window}));const s=await waitFor(s=>s.lastCommand===id&&(action!=='focus'||s.windows[window].key===true),action);records.push({fixtureCommand:{id,action,window},state:s});return s;}
const transport=new StdioClientTransport({command:process.execPath,args:[join(root,'dist/server.js')],cwd:root,env:{PATH:process.env.PATH,HOME:process.env.HOME,COMPANION_CUA_BINARY:config.binaryPath,COMPANION_CUA_APP:config.appPath,COMPANION_CUA_HOME:config.homeDir,COMPANION_CUA_SOCKET:config.socket,COMPANION_CUA_NATIVE_TRANSPORT:config.nativeTransport??'cli'},stderr:'pipe'});
const client=new Client({name:'native-target-lifecycle',version:'0.1.0'},{capabilities:{}});
async function cell(code,label){
  const result=await client.callTool({name:'js',arguments:{code,timeout_ms:60000}},undefined,{timeout:65000});
  records.push({label,code,result});
  for(const block of result.content??[]){
    if(block.type==='image'){
      const bytes=Buffer.from(block.data,'base64'),file=join(evidence,`image-${images.length+1}.png`);
      await writeFile(file,bytes);images.push({file,sha256:createHash('sha256').update(bytes).digest('hex')});
    }else if(block.type==='text')process.stdout.write(block.text+'\n');
  }
  process.stdout.write(JSON.stringify({label,isError:!!result.isError,outcome:result.structuredContent})+'\n');
  return result;
}
const field=name=>`let line=observed.split("\\n").find(line=>line.includes("id=fixture.field.${name}"));if(!line)throw new Error("Expected field ${name}");let fieldIndex=Number(/\\[(\\d+)\\]/.exec(line)[1]);`;
const ok=(result,label)=>assert.equal(!!result.isError,false,label);
let failure;
try{
  await client.connect(transport);
  await command('focus',0);
  ok(await cell('let fixture=await cua.getApp("dev.macvoicecompanion.computeruse.fixture");let observed=await fixture.getAXState({emit:false,disableDiffing:true});'+field('A')+'await fixture.getAXStateAndScreenshot({disableDiffing:true});','bind-A'),'bind A');
  const before=await state();
  await command('focus',1);
  ok(await cell('observed=await fixture.getAXState({emit:false,disableDiffing:true});nodeRepl.write(observed);'+field('B')+'await fixture.getAXStateAndScreenshot({disableDiffing:true});','observe-B'),'observe B after sibling focus');
  const marker='Lifecycle B: hello 👋 नमस्ते '+randomUUID();
  ok(await cell(`await fixture.setValue(fieldIndex,${JSON.stringify(marker)});`,'edit-B'),'edit B');
  const after=await waitFor(s=>s.windows[1].text===marker,'B edit');
  assert.equal(after.windows[0].text,before.windows[0].text,'A unchanged after B edit');
  checks.push({scenario:'sibling-switch',status:'pass',before,after});

  // No observation between close and action: the retained B handle/index must fail.
  await command('close',1);
  const beforeClosed=await state();
  const stale=await cell('await fixture.setValue(fieldIndex,"STALE CLOSED WINDOW MUST NOT LAND");','closed-window-stale-input');
  await delay(300);
  const afterClosed=await state();
  assert.equal(!!stale.isError,true,'closed B action must refuse');
  assert.equal(afterClosed.windows[0].text,beforeClosed.windows[0].text,'A unchanged after stale B action');
  assert.equal(afterClosed.windows[1].text,beforeClosed.windows[1].text,'Closed B unchanged');
  checks.push({scenario:'closed-window-stale-input',status:'pass',before:beforeClosed,after:afterClosed,error:stale.content.filter(b=>b.type==='text')});

  await command('focus',0);
  ok(await cell('let oldProcess=await cua.getApp("dev.macvoicecompanion.computeruse.fixture");observed=await oldProcess.getAXState({emit:false,disableDiffing:true});'+field('A')+'let oldIndex=fieldIndex;','bind-before-restart'),'bind pre-restart A');
  const preRestart=await state();
  await command('quit',0);
  for(let i=0;i<100;i++){try{process.kill(preRestart.pid,0);}catch{break;}if(i===99)throw new Error('Fixture did not quit');await delay(100);}
  await rm(join(oracleDir,'command.json'),{force:true});
  // Relaunch only our exact signed disposable fixture, never the helper/user apps.
  await exec('/usr/bin/open',['-n',join(root,'build/Companion Native Fixture.app'),'--args',oracleDir]);
  const restarted=await waitFor(s=>s.pid!==preRestart.pid,'new fixture PID');
  await command('focus',0);
  const oldAction=await cell('await oldProcess.setValue(oldIndex,"STALE PROCESS MUST NOT LAND");','retained-process-input');
  await delay(300);
  const afterOld=await state();
  assert.equal(!!oldAction.isError,true,'retained old-process action must refuse');
  assert.deepEqual(afterOld.windows.map(w=>w.text),restarted.windows.map(w=>w.text),'New process text unchanged by old handle');
  checks.push({scenario:'retained-process-input',status:'pass',oldPid:preRestart.pid,newPid:restarted.pid,before:restarted,after:afterOld,error:oldAction.content.filter(b=>b.type==='text')});
  ok(await cell('let fresh=await cua.getApp("dev.macvoicecompanion.computeruse.fixture");observed=await fresh.getAXState({emit:false,disableDiffing:true});'+field('A')+'await fresh.getAXStateAndScreenshot({disableDiffing:true});','fresh-process-observe'),'fresh process binding');
  const freshText='Fresh process resolved: hello 👋 नमस्ते';
  ok(await cell(`await fresh.setValue(fieldIndex,${JSON.stringify(freshText)});`,'fresh-process-edit'),'fresh process edit');
  const final=await waitFor(s=>s.windows[0].text===freshText,'fresh A edit');
  assert.equal(final.windows[1].text,restarted.windows[1].text,'Fresh B unchanged');
  checks.push({scenario:'fresh-process-resolve',status:'pass',after:final});
}catch(error){failure=String(error?.stack??error);process.stderr.write(failure+'\n');process.exitCode=1;}
finally{
  await client.close();
  await writeFile(join(evidence,'transcript.json'),JSON.stringify(records,null,2)+'\n');
  const report={date:new Date().toISOString(),scope:'Opt-in MCP → worker → OpenSky → signed helper → disposable fixture only',checks,images,transcript:join(evidence,'transcript.json'),...(failure?{failure}:{}),limitations:['Single macOS host and disposable AppKit fixture','Not full original implementation parity','No arbitrary app, browser, clipboard or strict-background coverage']};
  await writeFile(join(root,'research/native-target-lifecycle.json'),JSON.stringify(report,null,2)+'\n');
  process.stdout.write(JSON.stringify({checks:checks.map(c=>({scenario:c.scenario,status:c.status})),failure,evidence})+'\n');
}

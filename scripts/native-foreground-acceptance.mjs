#!/usr/bin/env node
// Explicit opt-in: operates only the two disposable test apps, never the helper or user apps.
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js';
import { readFile, writeFile, mkdir } from 'node:fs/promises';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { createHash, randomUUID } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';
import assert from 'node:assert/strict';
if(!process.argv.includes('--run'))throw new Error('Use --run to operate only the disposable fixture and foreground sentinel');
const root=dirname(dirname(fileURLToPath(import.meta.url))), exec=promisify(execFile);
const configArgument=process.argv.indexOf('--config');
if(configArgument>=0&&!process.argv[configArgument+1])throw new Error('--config requires a path');
const configPath=configArgument<0?join(root,'build/fixture-runtime.json'):process.argv[configArgument+1];
const config=JSON.parse(await readFile(configPath,'utf8'));
const fixtureDir=join(root,'research/evidence/native-fixture');
const evidence=join(root,'research/evidence/native-foreground',new Date().toISOString().replaceAll(':','-')+'-'+randomUUID());
const sentinelDir=join(evidence,'sentinel');await mkdir(sentinelDir,{recursive:true});
const records=[], checks=[], failures=[], artifacts=[];
const delay=ms=>new Promise(resolve=>setTimeout(resolve,ms));
const read=async directory=>JSON.parse(await readFile(join(directory,'state.json'),'utf8'));
async function waitFor(directory,predicate,label){for(let i=0;i<150;i++){try{const s=await read(directory);if(predicate(s))return s;}catch{}await delay(50);}throw new Error('Oracle timeout: '+label);}
async function command(directory,action){
 for(let attempt=0;attempt<(action==='focus'?2:1);attempt++){
  const id=randomUUID();await writeFile(join(directory,'command.json'),JSON.stringify({id,action,window:0}));
  try{return await waitFor(directory,s=>s.lastCommand===id&&(action!=='focus'||(s.active&&(s.key??s.windows[0].key))),action);}
  catch(error){records.push({setupCommand:{directory,action,id,attempt},state:await read(directory),error:String(error)});if(action!=='focus'||attempt===1)throw error;}
 }
}
async function connect(policy){const transport=new StdioClientTransport({command:process.execPath,args:[join(root,'dist/server.js')],cwd:root,env:{PATH:process.env.PATH,HOME:process.env.HOME,COMPANION_CUA_BINARY:config.binaryPath,COMPANION_CUA_APP:config.appPath,COMPANION_CUA_HOME:config.homeDir,COMPANION_CUA_SOCKET:config.socket,COMPANION_CUA_NATIVE_TRANSPORT:config.nativeTransport??'cli',COMPANION_CUA_FOREGROUND:policy},stderr:'pipe'});const client=new Client({name:'foreground-preservation-'+policy,version:'0.1.0'},{capabilities:{}});await client.connect(transport);return client;}
async function cell(client,code,label){const result=await client.callTool({name:'js',arguments:{code,timeout_ms:60000}},undefined,{timeout:65000});records.push({label,code,result});for(const block of result.content??[])if(block.type==='text')process.stdout.write(block.text+'\n');process.stdout.write(JSON.stringify({label,error:!!result.isError,nativeCalls:result.structuredContent?.nativeCalls})+'\n');return result;}
const findIndex=(kind)=>`let observed=await fixture.getAXState({emit:false,disableDiffing:true});let line=observed.split("\\n").find(line=>line.includes("id=fixture.${kind}.A"));if(!line)throw new Error("Missing fixture A ${kind}");let index=Number(/\\[(\\d+)\\]/.exec(line)[1]);`;
async function prepare(client,kind){await command(fixtureDir,'focus');const result=await cell(client,'var fixture=await cua.getApp("dev.macvoicecompanion.computeruse.fixture");'+findIndex(kind),'prepare-'+kind);assert.equal(!!result.isError,false);await command(sentinelDir,'focus');await delay(250);await command(sentinelDir,'baseline');const before=await read(sentinelDir);assert.ok(before.active&&before.key,'Sentinel must own foreground before dispatch');return {sentinel:before,fixture:await read(fixtureDir)};}
function compare(before,after){const b=before.sentinel,a=after.sentinel;return {activeRestored:a.active&&a.key,textUnchanged:a.text===b.text,selectionUnchanged:JSON.stringify(a.selection)===JSON.stringify(b.selection),inputEventsDelta:a.inputEvents-b.inputEvents,pointerUnchanged:JSON.stringify(a.pointer)===JSON.stringify(b.pointer),pointerMaxDistance:a.pointerMaxDistance,events:a.events.filter(e=>e.sequence>b.sequence)};}
let allow,deny;
try{
 await exec('/usr/bin/open',['-n',join(root,'build/Companion Foreground Sentinel.app'),'--args',sentinelDir]);
 await waitFor(sentinelDir,s=>s.active&&s.key,'sentinel launched');
 allow=await connect('allow');deny=await connect('deny');
 for(const scenario of ['background-click','foreground-allow-set-value','foreground-deny-set-value']){
  try{
   const client=scenario==='foreground-deny-set-value'?deny:allow;
   const before=await prepare(client,scenario==='background-click'?'button':'field');
   const marker='Foreground acceptance '+scenario+' '+randomUUID();
   const result=await cell(client,scenario==='background-click'?'await fixture.click(index);':`await fixture.setValue(index,${JSON.stringify(marker)});`,scenario);
   await delay(700);
   const after={sentinel:await read(sentinelDir),fixture:await read(fixtureDir)};
   const preservation=compare(before,after),calls=result.structuredContent?.nativeCalls??[];
   const check={scenario,before,after,preservation,calls,status:'fail'};checks.push(check);
   const textUnchanged=before.fixture.windows.every((w,i)=>w.text===after.fixture.windows[i].text);
   const clickDelta=after.fixture.clicks-before.fixture.clicks;
   if(scenario==='background-click'){
    assert.equal(!!result.isError,false);assert.equal(clickDelta,1);assert.ok(textUnchanged);
    assert.ok(calls.some(c=>c.tool==='click'&&c.actualDelivery==='background'));
    assert.ok(preservation.activeRestored&&preservation.textUnchanged&&preservation.selectionUnchanged&&preservation.pointerUnchanged);
    assert.equal(preservation.inputEventsDelta,0);assert.equal(preservation.pointerMaxDistance,0);
    assert.ok(!preservation.events.some(e=>e.kind==='resignedActive'||e.kind==='resignedKey'),'Background click must not steal foreground even transiently');
   }else if(scenario==='foreground-allow-set-value'){
    assert.equal(!!result.isError,false);assert.equal(after.fixture.windows[0].text,marker);assert.equal(after.fixture.windows[1].text,before.fixture.windows[1].text);assert.equal(clickDelta,0);
    assert.ok(calls.some(c=>c.tool==='set_value'&&c.actualDelivery==='foreground'));
    assert.ok(preservation.activeRestored&&preservation.textUnchanged&&preservation.selectionUnchanged&&preservation.pointerUnchanged,'Temporary foreground must restore sentinel state');assert.equal(preservation.inputEventsDelta,0);assert.equal(preservation.pointerMaxDistance,0);
   }else{
    assert.equal(!!result.isError,true);assert.ok(calls.some(c=>c.tool==='set_value'&&c.outcome==='refused'&&c.requestedDelivery==='foreground'));
    assert.ok(textUnchanged);assert.equal(clickDelta,0);assert.ok(preservation.activeRestored&&preservation.textUnchanged&&preservation.selectionUnchanged&&preservation.pointerUnchanged);assert.equal(preservation.inputEventsDelta,0);assert.equal(preservation.pointerMaxDistance,0);assert.ok(!preservation.events.some(e=>e.kind==='resignedActive'||e.kind==='resignedKey'));
   }
   check.status='pass';
  }catch(error){const failure={scenario,error:String(error.stack??error)};failures.push(failure);process.stderr.write(failure.error+'\n');}
 }
}catch(error){failures.push({scenario:'setup',error:String(error.stack??error)});}
finally{
 await allow?.close();await deny?.close();
 try{await command(sentinelDir,'quit');}catch{} // Only this exact disposable app is closed.
 const transcript=join(evidence,'transcript.json');await writeFile(transcript,JSON.stringify({records,checks,failures},null,2)+'\n');
 for(const file of [transcript,join(root,'tests/ForegroundSentinel.swift'),join(root,'scripts/native-foreground-acceptance.mjs'),join(root,'build/Companion Foreground Sentinel.app/Contents/MacOS/sentinel'),config.binaryPath,join(root,'dist/server.js')]){const bytes=await readFile(file);artifacts.push({path:file,sha256:createHash('sha256').update(bytes).digest('hex'),bytes:bytes.length});}
 const report={date:new Date().toISOString(),scope:'MCP → worker → OpenSky → existing signed helper → disposable native fixture, observed by distinct foreground sentinel',checks:checks.map(c=>({scenario:c.scenario,status:c.status,preservation:c.preservation,calls:c.calls})),failures,artifacts,evidence,limitations:['Single macOS host and AppKit fixtures, not general parity','Pointer sampled every 10ms; excursions shorter than a sample can be missed','Only tested AX button click and set_value routes','Human pointer/foreground changes during this opt-in trial can confound evidence']};
 await writeFile(join(evidence,'report.json'),JSON.stringify(report,null,2)+'\n');await writeFile(join(root,'research/native-foreground-acceptance.json'),JSON.stringify(report,null,2)+'\n');
 process.stdout.write(JSON.stringify(report,null,2)+'\n');if(failures.length)process.exitCode=1;
}

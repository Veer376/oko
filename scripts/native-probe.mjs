#!/usr/bin/env node
// Explicit opt-in, disposable-app-only MCP observation. Never included in npm test.
import { randomUUID } from 'node:crypto';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js';
import { readFile, writeFile, mkdir } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';
const root=dirname(dirname(fileURLToPath(import.meta.url)));
const configArg=process.argv.indexOf('--config');
const configPath=configArg<0?join(root,'build/fixture-runtime.json'):process.argv[configArg+1];
if(!configPath)throw new Error('--config requires a runtime JSON path');
const config=JSON.parse(await readFile(configPath,'utf8'));
const oracleDir=join(root,'research/evidence/native-fixture');
const evidence=join(oracleDir,'runs',new Date().toISOString().replaceAll(':','-')+'-'+randomUUID());await mkdir(evidence,{recursive:true});
const denyForeground=process.argv.includes('--foreground-deny');
const transport=new StdioClientTransport({command:process.execPath,args:[join(root,'dist/server.js')],cwd:root,env:{PATH:process.env.PATH,HOME:process.env.HOME,COMPANION_CUA_BINARY:config.binaryPath,COMPANION_CUA_APP:config.appPath,COMPANION_CUA_HOME:config.homeDir,COMPANION_CUA_SOCKET:config.socket,COMPANION_CUA_FOREGROUND:denyForeground?'deny':'allow'},stderr:'pipe'});
const client=new Client({name:'disposable-native-acceptance',version:'0.1.0'},{capabilities:{}});
const records=[];
const edit=process.argv.includes('--edit');
try{
 await client.connect(transport);
 const tools=await client.listTools();
 records.push({tools:tools.tools.map(t=>t.name)});
 const code='let fixture=await cua.getApp("dev.macvoicecompanion.computeruse.fixture");await fixture.getAXStateAndScreenshot({disableDiffing:true});';
 let imageIndex=0;
 async function cell(code,label,expectError=false){
   const result=await client.callTool({name:'js',arguments:{code,timeout_ms:60000}},undefined,{timeout:65000});
   records.push({label,code,result});
   for(const block of result.content??[]){
     if(block.type==='image'){const path=join(evidence,`observation-${++imageIndex}.png`);await writeFile(path,Buffer.from(block.data,'base64'));process.stdout.write(`Image: ${path}\n`);}
     else if(block.type==='text')process.stdout.write(block.text+'\n');
   }
   process.stdout.write(JSON.stringify({label,isError:result.isError,structuredContent:result.structuredContent,images:imageIndex})+'\n');
   if(Boolean(result.isError)!==expectError)throw new Error(`Unexpected native fixture cell result: ${label}`);
   return result;
 }
 await cell(code,'observe');
 if(denyForeground){
   const before=JSON.parse(await readFile(join(oracleDir,'state.json'),'utf8'));
   const denied=await cell('let observed=await fixture.getAXState({emit:false,disableDiffing:true});let fieldLine=observed.split("\\n").find(line=>line.includes("id=fixture.field.A"));if(!fieldLine)throw new Error("Expected A field");let fieldIndex=Number(/\\[(\\d+)\\]/.exec(fieldLine)[1]);await fixture.setValue(fieldIndex,"FOREGROUND DENIED MUST NOT LAND");','foreground-denied',true);
   const after=JSON.parse(await readFile(join(oracleDir,'state.json'),'utf8'));
   const refused=denied.structuredContent?.nativeCalls?.some(record=>record.tool==='set_value'&&record.outcome==='refused'&&record.requestedDelivery==='foreground');
   const unchanged=JSON.stringify(before.windows.map(w=>w.text))===JSON.stringify(after.windows.map(w=>w.text))&&before.clicks===after.clicks;
   records.push({foregroundPolicy:{refused,unchanged,before,after}});
   if(!refused||!unchanged)throw new Error('Foreground denial receipt or fixture preservation failed');
   process.stdout.write(JSON.stringify({foregroundPolicy:'deny',refused,unchanged})+'\n');
   const beforeSelection=JSON.parse(await readFile(join(oracleDir,'state.json'),'utf8'));
   const selection=await cell('observed=await fixture.getAXState({emit:false,disableDiffing:true});fieldLine=observed.split("\\n").find(line=>line.includes("id=fixture.field.A"));fieldIndex=Number(/\\[(\\d+)\\]/.exec(fieldLine)[1]);await fixture.selectText(fieldIndex,"hello");','selection-foreground-denied',true);
   const afterSelection=JSON.parse(await readFile(join(oracleDir,'state.json'),'utf8'));
   const selectionRefused=selection.structuredContent?.nativeCalls?.some(record=>record.tool==='select_text'&&record.outcome==='refused');
   const selectionUnchanged=JSON.stringify(beforeSelection.windows)===JSON.stringify(afterSelection.windows)&&beforeSelection.clicks===afterSelection.clicks&&beforeSelection.keyEventCount===afterSelection.keyEventCount;
   records.push({selectionForegroundPolicy:{refused:selectionRefused,unchanged:selectionUnchanged,before:beforeSelection,after:afterSelection}});
   if(!selectionRefused||!selectionUnchanged)throw new Error('Selection foreground denial or fixture preservation failed');
 }
 if(edit){
   const before=JSON.parse(await readFile(join(oracleDir,'state.json'),'utf8'));
   const text='MCP verified A: hello 👋 नमस्ते';
   await cell(`let observed=await fixture.getAXState({emit:false,disableDiffing:true});let fieldLine=observed.split("\\n").find(line=>line.includes("id=fixture.field.A"));if(!fieldLine)throw new Error("Expected window A field");let fieldIndex=Number(/\\[(\\d+)\\]/.exec(fieldLine)[1]);await fixture.setValue(fieldIndex,${JSON.stringify(text)});await fixture.getAXStateAndScreenshot({disableDiffing:true});`,'set-value');
   await cell('observed=await fixture.getAXState({emit:false,disableDiffing:true});let buttonLine=observed.split("\\n").find(line=>line.includes("id=fixture.button.A"));if(!buttonLine)throw new Error("Expected window A button");let buttonIndex=Number(/\\[(\\d+)\\]/.exec(buttonLine)[1]);await fixture.click(buttonIndex);await fixture.getAXState();','click');
   let after;
   for(let attempt=0;attempt<20;attempt++){
     after=JSON.parse(await readFile(join(oracleDir,'state.json'),'utf8'));
     if(after.windows[0].text===text&&after.clicks===before.clicks+1)break;
     await new Promise(resolve=>setTimeout(resolve,50));
   }
   const verified=after.windows[0].text===text&&after.windows[1].text===before.windows[1].text&&after.clicks===before.clicks+1;
   records.push({oracle:{before,after,verified}});
   process.stdout.write(JSON.stringify({oracleVerified:verified,after})+'\n');
   if(!verified)throw new Error('Fixture state oracle did not confirm exact A edit, unchanged B and one click');
 }

}finally{
 await writeFile(join(evidence,'mcp-observation.json'),JSON.stringify(records,null,2)+'\n');
 await client.close();
}

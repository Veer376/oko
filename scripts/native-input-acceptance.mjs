#!/usr/bin/env node
import {globSync} from 'node:fs';
// Explicit opt-in: disposable fixture input and supported clipboard restoration.
import {Client} from '@modelcontextprotocol/sdk/client/index.js';
import {StdioClientTransport} from '@modelcontextprotocol/sdk/client/stdio.js';
import {CuaDriverClient} from 'opensky-cua';
import {readFile,writeFile,mkdir,copyFile,chmod} from 'node:fs/promises';
import {dirname,join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {randomUUID,createHash} from 'node:crypto';
import assert from 'node:assert/strict';
if(!process.argv.includes('--run'))throw new Error('Use --run for signed disposable fixture input and native paste with clipboard_policy restore');
const root=dirname(dirname(fileURLToPath(import.meta.url))),configPath=join(root,'build/fixture-runtime.json'),config=JSON.parse(await readFile(configPath,'utf8'));
const directory=join(root,'research/evidence/native-input',new Date().toISOString().replaceAll(':','-')+'-'+randomUUID());await mkdir(join(directory,'artifacts'),{recursive:true});
const runtimeArtifacts=[...globSync('**/*.js',{cwd:join(root,'dist')}).map(path=>join(root,'dist',path)),...globSync('**/*.js',{cwd:join(root,'vendor/opensky/dist')}).map(path=>join(root,'vendor/opensky/dist',path)),...['package-lock.json','sources.lock.json','patches/opensky-launch-env.patch','vendor/opensky/package-lock.json'].map(path=>join(root,path))];
const artifacts=[];
for(const [index,path] of [...runtimeArtifacts,config.binaryPath,join(root,'build/Companion Native Fixture.app/Contents/MacOS/fixture'),join(root,'build/Companion Native Fixture.app/Contents/Resources/fixture-source.swift'),join(root,'build/Companion Native Fixture.app/Contents/Resources/fixture-build.json'),fileURLToPath(import.meta.url),join(root,'dist/provider.js'),join(root,'dist/dispatch-driver.js'),join(root,'dist/runtime.js'),join(root,'dist/server.js'),join(config.appPath,'Contents/Resources/native-build.json'),join(config.appPath,'Contents/Resources/native-source.patch'),configPath].entries()){
 const snapshot=join(directory,'artifacts',`${index}-${path.split('/').at(-1)}`);await copyFile(path,snapshot);await chmod(snapshot,0o400);artifacts.push({path,snapshot,sha256:createHash('sha256').update(await readFile(snapshot)).digest('hex')});
}
const oracleDir=join(root,'research/evidence/native-fixture'),oracle=async()=>JSON.parse(await readFile(join(oracleDir,'state.json'),'utf8'));
const pause=ms=>new Promise(resolve=>setTimeout(resolve,ms));
const clipboardContents=({changeCount,...content})=>content;
async function waitFor(predicate,label){for(let i=0;i<120;i++){const value=await oracle();if(predicate(value))return value;await pause(50);}throw new Error('Timed out: '+label);}
async function command(action,extra={}){const id=randomUUID();await writeFile(join(oracleDir,'command.json'),JSON.stringify({id,action,window:0,...extra}));return waitFor(s=>s.lastCommand===id&&(action!=='focus'||s.windows[0].key),action);}
const transport=new StdioClientTransport({command:process.execPath,args:[join(root,'dist/server.js')],cwd:root,env:{PATH:process.env.PATH,HOME:process.env.HOME,COMPANION_CUA_BINARY:config.binaryPath,COMPANION_CUA_APP:config.appPath,COMPANION_CUA_HOME:config.homeDir,COMPANION_CUA_SOCKET:config.socket,COMPANION_CUA_NATIVE_TRANSPORT:config.nativeTransport??'cli'},stderr:'pipe'});
const client=new Client({name:'native-input-acceptance',version:'0.1.0'},{capabilities:{}}),records=[],checks=[];
async function cell(code,label){const result=await client.callTool({name:'js',arguments:{code,timeout_ms:30000}},undefined,{timeout:35000});records.push({label,code,result});assert.equal(!!result.isError,false,label);return result;}
const reindex='let state=await app.getAXState({emit:false,disableDiffing:true});let line=state.split("\\n").find(line=>line.includes("id=fixture.field.A"));if(!line)throw new Error("Expected A field");let index=Number(/\\[(\\d+)\\]/.exec(line)[1]);';
let failure,ownedSeed;
try{
 const probe=new CuaDriverClient({binaryPath:config.binaryPath,appPath:config.appPath,socket:config.socket,env:{...process.env,CUA_HOME:config.homeDir},autoStart:false,autoInstall:false,timeoutMs:null});
 let ready=false;
 for(let i=0;i<50;i++){if((await probe.status()).running){ready=true;break;}await pause(100);}
 assert.equal(ready,true,'Already-launched helper must be ready before native acceptance');
 await client.connect(transport);await command('focus');const baseline=await oracle();
 await cell('let app=await cua.getApp("dev.macvoicecompanion.computeruse.fixture");'+reindex,'bind A');
 const seed='Alpha 👋 नमस्ते Omega';await cell(`await app.setValue(index,${JSON.stringify(seed)});`,'seed exact field');await waitFor(s=>s.windows[0].text===seed,'seed');
 await cell(reindex+'await app.selectText(index,"नमस्ते");','UTF-16 select');
 const selected=await waitFor(s=>s.windows[0].selection?.[0]===seed.indexOf('नमस्ते')&&s.windows[0].selection?.[1]==='नमस्ते'.length,'UTF-16 oracle selection');assert.equal(selected.windows[1].text,baseline.windows[1].text);
 checks.push({scenario:'unicode-selection-after-astral-character',status:'pass',after:selected});
 const replacement='शुभ दिन',expected=seed.replace('नमस्ते',replacement);
 await cell('await app.typeText("शुभ दिन");','Unicode type');const typed=await waitFor(s=>s.windows[0].text===expected,'Unicode replacement');assert.equal(typed.windows[1].text,baseline.windows[1].text);
 checks.push({scenario:'unicode-typing-replaces-selected-range',status:'pass',after:typed});
 const caret=typed.windows[0].selection;assert.ok(caret&&caret[1]===0);
 await cell('await app.pressKey("Left");','single arrow key');const keyed=await waitFor(s=>s.windows[0].selection?.[0]===caret[0]-1&&s.windows[0].selection?.[1]===0,'single arrow key selection');assert.equal(keyed.windows[0].text,expected);
 checks.push({scenario:'single-key-target-delivery',status:'pass',after:keyed});
 // Fingerprints are computed by the fixture in a separate process. It retains
 // no clipboard representation values; unsupported/unstable captures refuse.
 const originalClipboard=(await command('clipboardFingerprint')).clipboardFingerprint;assert.equal(originalClipboard.status,'captured');
 let clipboardSeed;
 if(process.argv.includes('--seed-clipboard')){
  assert.equal(originalClipboard.items,0,'Seeded test only starts on a proven empty clipboard');
  clipboardSeed='Companion clipboard fixture '+randomUUID();
  const seeded=await command('seedOwnedTestClipboard',{payload:clipboardSeed,changeCount:originalClipboard.changeCount});assert.equal(seeded.clipboardCleanup,'seeded_owned_test_payload');
  ownedSeed=clipboardSeed;
 }
 const beforeClipboard=clipboardSeed?(await command('clipboardFingerprint')).clipboardFingerprint:originalClipboard;
 if(clipboardSeed){assert.equal(beforeClipboard.items,2);assert.ok(beforeClipboard.representations>=3);}
 await cell(reindex+`await app.selectText(index,${JSON.stringify(expected)});`,'select entire field for paste');
 const paste='Paste verified 👋 नमस्ते';await cell(`await app.paste(${JSON.stringify(paste)});`,'native paste with restoration');
 const pasted=await waitFor(s=>s.windows[0].text===paste,'paste content');assert.equal(pasted.windows[1].text,baseline.windows[1].text);
 const afterClipboard=(await command('clipboardFingerprint')).clipboardFingerprint;assert.deepEqual(clipboardContents(afterClipboard),clipboardContents(beforeClipboard),'Supported clipboard representations must match before/after');
 checks.push({scenario:'compound-native-paste-restores-supported-clipboard',status:'pass',beforeClipboard,afterClipboard,after:pasted});
 if(clipboardSeed){
  const cleanup=await command('clearOwnedTestClipboard',{payload:clipboardSeed,changeCount:afterClipboard.changeCount});assert.equal(cleanup.clipboardCleanup,'cleared_owned_test_payload');
  const restored=(await command('clipboardFingerprint')).clipboardFingerprint;assert.deepEqual(clipboardContents(restored),clipboardContents(originalClipboard));
  ownedSeed=undefined;
  checks.push({scenario:'fixture-owned-seed-cleanup-restores-original-empty-clipboard',status:'pass',restored});
 }
}catch(error){failure=String(error.stack??error);process.exitCode=1;}
finally{
 if(ownedSeed){
  try{
   const fingerprint=(await command('clipboardFingerprint')).clipboardFingerprint;
   const cleanup=await command('clearOwnedTestClipboard',{payload:ownedSeed,changeCount:fingerprint.changeCount});
   records.push({label:'owned seed cleanup after failure',status:cleanup.clipboardCleanup});
  }catch(error){records.push({label:'owned seed cleanup unconfirmed',error:String(error)});}
 }
 await client.close();
 const report={date:new Date().toISOString(),seededClipboard:process.argv.includes('--seed-clipboard'),checks,artifacts,...(failure?{failure}:{}),limitations:['One host and native AppKit text field','Seeded clipboard covers two text items and UTF-8/UTF-16 representations; hashes contain no user clipboard values','No rich-style, newer-writer live race, held-input or scroll/drag acceptance']};
 await writeFile(join(directory,'report.json'),JSON.stringify(report,null,2)+'\n');await writeFile(join(directory,'transcript.json'),JSON.stringify(records,null,2)+'\n');await writeFile(join(root,'research/native-input-acceptance.json'),JSON.stringify({...report,evidence:directory},null,2)+'\n');
 process.stdout.write(JSON.stringify({checks:checks.map(c=>({scenario:c.scenario,status:c.status})),failure,evidence:directory})+'\n');
}

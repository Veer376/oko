#!/usr/bin/env node
import {globSync} from 'node:fs';
// Explicit opt-in: two isolated MCP processes, shared helper, disposable fixture only.
import {Client} from '@modelcontextprotocol/sdk/client/index.js';
import {StdioClientTransport} from '@modelcontextprotocol/sdk/client/stdio.js';
import {readFile,writeFile,readdir,mkdir,access,copyFile,chmod} from 'node:fs/promises';
import {dirname,join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {randomUUID,createHash} from 'node:crypto';
import assert from 'node:assert/strict';
if(!process.argv.includes('--run'))throw new Error('Use --run to operate only the signed disposable fixture');
const root=dirname(dirname(fileURLToPath(import.meta.url)));
const configPath=join(root,'build/fixture-runtime.json'),config=JSON.parse(await readFile(configPath,'utf8'));
const directory=join(root,'research/evidence/native-multi-client',new Date().toISOString().replaceAll(':','-')+'-'+randomUUID());
await mkdir(join(directory,'artifacts'),{recursive:true});
const runtimeArtifacts=[...globSync('**/*.js',{cwd:join(root,'dist')}).map(path=>join(root,'dist',path)),...globSync('**/*.js',{cwd:join(root,'vendor/opensky/dist')}).map(path=>join(root,'vendor/opensky/dist',path)),...['package-lock.json','sources.lock.json','patches/opensky-launch-env.patch','vendor/opensky/package-lock.json'].map(path=>join(root,path))];
const artifacts=[];
for(const [index,path] of [...runtimeArtifacts,config.binaryPath,join(root,'build/Companion Native Fixture.app/Contents/MacOS/fixture'),join(root,'build/Companion Native Fixture.app/Contents/Resources/fixture-source.swift'),join(root,'build/Companion Native Fixture.app/Contents/Resources/fixture-build.json'),fileURLToPath(import.meta.url),join(root,'dist/provider.js'),join(root,'dist/dispatch-driver.js'),join(root,'dist/runtime.js'),join(root,'dist/server.js'),join(config.appPath,'Contents/Resources/native-build.json'),join(config.appPath,'Contents/Resources/native-source.patch'),configPath].entries()){
 const snapshot=join(directory,'artifacts',`${index}-${path.split('/').at(-1)}`);await copyFile(path,snapshot);await chmod(snapshot,0o400);
 artifacts.push({path,snapshot,sha256:createHash('sha256').update(await readFile(snapshot)).digest('hex')});
}
const oracleDir=join(root,'research/evidence/native-fixture');
const oracle=async()=>JSON.parse(await readFile(join(oracleDir,'state.json'),'utf8'));
const pause=ms=>new Promise(resolve=>setTimeout(resolve,ms));
async function waitFor(read,predicate,label){for(let i=0;i<120;i++){const value=await read();if(predicate(value))return value;await pause(50);}throw new Error('Timed out: '+label);}
const clientsPath=join(config.homeDir,'clients');
const directories=async()=>{try{return new Set(await readdir(clientsPath));}catch(error){if(error.code==='ENOENT')return new Set();throw error;}};
const records=[],checks=[],clients=[];
async function connect(name){
 const transport=new StdioClientTransport({command:process.execPath,args:[join(root,'dist/server.js')],cwd:root,env:{PATH:process.env.PATH,HOME:process.env.HOME,COMPANION_CUA_BINARY:config.binaryPath,COMPANION_CUA_APP:config.appPath,COMPANION_CUA_HOME:config.homeDir,COMPANION_CUA_SOCKET:config.socket,COMPANION_CUA_NATIVE_TRANSPORT:config.nativeTransport??'cli'},stderr:'pipe'});
 const client=new Client({name,version:'0.1.0'},{capabilities:{}});await client.connect(transport);clients.push(client);return client;
}
async function cell(client,code,label){const result=await client.callTool({name:'js',arguments:{code,timeout_ms:30000}},undefined,{timeout:35000});records.push({label,code,result});assert.equal(!!result.isError,false,label);return result;}
const bind='let app=await cua.getApp("dev.macvoicecompanion.computeruse.fixture");let state=await app.getAXState({emit:false,disableDiffing:true});let line=state.split("\\n").find(line=>line.includes("id=fixture.field.A"));if(!line)throw new Error("Expected A field");let index=Number(/\\[(\\d+)\\]/.exec(line)[1]);';
async function newDirectory(before,label){const names=await directories(),added=[...names].filter(name=>!before.has(name));assert.equal(added.length,1,label);return join(clientsPath,added[0]);}
let failure;
try{
 const id=randomUUID();await writeFile(join(oracleDir,'command.json'),JSON.stringify({id,action:'focus',window:0}));await waitFor(oracle,s=>s.lastCommand===id&&s.windows[0].key,'fixture A key');
 const baseline=await oracle();
 const beforeA=await directories(),a=await connect('multi-client-A');await cell(a,bind,'A bind');const stateA=await newDirectory(beforeA,'A private directory');
 const beforeB=await directories(),b=await connect('multi-client-B');await cell(b,bind,'B bind');const stateB=await newDirectory(beforeB,'B private directory');assert.notEqual(stateA,stateB);
 const reset=await a.callTool({name:'js_reset',arguments:{}});records.push({label:'reset A',result:reset});assert.equal(!!reset.isError,false);
 await waitFor(directories,names=>!names.has(stateA.split('/').at(-1)),'A exact cache cleanup');await access(stateB);
 const bMarker='Independent B client '+randomUUID();await cell(b,`await app.setValue(index,${JSON.stringify(bMarker)});`,'B retained binding after A reset');
 const afterB=await waitFor(oracle,s=>s.windows[0].text===bMarker,'B edit');assert.equal(afterB.windows[1].text,baseline.windows[1].text);
 checks.push({scenario:'reset-one-client-preserves-other-binding-and-cache',status:'pass',stateA,stateB,after:afterB});
 const beforeFresh=await directories();await cell(a,bind,'A fresh binding');const freshA=await newDirectory(beforeFresh,'A replacement directory');assert.notEqual(freshA,stateA);assert.notEqual(freshA,stateB);
 const aMarker='Fresh A client '+randomUUID();await cell(a,`await app.setValue(index,${JSON.stringify(aMarker)});`,'fresh A edit');
 await waitFor(oracle,s=>s.windows[0].text===aMarker,'A edit');
 await b.close();await waitFor(directories,names=>!names.has(stateB.split('/').at(-1)),'B exact cache cleanup');await access(freshA);
 await cell(a,'await app.getAXState({emit:false,disableDiffing:true});','A retained observation after B close');
 const final=await oracle();assert.equal(final.windows[0].text,aMarker);assert.equal(final.windows[1].text,baseline.windows[1].text);
 checks.push({scenario:'close-one-client-preserves-fresh-other-generation',status:'pass',freshA,after:final});
 await a.close();await waitFor(directories,names=>!names.has(freshA.split('/').at(-1)),'A final exact cleanup');
}catch(error){failure=String(error.stack??error);process.exitCode=1;}
finally{
 await Promise.allSettled(clients.map(client=>client.close()));
 const report={date:new Date().toISOString(),checks,artifacts,...(failure?{failure}:{}),limitations:['Single host and disposable AppKit fixture','Sequential client mutations; no live concurrent queue or lost-reply test','Random compatibility session labels do not establish authenticated cross-client authorization']};
 await writeFile(join(directory,'report.json'),JSON.stringify(report,null,2)+'\n');await writeFile(join(directory,'transcript.json'),JSON.stringify(records,null,2)+'\n');
 await writeFile(join(root,'research/native-multi-client-acceptance.json'),JSON.stringify({...report,evidence:directory},null,2)+'\n');
 process.stdout.write(JSON.stringify({checks:checks.map(c=>({scenario:c.scenario,status:c.status})),failure,evidence:directory})+'\n');
}

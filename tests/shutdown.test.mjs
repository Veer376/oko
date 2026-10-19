import test from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { mkdtemp, writeFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
const root=process.cwd();
const failure='Native cleanup unconfirmed during shutdown; effects may remain unknown';
function child(t,args,env={}){
 const process=spawn(globalThis.process.execPath,['--unhandled-rejections=strict',...args],{cwd:root,env:{...globalThis.process.env,...env},stdio:['pipe','pipe','pipe']});
 let stdout='',stderr='';process.stdout.on('data',data=>stdout+=data);process.stderr.on('data',data=>stderr+=data);
 const exit=new Promise(resolve=>process.once('close',(code,signal)=>resolve({code,signal,stdout,stderr})));
 t.after(()=>{if(process.exitCode===null)process.kill('SIGKILL');});
 return {process,exit,async message(id){const end=Date.now()+10000;while(Date.now()<end){for(const line of stdout.trim().split('\n')){if(!line)continue;const data=JSON.parse(line);if(data.id===id)return data;}await new Promise(resolve=>setTimeout(resolve,10));}throw new Error('MCP response timeout');}};
}
test('transport-close cleanup rejection is handled once and stderr omits provider details',async t=>{
 const module=pathToFileURL(join(root,'dist/server.js')).href;
 const transport=pathToFileURL(join(root,'node_modules/@modelcontextprotocol/sdk/dist/esm/inMemory.js')).href;
 const source=`import {createServer} from ${JSON.stringify(module)};import {InMemoryTransport} from ${JSON.stringify(transport)};
 let calls=0;const {server,closeRuntime}=createServer({async call(){},async close(){++calls;throw new Error('SECRET_NATIVE_DETAIL');}});
 const [left,right]=InMemoryTransport.createLinkedPair();await server.connect(right);await right.close();
 await closeRuntime().catch(()=>{});if(calls!==1)throw new Error('duplicate cleanup');`;
 const running=child(t,['--input-type=module','--eval',source]);running.process.stdin.end();
 const result=await running.exit;assert.equal(result.code,1);assert.equal(result.signal,null);assert.equal(result.stdout,'');
 assert.equal(result.stderr,failure+'\n');
});
test('unsettled transport cleanup cannot naturally exit with a success code',async t=>{
 const module=pathToFileURL(join(root,'dist/server.js')).href;
 const transport=pathToFileURL(join(root,'node_modules/@modelcontextprotocol/sdk/dist/esm/inMemory.js')).href;
 const source=`import {createServer} from ${JSON.stringify(module)};import {InMemoryTransport} from ${JSON.stringify(transport)};
 const {server}=createServer({async call(){},close(){return new Promise(()=>{});}});
 const [left,right]=InMemoryTransport.createLinkedPair();await server.connect(right);await right.close();`;
 const running=child(t,['--input-type=module','--eval',source]);running.process.stdin.end();
 const result=await running.exit;assert.equal(result.code,1);assert.equal(result.stdout,'');assert.equal(result.stderr,'');
});
for(const trigger of ['eof','SIGTERM','SIGINT'])for(const confirmed of [true,false])test(`${trigger} waits for exact native cleanup and exits ${confirmed?'successfully':'nonzero on unconfirmed cleanup'}`,async t=>{
 const home=await mkdtemp(join(tmpdir(),'companion-shutdown-'));t.after(()=>rm(home,{recursive:true,force:true}));
 const binary=join(home,'native-fixture.mjs');
 await writeFile(binary,`#!/usr/bin/env node
const args=process.argv.slice(2);
if(args[0]==='--version')console.log('opensky-driver fixture');
else if(args[0]==='--opensky-driver-identity')console.log(JSON.stringify({product:'opensky-driver',protocolVersion:1}));
else if(args[0]==='status')console.log('running');
else if(args[0]==='call'){const tool=args[2],payload=JSON.parse(args[3]);
 if(tool==='end_session'){await new Promise(resolve=>setTimeout(resolve,50));console.log(JSON.stringify({structuredContent:{session:payload.session,active:${!confirmed},detail:'SECRET_NATIVE_DETAIL'}}));}
 else console.log(JSON.stringify({structuredContent:[]}));
}else process.exit(1);
`,{mode:0o755});
 const running=child(t,[join(root,'dist/server.js')],{COMPANION_CUA_BINARY:binary,COMPANION_CUA_APP:join(home,'unused.app'),COMPANION_CUA_HOME:home});
 const send=message=>running.process.stdin.write(JSON.stringify(message)+'\n');
 send({jsonrpc:'2.0',id:1,method:'initialize',params:{protocolVersion:'2024-11-05',capabilities:{},clientInfo:{name:'shutdown-test',version:'1'}}});
 assert.ok((await running.message(1)).result);
 send({jsonrpc:'2.0',method:'notifications/initialized'});
 send({jsonrpc:'2.0',id:2,method:'tools/call',params:{name:'js',arguments:{code:'await cua.listApps()'}}});
 const called=await running.message(2);assert.equal(called.result?.isError,undefined,JSON.stringify(called));
 if(trigger==='eof')running.process.stdin.end();else running.process.kill(trigger);
 const result=await running.exit;
 assert.equal(result.code,confirmed?0:1);assert.equal(result.signal,null);
 assert.equal(result.stderr,confirmed?'':failure+'\n');
 assert.equal(result.stderr.includes('SECRET_NATIVE_DETAIL'),false);
 // Native/shutdown diagnostics must not corrupt the MCP stream.
 assert.ok(result.stdout.trim().split('\n').every(line=>JSON.parse(line).jsonrpc==='2.0'));
});

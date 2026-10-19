import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,writeFile,readFile,rm} from 'node:fs/promises';
import {join} from 'node:path';
import {tmpdir} from 'node:os';
import {OpenSkyProvider} from '../dist/provider.js';
import {Runtime} from '../dist/runtime.js';
for(const [name,output] of [['empty',''],['non-JSON','CLI diagnostic without a reply'],['truncated','{"effect":'],['empty-object','{}']])test(`actual CLI ${name} reply after mutation remains unknown without replay`,async t=>{
 const homeDir=await mkdtemp(join(tmpdir(),'companion-lost-reply-'));t.after(()=>rm(homeDir,{recursive:true,force:true}));
 const binaryPath=join(homeDir,'native-fixture.mjs'),log=join(homeDir,'calls.ndjson'),counter=join(homeDir,'effects');
 const window={pid:123,window_id:1,is_on_screen:true,on_current_space:true,layer:0,title:'Fixture',frame:{x:0,y:0,width:400,height:300}};
 const field={element_index:8,element_token:'snapshot:8',role:'AXTextField',value:'Before',settable:true,enabled:true};
 const observation={pid:123,window_id:1,snapshot_id:'snapshot',tree_markdown:'[8] AXTextField Before',elements:[field],frame:window.frame};
 await writeFile(binaryPath,`#!/usr/bin/env node
import {appendFileSync,readFileSync,writeFileSync,existsSync} from 'node:fs';
const argv=process.argv.slice(2);
if(argv[0]==='--version')console.log('opensky-driver fixture');
else if(argv[0]==='--opensky-driver-identity')console.log(JSON.stringify({product:'opensky-driver',protocolVersion:1}));
else if(argv[0]==='status')console.log('running');
else if(argv[0]==='call'){
 const tool=argv[2],args=JSON.parse(argv[3]);appendFileSync(${JSON.stringify(log)},JSON.stringify({tool,session:args.session})+'\\n');
 if(tool==='set_value'){
  const path=${JSON.stringify(counter)};writeFileSync(path,String((existsSync(path)?Number(readFileSync(path,'utf8')):0)+1));
  process.stdout.write(${JSON.stringify(output)});
 }else{
  const value=tool==='list_apps'?[{name:'Fixture',bundle_id:'fixture.app',pid:123,running:true}]:tool==='list_windows'?{windows:[${JSON.stringify(window)}]}:tool==='get_window_state'?${JSON.stringify(observation)}:tool==='end_session'?{session:args.session,active:false}:null;
  if(value===null)throw new Error('Unexpected tool '+tool);console.log(JSON.stringify(value));
 }
}else process.exit(1);
`,{mode:0o755});
 const provider=new OpenSkyProvider({binaryPath,appPath:join(homeDir,'unused.app'),homeDir}),runtime=new Runtime(provider);t.after(()=>runtime.close());
 const result=await runtime.execute('let app=await cua.getApp("Fixture");await app.setValue(8,"After")');
 assert.equal(result.isError,true);assert.equal(result.structuredContent.outcome,'unknown');assert.equal(result.structuredContent.nativeCalls.at(-1).outcome,'unknown');
 assert.match(result.content.at(-1).text,/reply missing or malformed/);
 assert.equal(await readFile(counter,'utf8'),'1','Mutation was sent exactly once before the lost reply');
 const later=await runtime.execute('nodeRepl.write("subsequent cell")');assert.equal(later.isError,undefined);
 assert.equal(await readFile(counter,'utf8'),'1','Neither error handling nor next cell may replay');
 const stale=await runtime.execute('await app.setValue(8,"Another value")');assert.equal(stale.isError,true);assert.equal(stale.structuredContent.outcome,'failed');
 assert.equal(await readFile(counter,'utf8'),'1','Malformed transport fences even explicitly requested input until reset cleanup');
 await runtime.close();
 const calls=(await readFile(log,'utf8')).trim().split('\n').map(line=>JSON.parse(line));
 assert.equal(calls.filter(call=>call.tool==='set_value').length,1);assert.equal(calls.some(call=>call.tool==='start_session'),false);
 const cleanup=calls.filter(call=>call.tool==='end_session');assert.equal(cleanup.length,1);assert.equal(cleanup[0].session,calls[0].session);
});

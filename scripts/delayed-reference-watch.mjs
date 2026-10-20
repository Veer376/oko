import {readFile,open,writeFile,chmod} from 'node:fs/promises';
import {execFileSync} from 'node:child_process';
import {join} from 'node:path';
import {createHash,randomUUID} from 'node:crypto';
const root=process.cwd(),side='reference',rollout=process.argv[2];
if(!rollout)throw new Error('Exact current transcript required');
const context=JSON.parse(await readFile(join(root,'build/delayed-discovery-current.json'),'utf8'));
const code=context.trials[side].operation;
const attempt=randomUUID();const source=await readFile(new URL(import.meta.url));const destination=join(context.out,'reference-watcher-'+attempt+'.mjs');await writeFile(destination,source);await chmod(destination,0o400);
await writeFile(join(context.out,'reference-watcher-provenance-'+attempt+'.json'),JSON.stringify({sha256:createHash('sha256').update(source).digest('hex'),rollout,scope:'Watches exact existing reference tool result and automatically finishes observation; never issues or retries input'},null,2));
execFileSync(process.execPath,[join(root,'scripts/delayed-discovery.mjs'),'arm',side],{stdio:['ignore','ignore','inherit']});
console.log(JSON.stringify({watching:true,operation:code}));
let offset=0,tail='',callID=null,found=false;const deadline=Date.now()+20000;
while(Date.now()<deadline&&!found){
 const file=await open(rollout,'r');
 try{const stat=await file.stat();if(stat.size<offset)throw new Error('Transcript truncated');if(stat.size>offset){const data=Buffer.alloc(stat.size-offset);await file.read(data,0,data.length,offset);offset=stat.size;tail+=data.toString('utf8');const lines=tail.split('\n');tail=lines.pop();for(const line of lines){const row=JSON.parse(line),v=row.payload;if(row.type!=='response_item')continue;if(v?.type==='function_call'&&v.namespace==='mcp__cua_repl'&&v.name==='js'&&JSON.parse(v.arguments).code.trim()===code.trim()){if(callID)throw new Error('Repeated reference operation');callID=v.call_id;}if(v?.type==='function_call_output'&&callID&&v.call_id===callID)found=true;}}}finally{await file.close();}
 if(!found)await new Promise(r=>setTimeout(r,50));
}
if(!found)throw new Error('No exact reference completion before deadline; retain trial, do not retry');
const report=execFileSync(process.execPath,[join(root,'scripts/delayed-discovery.mjs'),'finish-reference',side,rollout],{encoding:'utf8',maxBuffer:2*1024*1024});console.log(report);

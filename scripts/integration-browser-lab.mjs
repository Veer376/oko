#!/usr/bin/env node
// Disposable local target-side oracle for signed Companion acceptance.
import {createServer} from 'node:http';
import {writeFile,mkdir} from 'node:fs/promises';
import {randomUUID} from 'node:crypto';
const root=process.argv[2];if(!root)throw Error('Explicit disposable output directory required');await mkdir(root,{recursive:true});
const id=randomUUID(),events=[];
const server=createServer(async(req,res)=>{
 if(req.url!==`/${id}`&&req.url!==`/${id}/event`){res.writeHead(404);res.end();return;}
 if(req.method==='POST'){
  let data='';for await(const chunk of req){data+=chunk;if(data.length>4096){res.writeHead(413);res.end();return;}}
  const value=JSON.parse(data);events.push({at:Date.now(),kind:value.kind,value:value.value,cookiePresent:(req.headers.cookie??'').includes('CompanionIntegration=present')});await writeFile(root+'/events.json',JSON.stringify(events,null,2));res.end('ok');return;
 }
 res.setHeader('Set-Cookie','CompanionIntegration=present; HttpOnly; SameSite=Strict; Path=/');res.setHeader('Content-Type','text/html');res.end(`<!doctype html><title>Companion Integration Fixture</title><h1>Companion Integration Fixture</h1><label>Draft<input id="draft"></label><button id="add">Add</button><output id="count" aria-label="Count">0</output><script>let n=0;const send=(kind,value)=>fetch(location.pathname+'/event',{method:'POST',body:JSON.stringify({kind,value})});draft.oninput=()=>send('draft',draft.value);add.onclick=()=>{document.getElementById('count').textContent=++n;send('count',n)};</script>`);
});
await new Promise(r=>server.listen(0,'127.0.0.1',r));const url=`http://127.0.0.1:${server.address().port}/${id}`;await writeFile(root+'/context.json',JSON.stringify({pid:process.pid,url}));console.log(url);
process.once('SIGTERM',()=>server.close());

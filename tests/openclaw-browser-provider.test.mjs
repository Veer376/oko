import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,writeFile,chmod,symlink,readFile,rm} from 'node:fs/promises';
import {OpenClawBrowserProvider} from '../dist/openclaw-browser-provider.js';
import {Runtime} from '../dist/runtime.js';
import {DiagnosticJournal} from '../dist/diagnostics.js';
const context=controller=>({operationId:'openclaw-test',generation:0,signal:(controller??new AbortController()).signal});
const text=r=>r.content.filter(c=>c.type==='text').map(c=>c.text).join('\n');
async function fixture(t){
 const root=await mkdtemp('/private/tmp/openclaw-provider-test-'),tokenFile=root+'/token';await writeFile(tokenFile,'x'.repeat(64),{mode:0o600});
 const calls=[],tabs=[{targetId:'raw-target-A',title:'Same',url:'https://fixture.test/same'},{targetId:'raw-target-B',title:'Same',url:'https://fixture.test/same'}];let hook;
 const transport=async(url,options)=>{calls.push({url:new URL(url),...options,body:options.body?JSON.parse(options.body):undefined});const response=await hook?.(calls.at(-1));if(response)return response;
  const path=new URL(url).pathname,target=new URL(url).searchParams.get('targetId');return Response.json(path==='/tabs'?{tabs}:path==='/snapshot'?{targetId:target,snapshot:'- textbox "Name" [ref=e1]\n- button "Save" [ref=e2]',refs:{e1:{role:'textbox',name:'Name'},e2:{role:'button',name:'Save'}}}:{ok:true});
 };
 const config={baseURL:'http://127.0.0.1:12345',tokenFile,profile:'chrome',version:'2026.10.8'};const provider=new OpenClawBrowserProvider(config,transport);
 t.after(async()=>{await provider.close().catch(()=>{});await rm(root,{recursive:true,force:true});});
 return {provider,config,calls,tabs,root,hook(value){hook=value;}};
}
async function bind(f,index=0){const list=await f.provider.call({operation:'tabs',browser:'chrome'},context());return f.provider.call({operation:'bind',tab:list[index].id},context());}
const click=(p,tab,ref='e2',c=context())=>p.call({operation:'openclaw',request:{action:'click',tab:tab.id,document:tab.document,ref}},c);
test('prototype requires explicit numeric-loopback service, private token and pin',()=>{
 for(const baseURL of ['https://example.test','http://localhost:12','http://127.0.0.1:12/path','http://user:password@127.0.0.1:12'])assert.throws(()=>new OpenClawBrowserProvider({baseURL,tokenFile:'/tmp/token',profile:'chrome',version:'2026.10.8'}));
});
test('configured app scope refuses Chrome before connecting',async t=>{const f=await fixture(t),p=new OpenClawBrowserProvider({...f.config,selectedApps:['com.apple.TextEdit']},async()=>{throw Error('Must not connect');});assert.deepEqual(await p.call({operation:'list'},context()),[]);await assert.rejects(p.call({operation:'tabs',browser:'chrome'},context()),/outside/);await p.close();});
test('tab identity remains distinct with identical URL and title; every request binds profile',async t=>{const f=await fixture(t),a=await bind(f),b=await bind(f,1);assert.notEqual(a.id,b.id);await click(f.provider,b);const call=f.calls.at(-1);assert.equal(call.body.targetId,'raw-target-B');assert.equal(call.body.kind,'click');assert.equal(call.url.searchParams.get('profile'),'chrome');assert.equal(call.redirect,'error');assert.equal(call.headers.Authorization,'Bearer '+'x'.repeat(64));});
test('no current-tab inference or Playwright fallback is offered',async t=>{const f=await fixture(t);await assert.rejects(f.provider.call({operation:'acquire',browser:'chrome',selection:'current'},context()),/focused/);assert.equal(f.calls.length,0);const d=await f.provider.call({operation:'select',id:'chrome'},context());assert.equal(d.capabilities.currentTab,false);assert.equal(d.capabilities.playwright,false);});
test('old snapshot and foreign refs refuse before action dispatch',async t=>{const f=await fixture(t),a=await bind(f);const fresh=await f.provider.call({operation:'openclaw',request:{action:'snapshot',tab:a.id}},context());const before=f.calls.length;await assert.rejects(click(f.provider,a),/Old OpenClaw observation/);await assert.rejects(click(f.provider,fresh,'e999'),/Reference/);assert.equal(f.calls.length,before);});
test('a disappeared tab cannot be rebound by matching duplicate URL',async t=>{const f=await fixture(t),a=await bind(f);f.tabs.shift();await assert.rejects(f.provider.call({operation:'bind',tab:a.id},context()),/Unknown exact/);assert.equal(f.calls.filter(c=>c.method!=='GET').length,0);});
test('persistent evaluator exposes an explicit ref API and retains state between cells',async t=>{const f=await fixture(t),runtime=new Runtime({async call(){return[]},async revoke(){},async close(){}},undefined,f.provider);try{const a=await runtime.execute('var browser=await cua.getBrowser({id:"chrome"});var rows=await browser.tabs.list();var tab=await browser.tabs.get(rows[1].id);var state=await tab.getState({emit:false});var saved=42;nodeRepl.write(typeof tab.playwright);');assert.equal(a.isError,undefined,text(a));assert.equal(a.content.at(-1).text,'undefined');const b=await runtime.execute('await tab.click("e2");nodeRepl.write(saved);');assert.equal(b.isError,undefined,text(b));assert.equal(b.content.at(-1).text,'42');assert.equal(f.calls.at(-1).body.targetId,'raw-target-B');}finally{await runtime.close();}});
test('private credential validation rejects public file and symlink',async t=>{const f=await fixture(t);await chmod(f.config.tokenFile,0o644);await assert.rejects(f.provider.call({operation:'tabs',browser:'chrome'},context()),/Private owned/);await chmod(f.config.tokenFile,0o600);const link=f.root+'/link';await symlink(f.config.tokenFile,link);const p=new OpenClawBrowserProvider({...f.config,tokenFile:link},async()=>{throw Error('Must not connect')});await assert.rejects(p.call({operation:'tabs',browser:'chrome'},context()));await p.close();assert.equal(f.calls.length,0);});
test('interrupted mutation has no cleanup acknowledgement and cannot silently hand off',async t=>{const f=await fixture(t),tab=await bind(f);let enter;const entered=new Promise(r=>enter=r);f.hook(call=>{if(call.method==='POST')return new Promise((_,reject)=>{enter();call.signal.addEventListener('abort',()=>reject(Error('aborted')),{once:true});});});const work=click(f.provider,tab),failed=assert.rejects(work,/unknown/);await entered;await assert.rejects(f.provider.revoke(),/cleanup unconfirmed/);await failed;const count=f.calls.length;await assert.rejects(f.provider.call({operation:'tabs',browser:'chrome'},context()),/fenced/);assert.equal(f.calls.length,count);assert.equal(f.calls.filter(c=>c.url.pathname==='/stop').length,0);});
test('cancelled observation clears bindings without claiming remote mutation',async t=>{const f=await fixture(t);let enter;const entered=new Promise(r=>enter=r);f.hook(call=>new Promise((_,reject)=>{enter();call.signal.addEventListener('abort',()=>reject(Error('aborted')),{once:true});}));const work=f.provider.call({operation:'tabs',browser:'chrome'},context()),failed=assert.rejects(work);await entered;await f.provider.revoke();await failed;f.hook(undefined);assert.equal((await f.provider.call({operation:'tabs',browser:'chrome'},context())).length,2);});
test('upstream authentication refusal is no-dispatch; unknown server failure fences',async t=>{const f=await fixture(t),tab=await bind(f);f.hook(call=>call.method==='POST'?Response.json({error:'private detail'},{status:401}):undefined);await assert.rejects(click(f.provider,tab),/401/);const fresh=await f.provider.call({operation:'openclaw',request:{action:'snapshot',tab:tab.id}},context());f.hook(call=>call.method==='POST'?Response.json({error:'private detail'},{status:500}):undefined);await assert.rejects(click(f.provider,fresh),e=>/unknown/.test(e.message)&&!e.message.includes('private detail'));await assert.rejects(f.provider.revoke(),/unconfirmed/);});
test('malformed successful creation retains uncertainty instead of allowing replay',async t=>{const f=await fixture(t);f.hook(()=>Response.json({ok:true}));await assert.rejects(f.provider.call({operation:'new',browser:'chrome',url:'https://fixture.test/'},context()),/identity unavailable/);await assert.rejects(f.provider.revoke(),/unconfirmed/);assert.equal(f.calls.length,1);});
test('buffer upload preserves basename and cleans its owned staging directory',async t=>{const f=await fixture(t),tab=await bind(f);let path;f.hook(async call=>{if(call.url.pathname==='/hooks/file-chooser'){path=call.body.paths[0];assert.ok(path.endsWith('/hello.txt'));assert.equal(await readFile(path,'utf8'),'hello नमस्ते');return Response.json({ok:true});}});await f.provider.call({operation:'openclaw',request:{action:'upload',tab:tab.id,document:tab.document,ref:'e1',file:{name:'hello.txt',mimeType:'text/plain',bytes:[...Buffer.from('hello नमस्ते')]}}},context());await f.provider.revoke();await assert.rejects(readFile(path),{code:'ENOENT'});});

test('frame snapshots explicitly request role refs instead of incompatible aria defaults',async t=>{const f=await fixture(t),tab=await bind(f);await f.provider.call({operation:'openclaw',request:{action:'snapshot',tab:tab.id,frame:'iframe'}},context());assert.equal(f.calls.at(-1).url.searchParams.get('refs'),'role');assert.equal(f.calls.at(-1).url.searchParams.get('frame'),'iframe');});


test('exclusive owned service uses supported profile retirement and permits a fresh generation',async t=>{
 const f=await fixture(t);let stop=0;
 const transport=async(url,options)=>{const path=new URL(url).pathname;if(path==='/')return Response.json({driver:'extension',attachOnly:true});if(path==='/stop'){stop++;return Response.json({ok:true,stopped:true,profile:'chrome'});}return Response.json({tabs:f.tabs});};
 const p=new OpenClawBrowserProvider({...f.config,retirementMode:'exclusive-profile'},transport);
 const first=await p.call({operation:'tabs',browser:'chrome'},context());await p.revoke();assert.equal(stop,1);const next=await p.call({operation:'tabs',browser:'chrome'},context());assert.notEqual(first[0].id,next[0].id);await p.close();
});
test('owned service never stops managed Chrome and retains unverified cleanup fence',async t=>{
 const f=await fixture(t);let stops=0;const p=new OpenClawBrowserProvider({...f.config,retirementMode:'exclusive-profile'},async(url,options)=>{const path=new URL(url).pathname;if(path==='/')return Response.json({driver:'openclaw',attachOnly:false});if(path==='/stop')stops++;return Response.json({tabs:f.tabs});});
 await p.call({operation:'tabs',browser:'chrome'},context());await assert.rejects(p.revoke(),/attach-only/);await assert.rejects(p.call({operation:'list'},context()),/fenced/);assert.equal(stops,0);
});


test('owned retirement drains an aborted mutation before clearing its uncertainty',async t=>{
 const f=await fixture(t);let entered,release,stop=0;
 const admitted=new Promise(r=>entered=r),settle=new Promise(r=>release=r);
 const p=new OpenClawBrowserProvider({...f.config,retirementMode:'exclusive-profile'},async(url,options)=>{
  const path=new URL(url).pathname;
  if(path==='/')return Response.json({driver:'extension',attachOnly:true});
  if(path==='/stop'){stop++;setTimeout(release,10);return Response.json({ok:true,stopped:true,profile:'chrome'});}
  if(path==='/act'){entered();await settle;throw Error('late aborted request');}
  return path==='/snapshot'?Response.json({refs:{e2:{role:'button',name:'Save'}}}):Response.json({tabs:f.tabs});
 });
 const rows=await p.call({operation:'tabs',browser:'chrome'},context()),tab=await p.call({operation:'bind',tab:rows[0].id},context());
 const failed=assert.rejects(click(p,tab),/unknown/);await admitted;await p.revoke();await failed;
 assert.equal(stop,1);assert.equal((await p.call({operation:'tabs',browser:'chrome'},context())).length,2);await p.close();
});
test('unverified owned cleanup fences admission until a verified cleanup retry',async t=>{
 const f=await fixture(t);let verified=false;
 const p=new OpenClawBrowserProvider({...f.config,retirementMode:'exclusive-profile'},async(url)=>{
  const path=new URL(url).pathname;
  if(path==='/')return Response.json({driver:'extension',attachOnly:true});
  if(path==='/stop')return Response.json({ok:true,stopped:verified,profile:'chrome'});
  return Response.json({tabs:f.tabs});
 });
 await p.call({operation:'tabs',browser:'chrome'},context());await assert.rejects(p.revoke(),/receipt unverified/);
 await assert.rejects(p.call({operation:'tabs',browser:'chrome'},context()),/fenced/);
 verified=true;await p.revoke();assert.equal((await p.call({operation:'tabs',browser:'chrome'},context())).length,2);await p.close();
});

test('admitted service input preserves action diagnostics and truthful delivery after a later JS error',async t=>{
 const f=await fixture(t),journal=new DiagnosticJournal(f.root+'/diagnostics',{runtimeBuild:'a'.repeat(64),configuredNativeBuild:'b'.repeat(64)});
 const runtime=new Runtime({async call(){return[]},async revoke(){},async close(){}},journal,f.provider);
 try{
  assert.equal((await runtime.execute('var browser=await cua.getBrowser({id:"chrome"});var rows=await browser.tabs.list();var tab=await browser.tabs.get(rows[0].id);')).isError,undefined);
  const input=await runtime.execute('await tab.type("e1","SECRET_PAGE_VALUE");throw Error("later evaluation failure");');
  assert.equal(input.structuredContent.error.delivery,'dispatched');assert.equal(input.structuredContent.browserCalls[0].action,'type');
  const read=await runtime.execute('await tab.getState({emit:false});throw Error("read-only failure");');assert.equal(read.structuredContent.error.delivery,'not_dispatched');
  await journal.flush();const raw=await readFile(journal.directory+'/events.jsonl','utf8');assert.ok(!raw.includes('SECRET_PAGE_VALUE'));const events=raw.trim().split('\n').map(JSON.parse);assert.ok(events.some(e=>e.browserOperation==='openclaw'&&e.browserAction==='type'));
 }finally{await runtime.close();await journal.close();}
});

test('managed provider stays lazy for inventory metadata and native-only evaluator calls',async()=>{
 let acquired=0,closed=0;const service={async acquire(){acquired++;throw Error('Should not start');},async request(){throw Error('Should not request');},async retire(){},async close(){closed++;}};
 const provider=new OpenClawBrowserProvider({service}),runtime=new Runtime({async call(){return ['native available'];},async revoke(){}},undefined,provider);
 try{const r=await runtime.execute('await cua.listApps({emit:false});await cua.listBrowsers({emit:false});');assert.equal(r.isError,undefined,text(r));assert.equal(acquired,0);}finally{await runtime.close();}assert.equal(closed,1);
});
test('managed current acquisition pins the raw selected target across later selection changes',async()=>{
 const calls=[];let selected='raw-A';const service={async acquire(){},async request(method,path,body,query){calls.push({method,path,body,query});if(path==='/')return {status:200,body:{running:true,cdpReady:true}};if(path==='/tabs/current')return {status:200,body:{tab:{targetId:selected,url:'https://same.test/',webExtensionTabId:selected==='raw-A'?7:8},selection:{source:'extension-last-focused-window',windowId:3,webExtensionTabId:selected==='raw-A'?7:8,focused:false}}};if(path==='/snapshot')return {status:200,body:{targetId:query.targetId,refs:{e1:{role:'button',name:'Save'}}}};return {status:200,body:{ok:true}};},async retire(){},async close(){}};
 const p=new OpenClawBrowserProvider({service});const bound=await p.call({operation:'acquire',browser:'chrome',selection:'current'},context());assert.equal(bound.selection.focused,false);selected='raw-B';await click(p,bound,'e1');assert.equal(calls.at(-1).body.targetId,'raw-A');assert.equal(calls.filter(r=>r.path==='/tabs/open').length,0);await p.close();
});
test('managed current acquisition rejects mismatched extension identity without observing any replacement',async()=>{
 let snapshots=0;const service={async acquire(){},async request(method,path){if(path==='/')return {status:200,body:{running:true,cdpReady:true}};if(path==='/snapshot')snapshots++;return {status:200,body:{tab:{targetId:'raw-A',webExtensionTabId:7},selection:{source:'extension-last-focused-window',windowId:3,webExtensionTabId:8}}};},async retire(){},async close(){}};
 const p=new OpenClawBrowserProvider({service});await assert.rejects(p.call({operation:'acquire',browser:'chrome',selection:'current'},context()),/Current tab identity unavailable/);assert.equal(snapshots,0);await p.close();
});
test('unavailable managed service is no-dispatch and native evaluator remains usable',async()=>{
 const {OpenClawServiceError}=await import('../dist/openclaw-service.js');let acquired=0;const service={async acquire(){acquired++;throw new OpenClawServiceError('configuration_mismatch','missing browser release');},async request(){throw Error('not reached');},async retire(){},async close(){}};
 const runtime=new Runtime({async call(){return ['native'];},async revoke(){}},undefined,new OpenClawBrowserProvider({service}));
 try{const failed=await runtime.execute('var b=await cua.getBrowser({id:"chrome"});await b.tabs.list();');assert.equal(failed.structuredContent.error.delivery,'not_dispatched');const native=await runtime.execute('await cua.listApps({emit:false});');assert.equal(native.isError,undefined,text(native));assert.equal(acquired,1);}finally{await runtime.close();}
});
test('hover and scroll retain exact targets; disabled drag refuses without input or poisoning later actions',async t=>{
 const f=await fixture(t),runtime=new Runtime({async call(){return[]},async revoke(){}},undefined,f.provider);
 try{assert.equal((await runtime.execute('var b=await cua.getBrowser({id:"chrome"});var tab=await b.tabs.get((await b.tabs.list())[0].id);await tab.hover("e1");await tab.scroll({direction:"down",pixels:240,ref:"e1"});')).isError,undefined);
 const actions=f.calls.filter(r=>r.url.pathname==='/act');assert.deepEqual(actions.map(r=>r.body.kind),['hover','evaluate']);assert.ok(actions.every(r=>r.body.targetId==='raw-target-A'));assert.equal(actions[1].body.ref,'e1');assert.match(actions[1].body.fn,/top:240/);
 const before=f.calls.length;const refused=await runtime.execute('await tab.drag("e1","e2");');assert.equal(refused.structuredContent.error.delivery,'not_dispatched');assert.match(text(refused),/temporarily unavailable/);assert.equal(f.calls.length,before);assert.equal((await f.provider.call({operation:'select',id:'chrome'},context())).capabilities.drag,false);assert.equal((await runtime.execute('await tab.getState({emit:false});await tab.hover("e1");')).isError,undefined);assert.equal(f.calls.at(-1).body.kind,'hover');
 }finally{await runtime.close();}
});


test('unsupported saved download refuses before clicking and advertises the capability gap',async t=>{
 const f=await fixture(t),tab=await bind(f),before=f.calls.length;
 const descriptor=await f.provider.call({operation:'select',id:'chrome'},context());assert.equal(descriptor.capabilities.downloads,'saved-artifacts-unavailable');
 await assert.rejects(f.provider.call({operation:'openclaw',request:{action:'download',tab:tab.id,document:tab.document,ref:'e2',filename:'receipt.txt'}},context()),error=>error.effects==='none'&&/no click was dispatched/.test(error.message));
 assert.equal(f.calls.length,before);await click(f.provider,tab);assert.equal(f.calls.at(-1).body.kind,'click');
});


test('history operations pin full targets and expire observation refs even at a history boundary',async t=>{
 const f=await fixture(t);f.hook(call=>call.url.pathname==='/navigation'?Response.json({ok:true,targetId:call.body.targetId,action:call.body.action,navigated:false,url:'https://fixture.test/same'}):undefined);
 const tab=await bind(f);const result=await f.provider.call({operation:'back',tab:tab.id,document:tab.document},context());assert.equal(result.navigated,false);assert.deepEqual(f.calls.at(-1).body,{targetId:'raw-target-A',action:'back',timeoutMs:20000});
 const before=f.calls.length;await assert.rejects(click(f.provider,tab),/Old OpenClaw observation/);assert.equal(f.calls.length,before);
 const fresh=await f.provider.call({operation:'openclaw',request:{action:'snapshot',tab:tab.id}},context());await f.provider.call({operation:'reload',tab:tab.id,document:fresh.document},context());assert.equal(f.calls.at(-1).body.action,'reload');
});
test('history acknowledgement for a replacement target retains uncertainty and cannot replay',async t=>{
 const f=await fixture(t),tab=await bind(f);f.hook(call=>call.url.pathname==='/navigation'?Response.json({ok:true,targetId:'replacement',action:call.body.action,navigated:true}):undefined);
 await assert.rejects(f.provider.call({operation:'forward',tab:tab.id,document:tab.document},context()),/acknowledgement unavailable/);await assert.rejects(f.provider.revoke(),/unconfirmed/);assert.equal(f.calls.filter(c=>c.url.pathname==='/navigation').length,1);
});
test('persistent ref facade exposes history and requires observation after navigation',async t=>{
 const f=await fixture(t);f.hook(call=>call.url.pathname==='/navigation'?Response.json({targetId:call.body.targetId,action:call.body.action,navigated:true}):undefined);
 const runtime=new Runtime({async call(){return[]},async revoke(){}},undefined,f.provider);
 try{assert.equal((await runtime.execute('var b=await cua.getBrowser({id:"chrome"});var tab=await b.tabs.get((await b.tabs.list())[0].id);await tab.back();')).isError,undefined);const before=f.calls.length;const stale=await runtime.execute('await tab.click("e2");');assert.equal(stale.structuredContent.error.delivery,'not_dispatched');assert.equal(f.calls.length,before);assert.equal((await runtime.execute('await tab.getState({emit:false});await tab.forward();await tab.getState({emit:false});await tab.reload();')).isError,undefined);assert.deepEqual(f.calls.filter(c=>c.url.pathname==='/navigation').map(c=>c.body.action),['back','forward','reload']);}finally{await runtime.close();}
});


test('popup relationships map exact raw targets to scoped IDs without URL inference',async t=>{
 const f=await fixture(t),source=await bind(f);f.hook(call=>call.url.pathname==='/tabs/popups'?Response.json({targetId:'raw-target-A',tracking:{available:true,complete:true,epoch:'tracking-1',startedAt:'2026-10-30T00:00:00Z',source:'webNavigation.onCreatedNavigationTarget',scope:'since-tracking-start'},popups:[{targetId:'raw-target-B',webExtensionTabId:8,sourceFrameId:0}]}):undefined);
 const result=await f.provider.call({operation:'popups',tab:source.id},context());assert.equal(result.tracking.complete,true);assert.equal(result.popups.length,1);assert.notEqual(result.popups[0].id,'raw-target-B');const popup=await f.provider.call({operation:'bind',tab:result.popups[0].id},context());await click(f.provider,popup);assert.equal(f.calls.at(-1).body.targetId,'raw-target-B');assert.equal(result.popups[0].owned,false);
});
test('missing popup permission is explicit and does not invent historical relationships',async t=>{
 const f=await fixture(t),source=await bind(f);f.hook(call=>call.url.pathname==='/tabs/popups'?Response.json({targetId:'raw-target-A',tracking:{available:false,complete:false,epoch:'tracking-2',startedAt:'2026-10-30T00:00:00Z',source:'webNavigation.onCreatedNavigationTarget',scope:'since-tracking-start',reason:'permission_required'},popups:[]}):undefined);
 const result=await f.provider.call({operation:'popups',tab:source.id},context());assert.equal(result.tracking.available,false);assert.deepEqual(result.popups,[]);assert.equal(f.calls.filter(c=>c.method!=='GET').length,0);
});
test('popup proof for a wrong source or missing destination cannot select a duplicate URL',async t=>{
 const f=await fixture(t),source=await bind(f);let targetId='wrong-source';f.hook(call=>call.url.pathname==='/tabs/popups'?Response.json({targetId,tracking:{available:true,complete:true,epoch:'tracking-3',startedAt:'2026-10-30T00:00:00Z',source:'webNavigation.onCreatedNavigationTarget',scope:'since-tracking-start'},popups:[{targetId:'missing-target',webExtensionTabId:8,sourceFrameId:0}]}):undefined);
 await assert.rejects(f.provider.call({operation:'popups',tab:source.id},context()),/evidence is unavailable/);targetId='raw-target-A';await assert.rejects(f.provider.call({operation:'popups',tab:source.id},context()),/no longer present/);assert.equal(f.calls.filter(c=>c.method!=='GET').length,0);
});


test('managed readiness and dispatch timings retain release identity without page content',async t=>{
 const f=await fixture(t),events=[],identity={browserRelease:'a'.repeat(64),serviceEpoch:'11111111-1111-1111-1111-111111111111'};
 const service={diagnosticIdentity:identity,async acquire(){},async request(method,path){return {status:200,body:path==='/'?{running:true,cdpReady:true}:{tabs:[]}};},async retire(){},async close(){}};
 const provider=new OpenClawBrowserProvider({service}),ctx={...context(),recordDiagnostic:e=>events.push(e)};
 await provider.call({operation:'tabs',browser:'chrome'},ctx);await provider.call({operation:'tabs',browser:'chrome'},ctx);
 const readiness=events.filter(e=>e.event==='span_end'&&e.phase==='browser_readiness');assert.deepEqual(readiness.map(e=>e.connectionState),['cold','warm']);assert.ok(readiness.every(e=>e.browserRelease===identity.browserRelease&&e.serviceEpoch===identity.serviceEpoch&&e.elapsedMs>=0));assert.equal(events.filter(e=>e.event==='span_end'&&e.phase==='browser_operation').length,2);await provider.close();
});

test('managed cold readiness permits one full extension reconnect interval after service startup',async t=>{
 t.mock.timers.enable({apis:['Date','setTimeout'],now:0});
 let settled=false;const calls=[];
 const service={async acquire(){await new Promise(resolve=>setTimeout(resolve,18000));},async request(method,path){calls.push({method,path,at:Date.now()});return {status:200,body:path==='/'?{running:Date.now()>=49000,cdpReady:Date.now()>=49000}:{tabs:[]}};},async retire(){},async close(){}};
 const provider=new OpenClawBrowserProvider({service});t.after(()=>provider.close());
 const pending=provider.call({operation:'tabs',browser:'chrome'},context()).then(value=>{settled=true;return {value};},error=>{settled=true;return {error};});
 const flush=()=>new Promise(resolve=>setImmediate(resolve));await flush();t.mock.timers.tick(18000);await flush();t.mock.timers.tick(13000);await flush();
 assert.equal(settled,false,'Cold readiness must not expire before the supported reconnect interval');assert.equal(calls.filter(call=>call.path!=='/').length,0);
 t.mock.timers.tick(18000);await flush();const result=await pending;assert.equal(result.error,undefined);assert.deepEqual(result.value,[]);assert.deepEqual(calls.filter(call=>call.path!=='/'),[{method:'GET',path:'/tabs',at:49000}]);
});
test('cancelled managed readiness never dispatches the requested page operation',async t=>{
 t.mock.timers.enable({apis:['Date','setTimeout'],now:0});const controller=new AbortController();let operations=0;
 const service={async acquire(){},async request(_method,path){if(path==='/')return {status:200,body:{running:false,cdpReady:false}};operations++;return {status:200,body:{tabs:[]}};},async retire(){},async close(){}};
 const provider=new OpenClawBrowserProvider({service});t.after(()=>provider.close());const pending=provider.call({operation:'tabs',browser:'chrome'},context(controller)).then(value=>({value}),error=>({error}));
 await new Promise(resolve=>setImmediate(resolve));controller.abort();const result=await pending;assert.equal(result.error?.effects,'none');assert.equal(operations,0);t.mock.timers.tick(60000);assert.equal(operations,0);
});
test('missing extension exhausts a bounded readiness budget without dispatching page input',async t=>{
 t.mock.timers.enable({apis:['Date','setTimeout'],now:0});let operations=0,settled=false;
 const service={async acquire(){},async request(_method,path){if(path==='/')return {status:200,body:{running:false,cdpReady:false}};operations++;return {status:200,body:{ok:true}};},async retire(){},async close(){}};
 const provider=new OpenClawBrowserProvider({service});t.after(()=>provider.close());const pending=provider.call({operation:'new',browser:'chrome',url:'https://fixture.test/'},context()).then(value=>{settled=true;return {value};},error=>{settled=true;return {error};});
 const flush=()=>new Promise(resolve=>setImmediate(resolve));await flush();t.mock.timers.tick(34000);await flush();assert.equal(settled,false);assert.equal(operations,0);t.mock.timers.tick(1000);await flush();const result=await pending;assert.equal(result.error?.effects,'none');assert.match(result.error.message,/not connected/);assert.equal(operations,0);
});

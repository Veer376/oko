import test from 'node:test';
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {randomUUID,createHash} from 'node:crypto';
import {mkdtemp,mkdir,writeFile,readFile,rm,realpath,lstat} from 'node:fs/promises';
import {OpenClawServiceOwner,OpenClawServiceError,validateDesktopAdmission,validateServiceRoute,readServiceManifest} from '../dist/openclaw-service-owner.js';
import {OpenClawServiceClient} from '../dist/openclaw-service.js';
const deferred=()=>{let resolve;const promise=new Promise(r=>resolve=r);return {promise,resolve};};
const admission=()=>({token:randomUUID(),pid:process.pid,bootSessionUUID:execFileSync('/usr/sbin/sysctl',['-n','kern.bootsessionuuid'],{encoding:'utf8'}).trim(),desktopLeasePath:'/private/desktop-control.lock'});
function fixture(){let starts=0,stops=0,closes=0,requests=0;let hook;
 const gateway={async request(r,s){requests++;return hook?hook(r,s):{status:200,body:{ok:true}};},async retire(){stops++;},async close(){closes++;}};
 const owner=new OpenClawServiceOwner(async()=>{starts++;return gateway;},async()=>{});
 return {owner,gateway,counts:()=>({starts,stops,closes,requests}),hook:value=>hook=value};
}
test('constructor and registration do not launch a browser service',async()=>{const f=fixture();const a=f.owner.register();assert.equal(f.counts().starts,0);await f.owner.unregister(a);await f.owner.close();assert.equal(f.counts().starts,0);});
test('two idle clients alternate exact desktop ownership while one Gateway stays warm',async()=>{const f=fixture(),a=f.owner.register(),b=f.owner.register();const first=await f.owner.acquire(a,admission());await f.owner.request(a,first,{method:'GET',path:'/tabs'});await f.owner.retire(a,first);const second=await f.owner.acquire(b,admission());await f.owner.unregister(a);assert.deepEqual(f.counts(),{starts:1,stops:1,closes:0,requests:1});await f.owner.request(b,second,{method:'GET',path:'/tabs'});await f.owner.retire(a,first);assert.equal(f.counts().stops,1);await f.owner.unregister(b);await f.owner.close();assert.equal(f.counts().closes,1);});
test('a concurrent controller is rejected without startup or dispatch replay',async()=>{const f=fixture(),a=f.owner.register(),b=f.owner.register(),lease=await f.owner.acquire(a,admission());await assert.rejects(f.owner.acquire(b,admission()),e=>e.code==='service_busy');assert.equal(f.counts().starts,1);await f.owner.retire(a,lease);await f.owner.close();});
test('retirement fences immediately and drains late replies before allowing a new owner',async()=>{const f=fixture(),a=f.owner.register(),b=f.owner.register(),lease=await f.owner.acquire(a,admission()),entered=deferred(),finish=deferred();f.hook(async()=>{entered.resolve();await finish.promise;return {status:200,body:{ok:true}};});const work=f.owner.request(a,lease,{method:'POST',path:'/act',body:{kind:'click'}}),failed=assert.rejects(work,e=>e.code==='stale_session');await entered.promise;const stop=f.owner.retire(a,lease);await assert.rejects(f.owner.acquire(b,admission()),e=>e.code==='service_busy');await assert.rejects(f.owner.request(a,lease,{method:'GET',path:'/tabs'}),e=>e.code==='stale_session');finish.resolve();await stop;await failed;await f.owner.acquire(b,admission());await f.owner.close();});
test('failed upstream Stop retains ownership; the same exact retirement can retry',async()=>{const f=fixture(),a=f.owner.register(),b=f.owner.register(),lease=await f.owner.acquire(a,admission());let verified=false;f.gateway.retire=async()=>{if(!verified)throw new OpenClawServiceError('cleanup_unconfirmed','fixture failure',true);};await assert.rejects(f.owner.retire(a,lease),e=>e.code==='cleanup_unconfirmed');await assert.rejects(f.owner.acquire(b,admission()),e=>e.code==='service_busy');verified=true;await f.owner.retire(a,lease);await f.owner.acquire(b,admission());await f.owner.close();});
test('a disconnected owner can retry failed cleanup only with its original desktop identity',async()=>{const f=fixture(),a=f.owner.register(),identity=admission(),lease=await f.owner.acquire(a,identity);let verified=false;f.gateway.retire=async()=>{if(!verified)throw new OpenClawServiceError('cleanup_unconfirmed','fixture failure',true);};await assert.rejects(f.owner.unregister(a));const b=f.owner.register();await assert.rejects(f.owner.retryRetirement(b,lease,admission()),e=>e.code==='cleanup_unconfirmed');verified=true;await f.owner.retryRetirement(b,lease,identity);assert.equal(f.owner.status().active,false);await f.owner.close();});
test('failed durable receipt prevents handoff even after upstream cleanup',async()=>{const f=fixture();let recorded=false;const owner=new OpenClawServiceOwner(async()=>f.gateway,async()=>{},()=>{},async()=>{if(!recorded)throw Error('receipt storage failed');});const a=owner.register(),b=owner.register(),lease=await owner.acquire(a,admission());await assert.rejects(owner.retire(a,lease));await assert.rejects(owner.acquire(b,admission()),e=>e.code==='service_busy');recorded=true;await owner.retire(a,lease);await owner.close();});
test('cancelled startup cannot publish admission and its exact resources are retired',async()=>{const started=deferred(),finish=deferred(),f=fixture();const owner=new OpenClawServiceOwner(async()=>{started.resolve();await finish.promise;return f.gateway;},async()=>{}),a=owner.register(),cancel=new AbortController();const pending=owner.acquire(a,admission(),cancel.signal),failed=assert.rejects(pending);await started.promise;cancel.abort();const stop=owner.retireClient(a);finish.resolve();await stop;await failed;assert.equal(owner.status().active,false);assert.equal(f.counts().stops,1);await owner.close();});
test('no-resource startup failure is no-dispatch and does not strand future browser admission',async()=>{let fail=true;const f=fixture(),owner=new OpenClawServiceOwner(async()=>{if(fail)throw new OpenClawServiceError('service_unavailable','not started');return f.gateway;},async()=>{}),a=owner.register();await assert.rejects(owner.acquire(a,admission()));assert.equal(owner.status().active,false);fail=false;await owner.acquire(a,admission());await owner.close();});
test('stale service generation cannot manufacture a cleanup receipt',async()=>{const f=fixture(),a=f.owner.register(),lease=await f.owner.acquire(a,admission());await assert.rejects(f.owner.retire(a,{...lease,serviceEpoch:randomUUID()}),e=>e.code==='cleanup_unconfirmed');assert.equal(f.counts().stops,0);await f.owner.close();});
test('admission is checked immediately before forwarding and user routes cannot stop or select another profile',async()=>{let valid=true,calls=0;const f=fixture(),owner=new OpenClawServiceOwner(async()=>f.gateway,async()=>{calls++;if(!valid)throw new OpenClawServiceError('stale_session','desktop changed');}),a=owner.register(),lease=await owner.acquire(a,admission());valid=false;await assert.rejects(owner.request(a,lease,{method:'POST',path:'/act',body:{kind:'click'}}));assert.equal(f.counts().requests,0);for(const request of [{method:'POST',path:'/stop'},{method:'GET',path:'http://example.test/'},{method:'GET',path:'/tabs',query:{profile:'other'}},{method:'POST',path:'/act',body:{profile:'other'}}])assert.throws(()=>validateServiceRoute(request));await owner.close();assert.ok(calls>=3);});
test('desktop admission uses the exact private kernel-boot, PID and acquisition record',async t=>{const root=await mkdtemp('/private/tmp/openclaw-desktop-test-');t.after(()=>rm(root,{recursive:true,force:true}));const a={...admission(),desktopLeasePath:root};await writeFile(root+'/owner.json',JSON.stringify({version:1,...a}),{mode:0o600});await validateDesktopAdmission(a,root);await assert.rejects(validateDesktopAdmission({...a,bootSessionUUID:randomUUID()},root));await assert.rejects(validateDesktopAdmission({...a,token:randomUUID()},root));});

const nodeHash=createHash('sha256').update(await readFile(process.execPath)).digest('hex');
async function socketFixture(t,options={}){
 const root=await mkdtemp('/private/tmp/oc-owner-wire-');await mkdir(root+'/runtime',{mode:0o700});await mkdir(root+'/state',{mode:0o700});await mkdir(root+'/desktop',{mode:0o700});
 // Public-CLI-shaped fake process. It never opens a browser or any user page.
 const source=`import http from 'node:http';import fs from 'node:fs';const c=JSON.parse(fs.readFileSync(process.env.OPENCLAW_CONFIG_PATH,'utf8'));fs.writeFileSync(process.env.OPENCLAW_CONFIG_PATH+'.last-good',JSON.stringify(c));let active=0;const server=http.createServer((q,r)=>{let raw='';q.on('data',x=>raw+=x);q.on('end',()=>{r.setHeader('content-type','application/json');if(q.url.startsWith('/stop')){const reply=()=>r.end(JSON.stringify({ok:true,stopped:true,profile:c.browser.defaultProfile}));if(${options.blockStop?'true':'false'}&&!fs.existsSync(process.env.OPENCLAW_STATE_DIR+'/release-stop')){fs.writeFileSync(process.env.OPENCLAW_STATE_DIR+'/stop-entered','1');const waiting=setInterval(()=>{if(fs.existsSync(process.env.OPENCLAW_STATE_DIR+'/release-stop')){clearInterval(waiting);reply();}},10);}else reply();}else if(q.url.startsWith('/act')){active++;r.end(JSON.stringify({ok:true,count:active}));}else if(q.url.startsWith('/tabs'))r.end(JSON.stringify({tabs:[],pid:process.pid}));else if(${options.blockReadiness?'true':'false'}&&!fs.existsSync(process.env.OPENCLAW_STATE_DIR+'/ready')){r.statusCode=503;r.end(JSON.stringify({error:'not ready'}));}else r.end(JSON.stringify({driver:'extension',attachOnly:true,running:true,cdpReady:true}));});});server.listen(c.gateway.port+2,'127.0.0.1');process.on('SIGTERM',()=>server.close(()=>process.exit(0)));`;
 await writeFile(root+'/runtime/openclaw.mjs',source,{mode:0o600});
 const ports=await import('node:net');let gatewayPort;for(;;){const s=ports.createServer();await new Promise(r=>s.listen(0,'127.0.0.1',r));const p=s.address().port;await new Promise(r=>s.close(r));if(p<65530){gatewayPort=p;break;}}
 const manifest={version:1,release:'test-wire-release',profile:'companion',node:await realpath(process.execPath),nodeSHA256:nodeHash,packageRoot:root+'/runtime',stateRoot:root+'/state',gatewayPort,apiPort:gatewayPort+2,relayPort:gatewayPort+4,desktopLeasePath:root+'/desktop',files:{'openclaw.mjs':createHash('sha256').update(source).digest('hex')},upstreamVersion:'2026.10.8',upstreamCommit:'a'.repeat(40)};
 const manifestPath=root+'/manifest.json';await writeFile(manifestPath,JSON.stringify(manifest),{mode:0o600});let current;
 const use=async identity=>{current=identity;await writeFile(root+'/desktop/owner.json',JSON.stringify({version:1,...identity}),{mode:0o600});};
 const identity=()=>({...admission(),desktopLeasePath:root+'/desktop'});
 const a=new OpenClawServiceClient({root:root+'/service',manifestPath,admission:()=>current}),b=new OpenClawServiceClient({root:root+'/service',manifestPath,admission:()=>current});
 t.after(async()=>{await a.close().catch(()=>{});await b.close().catch(()=>{});for(let i=0;i<100;i++){try{await lstat(root+'/service/owner');await new Promise(r=>setTimeout(r,20));}catch{await rm(root,{recursive:true,force:true});break;}}});
 return {root,a,b,use,identity,manifestPath};
}
test('real Unix transport shares one owned fake Gateway and last close verifies child shutdown',async t=>{const f=await socketFixture(t),ctx=()=>({signal:new AbortController().signal});await f.use(f.identity());await f.a.acquire(ctx());const first=await f.a.request('GET','/tabs');await f.a.retire();await f.use(f.identity());await f.b.acquire(ctx());const next=await f.b.request('GET','/tabs');assert.equal(first.body.pid,next.body.pid);await f.a.close();const action=await f.b.request('POST','/act',{kind:'click'});assert.equal(action.body.count,1);await f.b.close();await assert.rejects(lstat(f.root+'/service/owner'),{code:'ENOENT'});await assert.rejects(f.b.request('GET','/tabs'));});
test('release integrity refusal happens before a real Gateway process can start',async t=>{const f=await socketFixture(t);const m=JSON.parse(await readFile(f.manifestPath,'utf8'));m.files['openclaw.mjs']='0'.repeat(64);await writeFile(f.manifestPath,JSON.stringify(m),{mode:0o600});await assert.rejects(readServiceManifest(f.manifestPath),e=>e.code==='configuration_mismatch');});

test('managed screenshot bytes are limited to owned browser image artifacts',async t=>{
 const {ownedScreenshot}=await import('../dist/openclaw-service-owner.js');const root=await mkdtemp('/private/tmp/oc-image-');t.after(()=>rm(root,{recursive:true,force:true}));await mkdir(root+'/media/browser',{recursive:true,mode:0o700});const png=Buffer.from('89504e470d0a1a0a','hex');await writeFile(root+'/media/browser/image.png',png,{mode:0o600});assert.equal((await ownedScreenshot(root,{path:root+'/media/browser/image.png'})).dataURL,'data:image/png;base64,'+png.toString('base64'));await writeFile(root+'/outside.png',png);await assert.rejects(ownedScreenshot(root,{path:root+'/outside.png'}),e=>e.code==='configuration_mismatch');await writeFile(root+'/media/browser/not-image','not an image');await assert.rejects(ownedScreenshot(root,{path:root+'/media/browser/not-image'}));
});
test('immutable extension inventory is verified before its service can start',async t=>{
 const f=await socketFixture(t);const m=JSON.parse(await readFile(f.manifestPath,'utf8'));await mkdir(f.root+'/extension',{mode:0o700});await writeFile(f.root+'/extension/runtime-config.json','{"nativeBootstrapEnabled":false}');m.extension={path:f.root+'/extension',id:'a'.repeat(32),version:'2.3.0',files:{'runtime-config.json':createHash('sha256').update('{"nativeBootstrapEnabled":false}').digest('hex')}};await writeFile(f.manifestPath,JSON.stringify(m),{mode:0o600});await readServiceManifest(f.manifestPath);await writeFile(f.root+'/extension/runtime-config.json','{"nativeBootstrapEnabled":true}');await assert.rejects(readServiceManifest(f.manifestPath),e=>e.code==='configuration_mismatch');
});
test('large release inventory is hash-bound separately from the stable manifest',async t=>{
 const f=await socketFixture(t),m=JSON.parse(await readFile(f.manifestPath,'utf8'));const bytes=JSON.stringify(m.files);await writeFile(f.root+'/inventory.json',bytes,{mode:0o600});m.inventory={path:f.root+'/inventory.json',sha256:createHash('sha256').update(bytes).digest('hex')};await writeFile(f.manifestPath,JSON.stringify(m),{mode:0o600});await readServiceManifest(f.manifestPath);await writeFile(f.root+'/inventory.json',JSON.stringify({...m.files,'outside':'0'.repeat(64)}));await assert.rejects(readServiceManifest(f.manifestPath),e=>e.code==='configuration_mismatch');
});

test('a surviving exact Gateway is retired after supervisor loss before its old lease can clear',async t=>{
 const f=await socketFixture(t),ctx={signal:new AbortController().signal};await f.use(f.identity());await f.a.acquire(ctx);const before=JSON.parse(await readFile(f.root+'/service/owner/owner.json','utf8'));assert.ok(before.activeSession?.sessionId);process.kill(before.pid,'SIGKILL');
 // Socket close is the independently observable boundary; no request is replayed.
 for(let i=0;i<100;i++){try{process.kill(before.pid,0);await new Promise(r=>setTimeout(r,10));}catch{break;}}
 await f.a.retire();const receipt=JSON.parse(await readFile(f.root+'/service/receipts/'+before.serviceEpoch+'-'+before.activeSession.sessionId+'.json','utf8'));assert.equal(receipt.recovery,'exact_surviving_gateway');assert.equal(receipt.cleanup,'confirmed');await f.a.close();await f.b.close();await assert.rejects(lstat(f.root+'/service/owner'),{code:'ENOENT'});
});

test('closing fences new admission before its pending retirement suspends',async()=>{
 const f=fixture(),a=f.owner.register(),b=f.owner.register(),lease=await f.owner.acquire(a,admission()),entered=deferred(),finish=deferred();
 f.gateway.retire=async()=>{entered.resolve();await finish.promise;};const closing=f.owner.close();await entered.promise;
 await assert.rejects(f.owner.acquire(b,admission()),e=>e.code==='service_unavailable');assert.throws(()=>f.owner.register(),e=>e.code==='service_unavailable');finish.resolve();await closing;
});
test('retirement retry rechecks the exact owner after suspended authorization',async()=>{
 const f=fixture(),gate=deferred(),entered=deferred();let blocked=false,verified=false;
 const owner=new OpenClawServiceOwner(async()=>f.gateway,async()=>{if(blocked){blocked=false;entered.resolve();await gate.promise;}}),a=owner.register(),identity=admission(),lease=await owner.acquire(a,identity);
 f.gateway.retire=async()=>{if(!verified)throw new OpenClawServiceError('cleanup_unconfirmed','fixture refusal',true);};await assert.rejects(owner.unregister(a));
 const b=owner.register(),c=owner.register();blocked=true;const late=owner.retryRetirement(b,lease,identity),failed=assert.rejects(late,e=>e.code==='cleanup_unconfirmed');await entered.promise;verified=true;await owner.retryRetirement(c,lease,identity);gate.resolve();await failed;await owner.close();
});
async function waitGone(pid){for(let i=0;i<200;i++){try{process.kill(pid,0);}catch{return;}await new Promise(r=>setTimeout(r,10));}throw Error('Owned fixture process did not exit');}
for(const checkpoint of ['after-gateway-exit','after-owner-record-removal'])test('crashed recovery resumes '+checkpoint+' using only exact durable Stop evidence',async t=>{
 const f=await socketFixture(t),identity=f.identity();await f.use(identity);await f.a.acquire({signal:new AbortController().signal});
 const directory=f.root+'/service/owner',bytes=await readFile(directory+'/owner.json'),before=JSON.parse(bytes),config=JSON.parse(await readFile(directory+'/gateway.json','utf8')),manifest=JSON.parse(await readFile(f.manifestPath,'utf8'));
 const stop=await fetch('http://127.0.0.1:'+manifest.apiPort+'/stop?profile='+manifest.profile,{method:'POST',headers:{Authorization:'Bearer '+config.gateway.auth.token}});assert.equal((await stop.json()).stopped,true);
 process.kill(before.pid,'SIGKILL');await waitGone(before.pid);const info=await lstat(directory),digest=createHash('sha256').update(await readFile(f.manifestPath)).digest('hex');
 const journal={version:1,serviceEpoch:before.serviceEpoch,sessionId:before.activeSession.sessionId,manifestDigest:digest,ownerSHA256:createHash('sha256').update(bytes).digest('hex'),ownerDevice:info.dev,ownerInode:info.ino,controllerSHA256:createHash('sha256').update(identity.token).digest('hex'),gatewayPID:before.gateway.pid,gatewayStart:before.gateway.processStart,ownerRecordBytes:bytes.toString('utf8'),phase:'stop_acknowledged',profile:manifest.profile,stopped:true};
 await writeFile(f.root+'/service/receipts/'+before.serviceEpoch+'-'+before.activeSession.sessionId+'.recovery.json',JSON.stringify(journal),{mode:0o600});process.kill(before.gateway.pid,'SIGTERM');await waitGone(before.gateway.pid);
 if(checkpoint==='after-owner-record-removal')await (await import('node:fs/promises')).unlink(directory+'/owner.json');
 await f.a.retire();await f.a.close();await f.b.close();await assert.rejects(lstat(directory),{code:'ENOENT'});const receipt=JSON.parse(await readFile(f.root+'/service/receipts/'+before.serviceEpoch+'-'+before.activeSession.sessionId+'.json'));assert.equal(receipt.cleanup,'confirmed');
});
test('dead supervisor and Gateway without Stop evidence remain fenced',async t=>{
 const f=await socketFixture(t);await f.use(f.identity());await f.a.acquire({signal:new AbortController().signal});const directory=f.root+'/service/owner',before=JSON.parse(await readFile(directory+'/owner.json','utf8'));
 process.kill(before.pid,'SIGKILL');await waitGone(before.pid);process.kill(before.gateway.pid,'SIGTERM');await waitGone(before.gateway.pid);
 await assert.rejects(f.a.retire(),e=>e.code==='cleanup_unconfirmed');assert.equal(JSON.parse(await readFile(directory+'/owner.json')).serviceEpoch,before.serviceEpoch);
 // Both fake processes are independently absent; this removes only this failing test's private files.
 await rm(f.root,{recursive:true,force:true});
});

test('acquisition identity is fixed before startup so a lost reply can retire exactly',async()=>{
 const f=fixture(),owner=f.owner,a=owner.register(),requested=randomUUID(),lease=await owner.acquire(a,admission(),new AbortController().signal,requested);assert.equal(lease.sessionId,requested);
 await owner.retire(a,{serviceEpoch:owner.epoch,sessionId:requested});assert.equal(owner.status().active,false);await owner.close();
});


test('lost acquisition reply retains the exact session and recovers its surviving Gateway',async t=>{
 const f=await socketFixture(t,{blockReadiness:true});await f.use(f.identity());const acquiring=f.a.acquire({signal:new AbortController().signal}),failed=assert.rejects(acquiring,e=>e.uncertain===true);let before;
 for(let i=0;i<200;i++){try{const row=JSON.parse(await readFile(f.root+'/service/owner/owner.json','utf8'));if(row.gateway?.pid&&row.activeSession?.sessionId){before=row;break;}}catch{}await new Promise(r=>setTimeout(r,10));}
 assert.ok(before?.gateway?.pid,'Gateway identity must be recorded before simulating lost acquire reply');process.kill(before.pid,'SIGKILL');await waitGone(before.pid);await failed;await f.a.retire();await f.a.close();await f.b.close();await assert.rejects(lstat(f.root+'/service/owner'),{code:'ENOENT'});
});

test('public history navigation route is admitted without profile override',()=>{assert.doesNotThrow(()=>validateServiceRoute({method:'POST',path:'/navigation',body:{targetId:'exact-target',action:'back'}}));assert.throws(()=>validateServiceRoute({method:'POST',path:'/navigation',body:{profile:'foreign'}}));});

test('recovery is idempotent after complete owner directory removal without touching a replacement',async t=>{
 const f=await socketFixture(t),identity=f.identity();await f.use(identity);const lease=await f.a.acquire({signal:new AbortController().signal}),before=JSON.parse(await readFile(f.root+'/service/owner/owner.json','utf8'));process.kill(before.pid,'SIGKILL');await waitGone(before.pid);
 const {recoverCrashedOpenClaw}=await import('../dist/openclaw-service-recovery.js');await recoverCrashedOpenClaw(f.root+'/service',f.manifestPath,lease,identity);await assert.rejects(lstat(f.root+'/service/owner'),{code:'ENOENT'});
 await recoverCrashedOpenClaw(f.root+'/service',f.manifestPath,lease,identity);await assert.rejects(lstat(f.root+'/service/owner'),{code:'ENOENT'});
 await mkdir(f.root+'/service/owner',{mode:0o700});const replacement={version:1,serviceEpoch:randomUUID(),unknown:true};await writeFile(f.root+'/service/owner/owner.json',JSON.stringify(replacement),{mode:0o600});await assert.rejects(recoverCrashedOpenClaw(f.root+'/service',f.manifestPath,lease,identity),e=>e.code==='cleanup_unconfirmed');assert.deepEqual(JSON.parse(await readFile(f.root+'/service/owner/owner.json','utf8')),replacement);
 await rm(f.root+'/service/owner',{recursive:true});await f.a.retire();await f.a.close();await f.b.close();
});


test('a recovery caller deadline leaves kernel serialization held until its worker settles',async t=>{
 const f=await socketFixture(t,{blockStop:true}),identity=f.identity();await f.use(identity);const lease=await f.a.acquire({signal:new AbortController().signal}),before=JSON.parse(await readFile(f.root+'/service/owner/owner.json','utf8'));process.kill(before.pid,'SIGKILL');await waitGone(before.pid);
 const {recoverCrashedOpenClaw}=await import('../dist/openclaw-service-recovery.js'),originalTimer=globalThis.setTimeout;globalThis.setTimeout=(callback,ms,...args)=>originalTimer(callback,ms===45000?1:ms,...args);
 try{await assert.rejects(recoverCrashedOpenClaw(f.root+'/service',f.manifestPath,lease,identity),e=>e.code==='cleanup_unconfirmed');}finally{globalThis.setTimeout=originalTimer;}
 for(let i=0;i<200;i++){try{await lstat(f.root+'/state/stop-entered');break;}catch{await new Promise(r=>setTimeout(r,10));}}
 await lstat(f.root+'/state/stop-entered');assert.throws(()=>execFileSync('/usr/bin/lockf',['-k','-t','0',f.root+'/service/recovery.lock','/usr/bin/true'],{stdio:'ignore'}),e=>e.status===75);
 await writeFile(f.root+'/state/release-stop','1');for(let i=0;i<200;i++){try{await lstat(f.root+'/service/owner');await new Promise(r=>setTimeout(r,10));}catch{break;}}
 await assert.rejects(lstat(f.root+'/service/owner'),{code:'ENOENT'});await f.a.retire();await f.a.close();await f.b.close();
});


test('mutation HTTP failure retains its original response while fencing every later request',async()=>{
 const f=fixture(),client=f.owner.register(),lease=await f.owner.acquire(client,admission());
 const failure={status:500,body:{code:'FIXTURE_NAVIGATION_ACK_FAILURE',error:'fixture operation receipt unavailable'}};f.hook(async()=>failure);
 const response=await f.owner.request(client,lease,{method:'POST',path:'/navigate',body:{targetId:'exact-fixture',url:'http://127.0.0.1/fixture'}});
 assert.equal(response,failure);assert.equal(f.counts().requests,1,'Input must not replay while reporting the response');
 await assert.rejects(f.owner.request(client,lease,{method:'GET',path:'/tabs'}),error=>error.code==='stale_session'&&error.uncertain===true);assert.equal(f.counts().requests,1);
 await f.owner.retire(client,lease);assert.equal(f.counts().stops,1);assert.equal(f.owner.status().active,false);
 f.hook(undefined);const fresh=await f.owner.acquire(client,admission());assert.equal((await f.owner.request(client,fresh,{method:'GET',path:'/tabs'})).status,200);await f.owner.close();
});
test('request cancellation after dispatch cannot publish a late successful response',async()=>{
 const f=fixture(),client=f.owner.register(),lease=await f.owner.acquire(client,admission()),entered=deferred(),finish=deferred(),cancel=new AbortController();
 f.hook(async()=>{entered.resolve();await finish.promise;return {status:200,body:{ok:true}};});
 const pending=f.owner.request(client,lease,{method:'POST',path:'/act',body:{kind:'click'}},cancel.signal),refused=assert.rejects(pending,error=>error.code==='stale_session');
 await entered.promise;cancel.abort();finish.resolve();await refused;assert.equal(f.counts().requests,1);
 await assert.rejects(f.owner.request(client,lease,{method:'GET',path:'/tabs'}),error=>error.code==='stale_session'&&error.uncertain===true);await f.owner.retire(client,lease);assert.equal(f.counts().stops,1);await f.owner.close();
});

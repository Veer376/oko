#!/usr/bin/env node
// Public OpenClaw HTTP API only; existing installed Companion is never selected.
import assert from 'node:assert/strict';
import {spawn,execFileSync} from 'node:child_process';
import {createInterface} from 'node:readline';
import {readFile,writeFile,mkdtemp,readdir,lstat,rename} from 'node:fs/promises';
import {randomUUID,createHash} from 'node:crypto';
import {Client} from '@modelcontextprotocol/sdk/client/index.js';
import {HostTestTransport} from './lib/host-test-transport.mjs';
if(!process.argv.includes('--run'))throw Error('Explicit --run required');
const name=process.env.COMPANION_OPENCLAW_SCENARIO??'normal';if(!['normal','current','dialog','dialogs','download','download-api','frame','screenshot','stale','pending-navigation','popups','navigation-api','history','hover','actions','stop'].includes(name))throw Error('Unknown scenario');
const managedPath=process.env.COMPANION_OPENCLAW_MANAGED_DESCRIPTOR;
let cfg,managed;
if(managedPath){managed=JSON.parse(await readFile(managedPath,'utf8'));const manifest=JSON.parse(await readFile(managed.manifestPath,'utf8'));cfg={version:manifest.upstreamVersion,commit:manifest.upstreamCommit,baseURL:'http://127.0.0.1:'+manifest.apiPort,tokenFile:managed.serviceRoot+'/owner/gateway.json',desktopLeasePath:manifest.desktopLeasePath};}
else{const session=process.env.COMPANION_OPENCLAW_SESSION;if(!session)throw Error('Explicit prototype session metadata required');cfg=JSON.parse(await readFile(session,'utf8'));}
const pendingNavigationObservations=[];
const root=await mkdtemp('/private/tmp/companion-openclaw-'+name+'-'),run=randomUUID(),trace=[],checks=[],gaps=[],partialFailures=[];let failure,lease,cleanupConfirmed=false,hostCleanup,fixtureBase,browserDownloadEvidence;
async function executionIdentity(){const files=['scripts/openclaw-api-acceptance.mjs','tests/fixtures/openclaw-parity.py',...(await readdir('dist',{recursive:true})).filter(path=>path.endsWith('.js')).map(path=>'dist/'+path)].sort(),hashes={};for(const path of files)hashes[path]=createHash('sha256').update(await readFile(path)).digest('hex');return hashes;}
const executedFilesSHA256=await executionIdentity();await writeFile(root+'/executed-files.json',JSON.stringify(executedFilesSHA256,null,2));
const fixture=spawn('/usr/bin/python3',[process.cwd()+'/tests/fixtures/openclaw-parity.py'],{stdio:['ignore','pipe','pipe']});
let fixtureError='';fixture.stderr.on('data',bytes=>{fixtureError+=bytes.toString();});
try{fixtureBase=await new Promise((resolve,reject)=>{const timer=setTimeout(()=>reject(Error('Fixture startup timeout: '+fixtureError)),5000);createInterface({input:fixture.stdout}).once('line',line=>{clearTimeout(timer);if(!line.startsWith('PARITY_FIXTURE_READY '))reject(Error('Fixture startup failed'));else resolve(line.slice('PARITY_FIXTURE_READY '.length));});fixture.once('exit',()=>{clearTimeout(timer);reject(Error('Fixture exited: '+fixtureError));});});}catch(error){fixture.kill();throw error;}
const url=fixtureBase+'/?run='+run;
const transport=new HostTestTransport([process.cwd()+'/dist/server.js'],{env:{HOME:process.env.HOME,PATH:process.env.PATH,TMPDIR:process.env.TMPDIR,COMPANION_CUA_HOME:root+'/runtime',COMPANION_CUA_NATIVE_PROVIDER:'upstream',COMPANION_CUA_UPSTREAM_EXECUTABLE:'/Applications/CuaDriver.app/Contents/MacOS/cua-driver',COMPANION_CUA_COORDINATES:'deny',COMPANION_CUA_HOST_FD:'3',COMPANION_CUA_DESKTOP_LEASE:managed?cfg.desktopLeasePath:root+'/trial-controller.lock',COMPANION_CUA_BOOT_SESSION_UUID:execFileSync('/usr/sbin/sysctl',['-n','kern.bootsessionuuid'],{encoding:'utf8'}).trim(),COMPANION_CUA_BROWSER_MODE:'openclaw-api',COMPANION_CUA_OPENCLAW_URL:cfg.baseURL,COMPANION_CUA_OPENCLAW_TOKEN_FILE:cfg.tokenFile,COMPANION_CUA_OPENCLAW_PROFILE:'chrome',COMPANION_CUA_OPENCLAW_VERSION:cfg.version,COMPANION_CUA_OPENCLAW_OWNED_SERVICE:process.env.COMPANION_OPENCLAW_OWNED_SERVICE??'0',...(managed?{COMPANION_CUA_OPENCLAW_MANIFEST:managed.manifestPath,COMPANION_CUA_OPENCLAW_SERVICE_ROOT:managed.serviceRoot}:{})}});
try{await lstat(process.env.HOME+'/Library/Application Support/CompanionComputerUse/desktop-control.lock');throw Error('Production desktop controller is active; trial not admitted');}catch(error){if(error.code!=='ENOENT'){fixture.kill('SIGTERM');throw error;}}
const client=new Client({name:'companion-openclaw-api-'+name,version:'1'});
let interrupted,signalRetirement;
function interrupt(signal){
 if(interrupted)return;interrupted=signal;
 // Exact host revocation cancels pending browser input; never kill an unknown controller.
 if(lease)signalRetirement=transport.control('end',{lease,reason:'stop'}).then(receipt=>{hostCleanup=receipt;return receipt;});
 signalRetirement?.catch(()=>{});
}
const onTerm=()=>interrupt('SIGTERM'),onInt=()=>interrupt('SIGINT');
process.once('SIGTERM',onTerm);process.once('SIGINT',onInt);
const text=r=>r.content.filter(c=>c.type==='text').map(c=>c.text).join('\n');
async function cell(code,label,expectError=false){if(interrupted)throw Error('Trial interrupted: '+interrupted);const start=performance.now(),r=await client.callTool({name:'js',arguments:{lease,code,timeout_ms:90000}},undefined,{timeout:110000});trace.push({label,ms:performance.now()-start,isError:r.isError??false,structured:r.structuredContent});await writeFile(root+'/progress.json',JSON.stringify({trace,checks,gaps},null,2));await writeFile(root+'/'+trace.length+'-'+label+'.json',JSON.stringify(r,null,2));assert.equal(!!r.isError,expectError,text(r));return r;}
async function api(path,method='GET',body){const u=new URL(path,cfg.baseURL);u.searchParams.set('profile','chrome');const r=await fetch(u,{method,headers:{Authorization:'Bearer '+(managed?JSON.parse(await readFile(cfg.tokenFile,'utf8')).gateway.auth.token:(await readFile(cfg.tokenFile,'utf8')).trim()),'Content-Type':'application/json'},body:body===undefined?undefined:JSON.stringify(body),redirect:'error',signal:AbortSignal.timeout(30000)});return {status:r.status,body:await r.json()};}
const events=async()=>await(await fetch(fixtureBase+'/state?run='+run)).json();
async function waitFor(predicate,label,timeout=5000){const until=performance.now()+timeout;while(performance.now()<until){if(await predicate())return;await new Promise(r=>setTimeout(r,25));}throw Error('Timed out: '+label);}
function selection(){return JSON.parse(execFileSync('/usr/bin/osascript',['-l','JavaScript','-e','const app=Application("Google Chrome");JSON.stringify(app.windows().map(w=>({window:w.id(),tab:w.activeTab().id()})));'],{encoding:'utf8'}));}
const fixtureOrigins=[fixtureBase,'http://localhost:'+new URL(fixtureBase).port];
const lookup='function assertFixture(s){var urls='+JSON.stringify(fixtureOrigins)+';if(typeof s.url!=="string"||!urls.some(base=>s.url.startsWith(base+"/"))||!s.url.includes("run="+'+JSON.stringify(run)+'))throw Error("Refused non-fixture target");}function ref(s,role,name){assertFixture(s);var pairs=Object.entries(s.refs||{}).filter(([key,v])=>v.role===role&&v.name===name);if(pairs.length!==1)throw Error("Expected one "+role+" "+name+": "+JSON.stringify(s.refs));return pairs[0][0];}';
// Validate generated evaluator code before admitting a desktop controller.
new Function(lookup);
try{
 if(interrupted)throw Error('Trial interrupted: '+interrupted);
 await client.connect(transport);if(interrupted)throw Error('Trial interrupted: '+interrupted);lease=(await transport.control('begin',{turnId:'openclaw-'+run,ttlMs:600000})).lease;
 await cell('var browser=await cua.getBrowser({id:"chrome"});var a=await cua.createBrowserTab("chrome",'+JSON.stringify(url)+');var state=await a.getState({emit:false});'+lookup+'var remembered=42;nodeRepl.write(state);','create-and-observe');checks.push('existing persistent CUA evaluator acquires an OpenClaw-created exact fixture and refs through public API');
 if(name==='current'){
  await cell('var b=await cua.createBrowserTab("chrome",'+JSON.stringify(url)+');','same-url-second-tab');
  const select='const app=Application("Google Chrome");const target='+JSON.stringify(url)+';let found=false;for(const w of app.windows()){const ts=w.tabs();for(let i=0;i<ts.length;i++)if(ts[i].url()===target&&!found){w.activeTabIndex=i+1;app.activate();w.index=1;found=true;break;}}if(!found)throw Error("Fixture tab absent");';execFileSync('/usr/bin/osascript',['-l','JavaScript','-e',select]);
  await cell('var chosen=await browser.tabs.current();state=await chosen.getState({emit:false});await chosen.type(ref(state,"textbox","Full name"),"Current exact");await chosen.click(ref(state,"button","Save profile"));','current-tab-effect');
  await waitFor(async()=> (await events()).some(e=>e.event==='profile'&&e.name==='Current exact'),'current exact oracle');checks.push('One current-tab acquisition observes an exact same-URL fixture and produces the intended independent effect');
 }else if(name==='normal'){
  await cell('var b=await cua.createBrowserTab("chrome",'+JSON.stringify(url)+');','same-url-second-tab');const before=selection();
  await cell('if(remembered!==42)throw Error("Binding lost");state=await a.getState({emit:false});await a.type(ref(state,"textbox","Full name"),"First नमस्ते");await a.select(ref(state,"combobox","Priority"),["high"]);await a.click(ref(state,"checkbox","Accept terms"));await a.click(ref(state,"button","Save profile"));','background-form');
  await waitFor(async()=> (await events()).some(e=>e.event==='profile'&&e.name==='First नमस्ते'),'first exact form effect');assert.deepEqual(selection(),before);checks.push('Unicode form/dropdown/checkbox effects independently observed without changing active Chrome tabs');
  await cell('state=await b.getState({emit:false});await b.type(ref(state,"textbox","Full name"),"Second separate");await b.click(ref(state,"button","Save profile"));state=await a.getState({emit:false});if(!state.snapshot.includes("First नमस्ते"))throw Error("Same-URL target replaced");state=await b.getState({emit:false});if(!state.snapshot.includes("Second separate"))throw Error("Second tab not distinct");','duplicate-isolation');checks.push('identical URLs retain separate target values and persistent bindings');
  try{await cell('state=await a.getState({frame:"iframe",emit:false});await a.type(ref(state,"textbox","Frame comment"),"Frame नमस्ते");await a.click(ref(state,"button","Save frame comment"));','cross-origin-frame');await waitFor(async()=> (await events()).some(e=>e.event==='frame'&&e.text==='Frame नमस्ते'),'frame oracle');checks.push('cross-origin frame snapshot refs and DOM actions independently observed');}catch(error){partialFailures.push('cross-origin frame: '+error.message);const first=JSON.parse(await readFile(root+'/1-create-and-observe.json','utf8'));let target;for(const part of first.content)if(part.type==='text')try{const value=JSON.parse(part.text);if(value.url?.includes(run)&&value.targetId)target=value.targetId;}catch{}if(target)await writeFile(root+'/frame-api-diagnosis.json',JSON.stringify(await api('/snapshot?targetId='+target+'&format=ai&frame=iframe&refs=role'),null,2));}
  await cell('state=await a.getState({emit:false});nodeRepl.write(state);','upload-reference');
  await cell('await a.upload(ref(state,"button","Upload evidence"),{name:"evidence.txt",mimeType:"text/plain",bytes:'+JSON.stringify([...Buffer.from('exact upload नमस्ते')])+ '});','buffer-upload');await waitFor(async()=> (await events()).some(e=>e.event==='upload'),'upload oracle');const upload=(await events()).find(e=>e.event==='upload');assert.equal(upload.name,'evidence.txt');assert.equal(upload.content,'exact upload नमस्ते');checks.push('buffer upload preserves exact filename and independently verified Unicode bytes');
  await cell('state=await a.getState({emit:false});await a.click(ref(state,"button","Open popup"));','open-popup');await waitFor(async()=> (await api('/tabs')).body.tabs.some(t=>t.url?.includes('/popup?run='+run)),'popup inventory');
  await cell('var popupRows=(await browser.tabs.list()).filter(t=>t.url.includes("/popup?run="+'+JSON.stringify(run)+'));if(popupRows.length!==1)throw Error("Popup identity unavailable");var popup=await browser.tabs.get(popupRows[0].id);state=await popup.getState({emit:false});await popup.click(ref(state,"button","Confirm popup"));','popup-action');await waitFor(async()=> (await events()).some(e=>e.event==='popup-click'),'popup oracle');checks.push('popup is discoverable/acquirable and exact popup DOM effect observed');gaps.push('Popup was found by the fixture nonce, not by an upstream exact parent relationship API.');
 }else if(name==='stale'){
  const initial=(await events()).filter(e=>e.event==='main-load').length;
  await cell('var oldRef=ref(state,"textbox","Full name");','retain-main-ref');
  await fetch(fixtureBase+'/release?run='+run+'&command=reload');await waitFor(async()=> (await events()).filter(e=>e.event==='main-load').length>initial,'external same-URL main reload');
  await cell('await a.type(oldRef,"MUST NOT WRITE");','refuse-main-ref-after-reload',true);
  assert.equal((await events()).filter(e=>e.event==='profile').length,0);checks.push('External same-URL main reload refuses old input refs');
  hostCleanup=await transport.control('end',{lease,reason:'turn_end'});lease=(await transport.control('begin',{turnId:'stale-frame-'+run,ttlMs:600000})).lease;
  await cell('var browser=await cua.getBrowser({id:"chrome"});var row=(await browser.tabs.list()).find(t=>t.url==='+JSON.stringify(url)+');var a=await browser.tabs.get(row.id);var state=await a.getState({emit:false});if(state.snapshot.includes("MUST NOT WRITE"))throw Error("Retired main ref changed the new document");'+lookup+'state=await a.getState({frame:"iframe",emit:false});var oldFrameRef=ref(state,"textbox","Frame comment");','retain-frame-ref');
  const frames=(await events()).filter(e=>e.event==='frame-load').length;await fetch(fixtureBase+'/release?run='+run+'&command=frame-reload');await waitFor(async()=> (await events()).filter(e=>e.event==='frame-load').length>frames,'external iframe reload');
  await cell('await a.type(oldFrameRef,"MUST NOT WRITE FRAME");','refuse-frame-ref-after-reload',true);hostCleanup=await transport.control('end',{lease,reason:'turn_end'});lease=(await transport.control('begin',{turnId:'stale-check-'+run,ttlMs:600000})).lease;await cell('var browser=await cua.getBrowser({id:"chrome"});var row=(await browser.tabs.list()).find(t=>t.url==='+JSON.stringify(url)+');var a=await browser.tabs.get(row.id);var state=await a.getState({emit:false});'+lookup+'state=await a.getState({frame:"iframe",emit:false});if(state.snapshot.includes("MUST NOT WRITE"))throw Error("Retired frame ref changed the new frame");','verify-untouched-fresh-document');checks.push('External iframe-only reload refuses old frame refs; fresh independent readback shows no test input');
 }else if(name==='pending-navigation'){
  for(const scope of ['main','frame']){
   await cell('state=await a.getState({emit:false});','observe-before-pending-'+scope);
   if(scope==='frame')await cell('state=await a.getState({frame:"iframe",emit:false});','observe-pending-frame');
   const initial=(await events()).filter(e=>e.event===(scope==='main'?'main-load':'frame-load')).length;
   const pending=cell('await a.click(ref(state,"button",'+JSON.stringify(scope==='main'?'Stop checkpoint':'Frame pending checkpoint')+'));','pending-'+scope+'-click',true);pending.catch(()=>{});
   await new Promise(r=>setTimeout(r,600));
   await fetch(fixtureBase+'/release?run='+run+'&command='+(scope==='main'?'reload-enabled':'frame-reload-enabled'));
   await waitFor(async()=> (await events()).filter(e=>e.event===(scope==='main'?'main-load':'frame-load')).length>initial,'replacement '+scope+' document');
   await pending;
   const beforeFreshEvents=await events();
   const checkpoint={scope,observedAt:new Date().toISOString(),effectCountsBeforeFresh:{main:beforeFreshEvents.filter(e=>e.event==='stop-late').length,frame:beforeFreshEvents.filter(e=>e.event==='pending-effect').length},retirementConfirmed:false};
   pendingNavigationObservations.push(checkpoint);
   assert.deepEqual(checkpoint.effectCountsBeforeFresh,{main:scope==='main'?0:1,frame:0},'Old pending input reached a replacement document');
   hostCleanup=await transport.control('end',{lease,reason:'turn_end'});assert.equal(hostCleanup.cleanup,'confirmed');checkpoint.retirementConfirmed=true;lease=(await transport.control('begin',{turnId:'pending-'+scope+'-recovery-'+run,ttlMs:600000})).lease;
   await cell('var browser=await cua.getBrowser({id:"chrome"});var row=(await browser.tabs.list()).filter(t=>t.url==='+JSON.stringify(url)+');if(row.length!==1)throw Error("Exact recovery fixture absent");var a=await browser.tabs.get(row[0].id);var state=await a.getState({emit:false});'+lookup+(scope==='frame'?'state=await a.getState({frame:"iframe",emit:false});':'')+'await a.click(ref(state,"button",'+JSON.stringify(scope==='main'?'Stop checkpoint':'Frame pending checkpoint')+'));','fresh-'+scope+'-input');
   await waitFor(async()=> (await events()).filter(e=>e.event===(scope==='main'?'stop-late':'pending-effect')).length===1,'fresh '+scope+' positive control');
  }
  gaps.push('Pending requests were witnessed locally; this live extension trial has no independent upstream actionability barrier. The separate real-Chromium source test witnesses admission.');
  checks.push('Pending old main and frame clicks refused across same-URL replacement; no replacement effect before fresh authority');
  checks.push('Exact retirement confirmed and fresh observations produce one intended main and frame effect each');
 }else if(name==='popups'){
  const inspect=await cell('var before=await a.popups();nodeRepl.write(before);if(!before.tracking.available||!before.tracking.complete)throw Error("Popup tracking permission/readiness unavailable");if(before.popups.length)throw Error("New fixture has historical popup relations");','popup-readiness');
  const popupSelection=selection(),probe=process.env.COMPANION_OPENCLAW_POPUP_PROBE??'none';
  if(probe==='screenshot'){
   const beforeShot=await cell('await a.screenshot();','popup-before-click');
   for(const part of beforeShot.content)if(part.type==='image')await writeFile(root+'/popup-before-click.png',Buffer.from(part.data,'base64'));
   await writeFile(root+'/popup-screenshot-selection.json',JSON.stringify({before:popupSelection,after:selection()},null,2));
  }else if(probe==='wait')await new Promise(r=>setTimeout(r,650));
  else if(probe!=='none')throw Error('Unknown popup diagnostic probe');
  await cell('await a.click(ref(state,"button","Open popup"));','create-popup');
  if(probe==='screenshot'){
   const afterShot=await cell('await a.screenshot();','popup-after-click');
   for(const part of afterShot.content)if(part.type==='image')await writeFile(root+'/popup-after-click.png',Buffer.from(part.data,'base64'));
  }
  await waitFor(async()=> (await api('/tabs')).body.tabs.some(t=>t.url?.includes('/popup?run='+run)),'new popup inventory');
  await cell('var relations=await a.popups();nodeRepl.write(relations);if(!relations.tracking.available||!relations.tracking.complete||relations.popups.length!==1)throw Error("Exact popup relationship absent");var popupId=relations.popups[0].id;var popup=await browser.tabs.get(popupId);state=await popup.getState({emit:false});assertFixture(state);await popup.click(ref(state,"button","Confirm popup"));','exact-popup-parent-effect');
  await waitFor(async()=> (await events()).some(e=>e.event==='popup-click'),'exact popup independent effect');checks.push('Optional popup tracker is available and complete; exact source relation acquires and acts on new popup without URL parent inference');
 }else if(name==='navigation-api'){
  const first=JSON.parse(await readFile(root+'/1-create-and-observe.json','utf8'));let exact;for(const part of first.content)if(part.type==='text')try{const value=JSON.parse(part.text);if(value.targetId&&value.url?.includes(run))exact=value.targetId;}catch{}
  assert.ok(exact,'Exact fixture target absent');const result=await api('/navigate','POST',{targetId:exact,url:fixtureBase+'/second?run='+run});await writeFile(root+'/direct-navigation-response.json',JSON.stringify(result,null,2));assert.equal(result.status,200,'Public navigate failed; exact response retained');assert.equal(result.body.targetId,exact);await waitFor(async()=> (await events()).some(e=>e.event==='second-load'),'direct navigation oracle');checks.push('Direct public URL navigation returns exact target and independent document load');
 }else if(name==='history'){
  const initial=(await events()).filter(e=>e.event==='main-load').length;
  await cell('await a.goto('+JSON.stringify(fixtureBase+'/second?run='+run)+');state=await a.getState({emit:false});if(!state.snapshot.includes("Alternative route"))throw Error("Expected alternate page");await a.back();state=await a.getState({emit:false});if(!state.snapshot.includes("Profile form"))throw Error("Back did not reach original page");await a.forward();state=await a.getState({emit:false});if(!state.snapshot.includes("Alternative route"))throw Error("Forward did not reach alternate page");await a.reload();state=await a.getState({emit:false});if(!state.snapshot.includes("Alternative route"))throw Error("Reload changed the target");await a.back();state=await a.getState({emit:false});','exact-history-workflow');
  const observed=await events();assert.ok(observed.filter(e=>e.event==='second-load').length>=2,'Reload did not fetch the alternate document');assert.ok(observed.filter(e=>e.event==='main-load').length>initial,'History never returned to original document');checks.push('Exact-target goto/back/forward/same-URL reload independently observed; fresh observations required between navigation and input');
 }else if(name==='hover'){
  await cell('await a.hover(ref(state,"button","Save profile"));await a.hover(ref(state,"button","Hover checkpoint"));state=await a.getState({emit:false});nodeRepl.write(state);','background-hover-transition');
  await new Promise(r=>setTimeout(r,300));const backgroundEvents=await events();await writeFile(root+'/background-hover-events.json',JSON.stringify(backgroundEvents,null,2));
  const select='const app=Application("Google Chrome");const target='+JSON.stringify(url)+';let found=false;for(const w of app.windows()){const ts=w.tabs();for(let i=0;i<ts.length;i++)if(ts[i].url()===target&&!found){w.activeTabIndex=i+1;app.activate();w.index=1;found=true;break;}}if(!found)throw Error("Fixture tab absent");';execFileSync('/usr/bin/osascript',['-l','JavaScript','-e',select]);
  await cell('state=await a.getState({emit:false});await a.hover(ref(state,"button","Save profile"));await a.hover(ref(state,"button","Hover checkpoint"));state=await a.getState({emit:false});nodeRepl.write(state);','foreground-hover-transition');
  await new Promise(r=>setTimeout(r,300));const allEvents=await events();await writeFile(root+'/foreground-hover-events.json',JSON.stringify(allEvents,null,2));
  const bg=backgroundEvents.filter(e=>e.event==='hover').length,fg=allEvents.filter(e=>e.event==='hover').length-bg;await writeFile(root+'/hover-comparison.json',JSON.stringify({backgroundHoverEffects:bg,foregroundHoverEffects:fg},null,2));assert.ok(bg>0,'Background hover returned without fixture effect');assert.ok(fg>0,'Foreground hover returned without fixture effect');checks.push('Hover entry transitions independently observed with fixture background and selected');
 }else if(name==='actions'){
  const before=selection();
  await cell('await a.hover(ref(state,"button","Save profile"));await a.hover(ref(state,"button","Hover checkpoint"));','hover');await waitFor(async()=> (await events()).some(e=>e.event==='hover'),'hover oracle');
  const refusedDrag=await cell('await a.drag(ref(state,"button","Drag ticket"),ref(state,"region","Drop ticket here"));','drag-refused',true);assert.equal(refusedDrag.structuredContent.error.delivery,'not_dispatched');assert.equal((await events()).filter(e=>e.event==='drag').length,0);gaps.push('Drag is temporarily unavailable because interrupted pointer release is unconfirmed; this trial proves refusal, not drag support.');
  await cell('state=await a.getState({emit:false});await a.scrollIntoView(ref(state,"link","Open alternate route"));await a.scroll({direction:"up",pixels:200});await a.click(ref(state,"textbox","Full name"));await a.press("A");await a.press("B");await a.click(ref(state,"button","Save profile"));','scroll-and-keyboard');
  await waitFor(async()=> (await events()).some(e=>e.event==='profile'&&e.name==='AB'),'keyboard independent effect');assert.deepEqual(selection(),before);checks.push('Hover, scrolling and keyboard input complete on the exact fixture; disabled drag refuses without a drop or selected-tab change');
 }else if(name==='screenshot'){
  const shot=await cell('var image=await a.screenshot();if(!image.startsWith("data:image/"))throw Error("Screenshot bytes unavailable");','screenshot');assert.equal(shot.content.filter(c=>c.type==='image').length,1);checks.push('Managed screenshot returns real bounded image bytes through the REPL');
 }else if(name==='frame'){
  await cell('await a.type(ref(state,"textbox","Frame comment"),"Inline frame नमस्ते");await a.click(ref(state,"button","Save frame comment"));','inline-cross-origin-frame');await waitFor(async()=> (await events()).some(e=>e.event==='frame'&&e.text==='Inline frame नमस्ते'),'inline frame oracle');checks.push('Main snapshot embedded cross-origin frame refs produce independently observed input');
 }else if(name==='download-api'){
  const first=JSON.parse(await readFile(root+'/1-create-and-observe.json','utf8'));let state;for(const part of first.content)if(part.type==='text')try{const value=JSON.parse(part.text);if(value.targetId&&value.refs)state=value;}catch{}
  assert.ok(state?.targetId);const refs=Object.entries(state.refs).filter(([id,value])=>value.role==='link'&&value.name==='Download receipt');assert.equal(refs.length,1);const result=await api('/download','POST',{targetId:state.targetId,ref:refs[0][0],path:'companion-diagnostic-'+run+'-receipt.txt',timeoutMs:20000});await writeFile(root+'/direct-download-api.json',JSON.stringify(result,null,2));assert.equal(result.status,200,'Direct public download failed; inspect retained response');checks.push('Direct public download endpoint completed');
 }else if(name==='dialogs'){
  for(const [button,type,event,value] of [['Alert action','alert','alert-closed',undefined],['Prompt action','prompt','prompt-result','Prompt नमस्ते'],['Chained action','confirm','chain-result','Chain नमस्ते']]){
    await cell('state=await a.getState({emit:false});await a.click(ref(state,"button",'+JSON.stringify(button)+'));','open-'+type+'-'+event);
    const inspection=await cell('var dialogs=await a.getDialogs();var pendingDialog=dialogs.browserState?.dialogs?.pending?.[0];if(!pendingDialog||pendingDialog.type!=='+JSON.stringify(type)+')throw Error("Expected exact pending dialog");nodeRepl.write(pendingDialog);','inspect-'+event);
    await cell('await a.handleDialog(pendingDialog.id,{accept:true'+(type==='prompt'?',promptText:'+JSON.stringify(value):'')+'});','handle-'+event);
    if(button==='Chained action')await cell('dialogs=await a.getDialogs();pendingDialog=dialogs.browserState?.dialogs?.pending?.[0];if(!pendingDialog||pendingDialog.type!=="prompt")throw Error("Expected next exact chained prompt");await a.handleDialog(pendingDialog.id,{accept:true,promptText:'+JSON.stringify(value)+'});','handle-chained-prompt');
    await waitFor(async()=> (await events()).some(e=>e.event===event&&(value===undefined||e.value===value)),'dialog effect '+event);
  }
  checks.push('Alert, Unicode prompt and chained confirm→prompt use exact pending IDs with independent fixture effects');
  await cell('state=await a.getState({emit:false});await a.click(ref(state,"button","Confirm action"));','open-dialog-before-stop');hostCleanup=await transport.control('end',{lease,reason:'stop'});assert.equal(hostCleanup.cleanup,'confirmed');lease=(await transport.control('begin',{turnId:'dialog-recovery-'+run,ttlMs:600000})).lease;
  await cell('var browser=await cua.getBrowser({id:"chrome"});var rows=(await browser.tabs.list()).filter(t=>t.url==='+JSON.stringify(url)+');if(rows.length!==1)throw Error("Exact recovery target absent");var a=await browser.tabs.get(rows[0].id);var state=await a.getState({emit:false});'+lookup+'await a.click(ref(state,"button","Save profile"));','fresh-input-after-dialog-stop');await waitFor(async()=> (await events()).some(e=>e.event==='profile'),'fresh input after dialog stop');checks.push('Stop with owned pending dialog confirms retirement; fresh turn reacquires and acts');
 }else if(name==='dialog'){
  const r=await cell('await a.click(ref(state,"button","Confirm action"));nodeRepl.write(await a.getDialogs());','open-and-inspect-dialog');
  const values=r.content.filter(c=>c.type==='text').map(c=>{try{return JSON.parse(c.text)}catch{return undefined}}).filter(Boolean);const pending=values.at(-1);await writeFile(root+'/dialog-state.json',JSON.stringify(pending,null,2));
  await cell('var dialogs=await a.getDialogs();nodeRepl.write(dialogs);','dialog-state');
  const oracle=await events();if(oracle.some(e=>e.event==='dialog'&&e.accepted===false))throw Error('Confirm action was dismissed before explicit acceptance');
  else{await cell('var d=dialogs.browserState?.dialogs?.pending?.[0];if(!d)throw Error("No pending dialog ID");await a.handleDialog(d.dialogId??d.id,{accept:true});','accept-dialog');await waitFor(async()=> (await events()).some(e=>e.event==='dialog'&&e.accepted===true),'accepted dialog oracle');checks.push('explicit dialog acceptance independently verified');}
 }else if(name==='download'){
  const result=await cell('await a.download(ref(state,"link","Download receipt"),"receipt.txt");','unsupported-download-no-dispatch',true);assert.equal(result.structuredContent.error.delivery,'not_dispatched');assert.equal((await events()).filter(e=>e.event==='download-request').length,0);checks.push('Unsupported saved-artifact download explicitly refuses before input; independent server receives no download request');gaps.push('Saved artifacts are unavailable through the extension transport; this refusal is not download feature acceptance.');
 }else{
  const pending=cell('await a.click(ref(state,"button","Stop checkpoint"));','pending-disabled-click',true);
  await new Promise(r=>setTimeout(r,600));const stopAt=performance.now();hostCleanup=await transport.control('end',{lease,reason:'stop'});const stopReceiptMs=performance.now()-stopAt;const oldLease=lease;lease=undefined;await pending;
  await fetch(fixtureBase+'/release?run='+run+'&allow=1');await new Promise(r=>setTimeout(r,1000));assert.equal((await events()).filter(e=>e.event==='stop-late').length,0);
  checks.push('Stop during a pending disabled-control click aborts the client request; zero late fixture clicks in the one-second observation window');
  gaps.push('Pending HTTP request was observed locally; upstream locator admission was not independently instrumented.');
  if(hostCleanup.cleanup==='confirmed')checks.push('Owned API profile Stop returns confirmed host retirement');else gaps.push('Public API supplies no per-controller cleanup acknowledgement; host retirement remains '+hostCleanup.cleanup+'. No takeover is permitted.');
  trace.push({label:'stop-receipt',elapsedMs:stopReceiptMs,lateEffectObservationMs:1000,receipt:hostCleanup});
  const retired=await client.callTool({name:'js',arguments:{lease:oldLease,code:'throw Error("Retired code must not run")'}});assert.equal(retired.isError,true);checks.push('Retired authority refuses further evaluator execution');
  if(hostCleanup.cleanup==='confirmed'){
    lease=(await transport.control('begin',{turnId:'recovery-'+run,ttlMs:600000})).lease;
    await cell('if(typeof a!=="undefined"||typeof remembered!=="undefined")throw Error("Retired bindings survived");var browser=await cua.getBrowser({id:"chrome"});var exact=(await browser.tabs.list()).filter(t=>t.url==='+JSON.stringify(url)+');if(exact.length!==1)throw Error("Recovery target identity unavailable");var fresh=await browser.tabs.get(exact[0].id);var state=await fresh.getState({emit:false});'+lookup+'await fresh.click(ref(state,"button","Stop checkpoint"));','fresh-turn-recovery');
    await waitFor(async()=> (await events()).filter(e=>e.event==='stop-late').length===1,'one fresh recovery click');checks.push('Fresh turn clears bindings, reacquires the same existing fixture and produces exactly one intentional effect');
  }


 }
 if(lease&&managed)try{await cell('var remaining=(await browser.tabs.list()).filter(t=>t.url.includes('+JSON.stringify(run)+'));for(var row of remaining){var disposable=await browser.tabs.get(row.id);assertFixture(await disposable.getState({emit:false}));await disposable.close();}','explicit-fixture-cleanup');}catch(error){partialFailures.push('explicit fixture closure/rebind: '+error.message);const inventory=await api('/tabs');const diagnosis={inventory,snapshots:[]};for(const row of inventory.body.tabs??[])if(row.url?.includes(run))diagnosis.snapshots.push(await api('/snapshot?targetId='+row.targetId+'&format=ai'));await writeFile(root+'/closure-api-diagnosis.json',JSON.stringify(diagnosis,null,2));}
 if(lease){hostCleanup=await transport.control('end',{lease,reason:'turn_end'});lease=undefined;}
}catch(error){failure=String(error.stack??error);}
finally{
 if(signalRetirement)try{await signalRetirement;}catch(error){gaps.push('Interrupted exact host retirement refused: '+error.message);}
 if(interrupted&&!failure)failure='Trial interrupted: '+interrupted;
 if(lease)try{hostCleanup=await transport.control('end',{lease,reason:'stop'});}catch(error){gaps.push('Host retirement refused: '+error.message);}
 if(managed)try{const lines=(await readFile(managed.serviceRoot+'/owner/gateway.log','utf8')).split('\n').filter(v=>v.includes('Download protocol observation:'));await writeFile(root+'/download-protocol-observations.json',JSON.stringify(lines,null,2));}catch{}
 try{await client.close();await transport.close();}catch(error){gaps.push('Prototype transport retirement: '+error.message);}
 // Independent lab cleanup of only this run's disposable targets.
 if(!managed)try{const result=await api('/tabs');if(result.status!==200||!Array.isArray(result.body.tabs))throw Error('Inventory incomplete during cleanup');const rows=result.body.tabs.filter(t=>t.url?.includes(run));for(const row of rows)await api('/tabs/'+encodeURIComponent(row.targetId),'DELETE');}catch(error){gaps.push('Public API cleanup incomplete: '+error.message);}
 try{const script='const app=Application("Google Chrome");const run='+JSON.stringify(run)+';let remaining=0,closed=0;for(const w of app.windows())for(const t of w.tabs()){const url=t.url();if((url.startsWith("http://127.0.0.1:")||url.startsWith("http://localhost:"))&&url.includes(run)){remaining++;t.close();closed++}}JSON.stringify({remainingBeforeFallback:remaining,closed});';await writeFile(root+'/close-fixtures.js',script);const result=JSON.parse(execFileSync('/usr/bin/osascript',['-l','JavaScript',root+'/close-fixtures.js'],{encoding:'utf8'}));const verify='const app=Application("Google Chrome");const run='+JSON.stringify(run)+';JSON.stringify(app.windows().flatMap(w=>w.tabs().map(t=>t.url())).filter(url=>url.includes(run)).length);';cleanupConfirmed=JSON.parse(execFileSync('/usr/bin/osascript',['-l','JavaScript','-e',verify],{encoding:'utf8'}))===0;if(result.closed)gaps.push('Independent native test cleanup closed '+result.closed+' remaining fixture tab(s); this is not public API closure evidence.');}catch(error){gaps.push('Independent fixture cleanup unconfirmed: '+error.message);}
 try{const path=process.env.HOME+'/Downloads/parity-'+run+'.txt';const info=await lstat(path);const expected=Buffer.from('receipt-for-'+run+'\n');if(!info.isFile()||info.isSymbolicLink()||info.size!==expected.length||!expected.equals(await readFile(path)))throw Error('Fixture download identity/content mismatch');await rename(path,root+'/browser-managed-receipt.txt');browserDownloadEvidence={savedByChrome:true,exactContentVerified:true,path:root+'/browser-managed-receipt.txt',publicDownloadAcknowledged:checks.includes('saved download file content independently verified')};}catch(error){if(error.code!=='ENOENT')gaps.push('Fixture download preservation: '+error.message);}
 await writeFile(root+'/fixture-events.json',JSON.stringify(await events(),null,2)).catch(error=>gaps.push('Final fixture oracle unavailable: '+error.message));
 process.removeListener('SIGTERM',onTerm);process.removeListener('SIGINT',onInt);
 fixture.kill('SIGTERM');await new Promise(resolve=>{if(fixture.exitCode!==null||fixture.signalCode!==null)resolve();else fixture.once('exit',resolve);});
 const afterExecution=await executionIdentity();const executionBuildUnchanged=JSON.stringify(afterExecution)===JSON.stringify(executedFilesSHA256);if(!executionBuildUnchanged){partialFailures.push('Execution artifacts changed during trial; experiment invalid');await writeFile(root+'/changed-execution-files.json',JSON.stringify(afterExecution,null,2));}
 const adapterFilesSHA256={};for(const path of ['src/openclaw-browser-provider.ts','src/browser-contract.ts','src/browser-facade.ts','src/server.ts','dist/openclaw-browser-provider.js','scripts/openclaw-api-acceptance.mjs'])adapterFilesSHA256[path]=createHash('sha256').update(await readFile(path)).digest('hex');const report={root,name,run,fixtureBase,executionBuildUnchanged,executedFilesInventorySHA256:createHash('sha256').update(JSON.stringify(executedFilesSHA256)).digest('hex'),release:cfg.version,commit:cfg.commit,retirementMode:managed?'managed-exact-session':process.env.COMPANION_OPENCLAW_OWNED_SERVICE==='1'?'exclusive-profile':'client-only',adapterFilesSHA256,checks,gaps,trace,hostCleanup,failure,partialFailures,browserDownloadEvidence,pendingNavigationObservations,fixtureCleanupConfirmed:cleanupConfirmed,scope:'public HTTP API via real CUA MCP/REPL; disposable main-profile fixture only',productionDesktopLeaseUsed:!!managed};await writeFile(root+'/report.json',JSON.stringify(report,null,2));console.log(JSON.stringify(report));if(failure||partialFailures.length||!cleanupConfirmed)process.exitCode=1;
}

import test from 'node:test';
import assert from 'node:assert/strict';
import {validateConfig,selectProofTarget,runApprovedProof,ProofFailure} from '../scripts/chrome-approved-session-proof.mjs';
const config={endpoint:'ws://127.0.0.1:9222/devtools/browser',expectedURL:'https://fixture.invalid/'};
const targets=()=>[{type:'tab',targetId:'tab-one',embedderData:{tabActive:true}},{type:'page',targetId:'page-one',parentId:'tab-one',url:config.expectedURL}];
test('UI-advertised canonical endpoint accepted, foreign and credential-bearing destinations refused',()=>{
  assert.deepEqual(validateConfig(config),{...config,targetMode:'active-tab'});
  for(const endpoint of ['ws://elsewhere.invalid:9222/devtools/browser','ws://127.0.0.1:9222/devtools/browser?secret=x','ws://user:secret@127.0.0.1:9222/devtools/browser'])assert.throws(()=>validateConfig({...config,endpoint}),ProofFailure);
  assert.throws(()=>validateConfig({...config,expectedURL:'https://user:secret@fixture.invalid/'}),ProofFailure);
});
test('selection requires exact tab/page parent relationship and observed URL, not URL similarity',()=>{
  assert.equal(selectProofTarget(targets(),config.expectedURL).page.targetId,'page-one');
  for(const change of [t=>t[1].parentId='other',t=>t[1].url='https://other.invalid/',t=>t.push({...t[1],targetId:'duplicate'}),t=>t.push({type:'tab',targetId:'other-active',embedderData:{tabActive:true}}),t=>delete t[0].embedderData]){const t=targets();change(t);assert.throws(()=>selectProofTarget(t,config.expectedURL),ProofFailure);}
});
function fake({navigation=false,switched=false}={}){
  const calls=[];let frames=0,inventory=0;
  const page={url:()=>config.expectedURL,locator:selector=>{assert.equal(selector,'html');return {ariaSnapshot:async()=>{calls.push('snapshot');return '- heading PRIVATE';}};}};
  const context={pages:()=>[page],newCDPSession:async()=>({send:async method=>{
    calls.push(method);
    if(method==='Target.getTargetInfo')return {targetInfo:{targetId:'page-one'}};
    if(method==='Page.getFrameTree')return {frameTree:{frame:{id:'frame',loaderId:navigation&&++frames>1?'changed':'loader'}}};
    assert.fail(method);
  },detach:async()=>calls.push('page-session-detach')})};
  const browser={contexts:()=>[context],newBrowserCDPSession:async()=>({send:async(method,args)=>{
    calls.push(method);
    if(method==='Target.getTargets'){assert.deepEqual(args.filter,[{type:'tab',exclude:false},{type:'page',exclude:false},{exclude:true}]);const t=targets();if(switched&&++inventory>1)t[0].embedderData.tabActive=false;return {targetInfos:t};}
    if(method==='Browser.getWindowForTarget')return {windowId:17};
    assert.fail(method);
  },detach:async()=>calls.push('browser-session-detach')}),close:async()=>calls.push('disconnect')};
  const loadPlaywright=async()=>({chromium:{connectOverCDP:async(endpoint,options)=>{assert.equal(endpoint,config.endpoint);assert.equal(options.noDefaults,true);calls.push('connect');return browser;}}});
  return {calls,loadPlaywright};
}
test('single connection reads exact page with stable document, emits no page payload and disconnects',async()=>{
  const f=fake(),report=await runApprovedProof(config,f);assert.equal(report.status,'completed');assert.equal(report.cleanup,'disconnected');assert.equal(report.documentValidated,true);assert.equal(f.calls.filter(x=>x==='connect').length,1);assert.equal(f.calls.at(-1),'disconnect');assert.doesNotMatch(JSON.stringify(report),/PRIVATE|fixture.invalid|tab-one|page-one/);
});
test('navigation or selection changes fail and still disconnect',async()=>{
  for(const options of [{navigation:true},{switched:true}]){const f=fake(options),report=await runApprovedProof(config,f);assert.equal(report.status,'unavailable');assert.equal(report.cleanup,'disconnected');assert.equal(f.calls.at(-1),'disconnect');}
});

test('explicit observed-page proof can read a preidentified page without claiming active-tab metadata',async()=>{
  const f=fake();const original=f.loadPlaywright;
  f.loadPlaywright=async()=>{const module=await original();const connect=module.chromium.connectOverCDP;module.chromium.connectOverCDP=async(...args)=>{const browser=await connect(...args);const session=await browser.newBrowserCDPSession();const send=session.send;session.send=async(method,args)=>{const result=await send(method,args);if(method==='Target.getTargets')result.targetInfos=result.targetInfos.filter(t=>t.type==='page');return result;};browser.newBrowserCDPSession=async()=>session;return browser;};return module;};
  const report=await runApprovedProof({...config,targetMode:'native-observed-unique-page'},f);
  assert.equal(report.status,'completed');assert.equal(report.exactTabPageRelationship,false);assert.equal(report.selectionProof,'native-observed-unique-page');assert.equal(report.inventory.tabTargets,0);assert.equal(report.documentValidated,true);assert.equal(report.activeSelectionValidated,false);assert.equal(report.foregroundMapping,'unverified');
});
test('active-tab failure retains only sanitized inventory shape and cannot silently switch modes',async()=>{
  const f=fake(),original=f.loadPlaywright;
  f.loadPlaywright=async()=>{const module=await original();const connect=module.chromium.connectOverCDP;module.chromium.connectOverCDP=async(...args)=>{const browser=await connect(...args),session=await browser.newBrowserCDPSession();const send=session.send;session.send=async(method,args)=>{const result=await send(method,args);if(method==='Target.getTargets')delete result.targetInfos[0].embedderData;return result;};browser.newBrowserCDPSession=async()=>session;return browser;};return module;};
  const report=await runApprovedProof(config,f);assert.equal(report.status,'unavailable');assert.equal(report.inventory.activeMetadataTargets,0);assert.ok(!f.calls.includes('snapshot'));assert.doesNotMatch(JSON.stringify(report),/fixture.invalid|page-one/);
});

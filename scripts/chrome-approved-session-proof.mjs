#!/usr/bin/env node
/** One approved CDP connection; metadata-only output and no page input/navigation. */
import {constants} from 'node:fs';
import {open} from 'node:fs/promises';
import {isAbsolute,resolve} from 'node:path';
import {fileURLToPath,pathToFileURL} from 'node:url';
import {fork} from 'node:child_process';

export class ProofFailure extends Error{constructor(code,phase){super(code);this.code=code;this.phase=phase;}}
const refuse=(code,phase)=>{throw new ProofFailure(code,phase);};
export function validateConfig(config){
  if(!config||typeof config!=='object')refuse('invalid_config','configuration');
  let endpoint,url;
  try{endpoint=new URL(config.endpoint);url=new URL(config.expectedURL);}catch{refuse('invalid_config','configuration');}
  if(endpoint.protocol!=='ws:'||!['127.0.0.1','[::1]'].includes(endpoint.hostname)||!endpoint.port||endpoint.username||endpoint.password||endpoint.search||endpoint.hash||!/^\/devtools\/browser(?:\/[a-zA-Z0-9-]{1,128})?$/.test(endpoint.pathname))refuse('invalid_endpoint','configuration');
  if(!['http:','https:'].includes(url.protocol)||url.username||url.password)refuse('public_page_required','configuration');
  const targetMode=config.targetMode??'active-tab';
  if(!['active-tab','native-observed-unique-page'].includes(targetMode))refuse('invalid_target_mode','configuration');
  return {endpoint:endpoint.href,expectedURL:url.href,targetMode};
}
export async function readConfig(path){
  if(!isAbsolute(path))refuse('absolute_config_required','configuration');
  let file;try{
    file=await open(path,constants.O_RDONLY|constants.O_NOFOLLOW|constants.O_NONBLOCK);const stat=await file.stat();
    if(!stat.isFile()||stat.uid!==process.getuid()||(stat.mode&0o077)!==0||stat.size>8192)refuse('private_config_required','configuration');
    const data=Buffer.alloc(8193),{bytesRead}=await file.read(data,0,data.length,0);
    if(bytesRead>8192)refuse('invalid_config','configuration');
    return validateConfig(JSON.parse(data.subarray(0,bytesRead).toString('utf8')));
  }catch(error){if(error instanceof ProofFailure)throw error;refuse('config_unavailable','configuration');}finally{await file?.close();}
}
export function selectProofTarget(targets,expectedURL){
  if(!Array.isArray(targets)||targets.length>512)refuse('inventory_unavailable','target_resolution');
  const tabs=targets.filter(t=>t.type==='tab'),pages=targets.filter(t=>t.type==='page');
  if(tabs.length===0||tabs.some(t=>typeof t.embedderData?.tabActive!=='boolean'))refuse('active_metadata_unavailable','target_resolution');
  const active=tabs.filter(t=>t.embedderData.tabActive);
  if(active.length!==1)refuse('active_window_ambiguous','target_resolution');
  const tab=active[0],matches=pages.filter(p=>p.parentId===tab.targetId&&!p.subtype);
  if(matches.length!==1)refuse('tab_page_mapping_unavailable','target_resolution');
  const page=matches[0];
  if(page.url!==expectedURL)refuse('observed_tab_changed','target_resolution');
  if(typeof tab.targetId!=='string'||typeof page.targetId!=='string'||tab.targetId===page.targetId)refuse('invalid_identity','target_resolution');
  return {tab,page,counts:{tabTargets:tabs.length,pageTargets:pages.length,activeTabTargets:active.length}};
}
export function inventorySummary(targets,expectedURL){
  if(!Array.isArray(targets))return {inventoryAvailable:false};
  const tabs=targets.filter(t=>t?.type==='tab'),pages=targets.filter(t=>t?.type==='page');
  return {inventoryAvailable:true,totalTargets:targets.length,tabTargets:tabs.length,pageTargets:pages.length,activeMetadataTargets:tabs.filter(t=>typeof t.embedderData?.tabActive==='boolean').length,activeTabTargets:tabs.filter(t=>t.embedderData?.tabActive===true).length,pageParentLinks:pages.filter(t=>typeof t.parentId==='string').length,expectedPageMatches:pages.filter(t=>t.url===expectedURL&&!t.subtype).length};
}
function selectObservedPage(targets,expectedURL){
  if(!Array.isArray(targets)||targets.length>512)refuse('inventory_unavailable','target_resolution');
  const matches=targets.filter(t=>t?.type==='page'&&t.url===expectedURL&&!t.subtype);
  if(matches.length!==1)refuse('observed_page_ambiguous_or_unavailable','target_resolution');
  if(typeof matches[0].targetId!=='string')refuse('invalid_identity','target_resolution');
  return {page:matches[0],counts:inventorySummary(targets,expectedURL)};
}
export async function runApprovedProof(config,{loadPlaywright=()=>import('playwright-core'),onPhase=()=>{}}={}){
  const options=validateConfig(config),phases=[],started=performance.now();let browser,session;
  const phase=async(name,work)=>{onPhase(name);const start=performance.now();try{const result=await work();phases.push({phase:name,outcome:'completed',elapsedMs:performance.now()-start});return result;}catch(error){phases.push({phase:name,outcome:'failed',elapsedMs:performance.now()-start});throw error;}};
  let result,summary,cleanup='not_connected';
  try{
    const {chromium}=await loadPlaywright();
    browser=await phase('connect',()=>chromium.connectOverCDP(options.endpoint,{noDefaults:true,timeout:45000}));
    session=await browser.newBrowserCDPSession();
    const inventory=()=>session.send('Target.getTargets',{filter:[{type:'tab',exclude:false},{type:'page',exclude:false},{exclude:true}]});
    const before=await phase('inventory',inventory);
    summary=inventorySummary(before.targetInfos,options.expectedURL);
    const choose=options.targetMode==='active-tab'?selectProofTarget:selectObservedPage;
    const selected=choose(before.targetInfos,options.expectedURL);
    const window=await session.send('Browser.getWindowForTarget',{targetId:selected.page.targetId});
    if(!Number.isSafeInteger(window.windowId)||window.windowId<=0)refuse('window_identity_unavailable','target_resolution');
    const candidates=[];
    for(const context of browser.contexts())for(const page of context.pages()){
      // Only the already-observed URL is eligible for session inspection; exact
      // CDP target identity, not a URL match, authorizes the subsequent read.
      if(page.url()!==options.expectedURL)continue;
      const pageSession=await context.newCDPSession(page);
      try{const {targetInfo}=await pageSession.send('Target.getTargetInfo');if(targetInfo.targetId===selected.page.targetId)candidates.push({page,context});}finally{await pageSession.detach();}
    }
    if(candidates.length!==1)refuse('exact_page_unavailable','target_resolution');
    const {page,context}=candidates[0],pageSession=await context.newCDPSession(page);
    try{
      const frameBefore=await pageSession.send('Page.getFrameTree');
      const state=await phase('snapshot',()=>page.locator('html').ariaSnapshot({timeout:5000}));
      const frameAfter=await pageSession.send('Page.getFrameTree');
      const a=frameBefore.frameTree?.frame,b=frameAfter.frameTree?.frame;
      if(!a?.id||!a.loaderId||a.id!==b?.id||a.loaderId!==b?.loaderId)refuse('document_changed','document_validation');
      const after=choose((await inventory()).targetInfos,options.expectedURL);
      if(after.tab?.targetId!==selected.tab?.targetId||after.page.targetId!==selected.page.targetId)refuse('target_changed','document_validation');
      const afterWindow=await session.send('Browser.getWindowForTarget',{targetId:selected.page.targetId});
      if(afterWindow.windowId!==window.windowId)refuse('window_changed','document_validation');
      result={schemaVersion:1,status:'completed',singleBrowserConnection:true,inventory:summary,exactTabPageRelationship:options.targetMode==='active-tab',selectionProof:options.targetMode,expectedNativePageMatched:true,documentValidated:true,observedTargetUnchanged:true,activeSelectionValidated:options.targetMode==='active-tab',snapshotBytes:Buffer.byteLength(state),foregroundMapping:'unverified',elapsedMs:performance.now()-started,phases};
    }finally{await pageSession.detach();}
  }catch(error){result={schemaVersion:1,status:'unavailable',code:error instanceof ProofFailure?error.code:'connection_or_protocol_failed',phase:error instanceof ProofFailure?error.phase:'connect_or_read',elapsedMs:performance.now()-started,phases,...(summary?{inventory:summary}:{})};}
  finally{
    if(browser){
      try{await session?.detach();await browser.close();cleanup='disconnected';}
      catch{cleanup='disconnect_unconfirmed';}
    }
  }
  return {...result,cleanup};
}
export function superviseApprovedProof(config,{deadlineMs=60000,signal}={}){
  validateConfig(config);
  if(signal?.aborted)return Promise.resolve({status:'unavailable',code:'cancelled',cleanup:'not_connected'});
  return new Promise(resolve=>{
    const child=fork(fileURLToPath(import.meta.url),['--worker'],{execArgv:[],stdio:['ignore','ignore','ignore','ipc']});
    let result,reason,phase='connect',killTimer,exitTimer,done=false;
    const finish=report=>{if(done)return;done=true;clearTimeout(timer);clearTimeout(killTimer);clearTimeout(exitTimer);signal?.removeEventListener('abort',abort);resolve(report);};
    const stop=code=>{if(reason)return;reason=code;child.kill('SIGTERM');killTimer=setTimeout(()=>child.kill('SIGKILL'),500);exitTimer=setTimeout(()=>finish({status:'unavailable',code,phase,processExit:'unconfirmed'}),2500);};
    const abort=()=>stop('cancelled');const timer=setTimeout(()=>stop('proof_deadline'),deadlineMs);
    signal?.addEventListener('abort',abort,{once:true});if(signal?.aborted)abort();
    child.on('message',message=>{if(message?.kind==='phase'&&['connect','inventory','snapshot'].includes(message.phase))phase=message.phase;if(message?.kind==='result')result=message.result;});
    child.once('error',()=>stop('proof_process_failed'));
    child.once('exit',code=>finish(reason?{status:'unavailable',code:reason,phase,processExit:'confirmed'}:code===0&&result?{...result,processExit:'confirmed'}:{status:'unavailable',code:'proof_process_failed',phase,processExit:'confirmed'}));
    child.send(config,error=>{if(error)stop('proof_process_failed');});
  });
}
if(process.argv[1]&&pathToFileURL(resolve(process.argv[1])).href===import.meta.url){
  if(process.argv[2]==='--worker'&&process.send){process.once('message',async config=>{const result=await runApprovedProof(config,{onPhase:phase=>process.send?.({kind:'phase',phase})});process.send?.({kind:'result',result},undefined,{},()=>process.disconnect());});}
  else{
    const args=process.argv.slice(2);
    if(args.length!==3||args[0]!=='--authorized'||args[1]!=='--config'){process.stdout.write(JSON.stringify({status:'unavailable',code:'explicit_authorization_and_private_config_required'})+'\n');process.exit(2);}
    try{const config=await readConfig(args[2]),controller=new AbortController();process.once('SIGINT',()=>controller.abort());process.once('SIGTERM',()=>controller.abort());const report=await superviseApprovedProof(config,{signal:controller.signal});process.stdout.write(JSON.stringify(report,null,2)+'\n');process.exitCode=report.status==='completed'?0:1;}
    catch(error){process.stdout.write(JSON.stringify({status:'unavailable',code:error instanceof ProofFailure?error.code:'proof_failed'})+'\n');process.exitCode=1;}
  }
}

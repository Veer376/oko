/**
 * Browser/session mapping adapted from Microsoft Playwright v1.64.1
 * packages/playwright-core/src/tools/mcp/{browserModel,cdpRelay}.ts.
 * Copyright (c) Microsoft Corporation. Licensed under Apache-2.0.
 * Companion changes: separate inventory/acquisition, authenticated native-host
 * rendezvous, controller fencing and explicit exact-target ownership.
 */
import {createServer,type Server} from 'node:http';
import {constants} from 'node:fs';
import {createRequire} from 'node:module';
import {randomBytes,randomUUID,timingSafeEqual} from 'node:crypto';
import {mkdir,writeFile,readFile,lstat,unlink,open,link} from 'node:fs/promises';
import {isAbsolute,join} from 'node:path';
import {chromium,type Browser,type BrowserContext,type Page} from 'playwright-core';
import {NoDispatchError,type DispatchContext} from './contract.js';
import type {BrowserConnection,BrowserDownloadRecord,BrowserDownloadSnapshot} from './browser-provider.js';
import {extensionPointerPreparation} from './extension-focus.js';
const require=createRequire(import.meta.url);
const {WebSocketServer}=require('ws');
type Value=Record<string,any>;
type DownloadStatus={overflow:boolean;invalidEvents:boolean;unattributedProgress:boolean};
type Session={tabId:number;sessionId:string;targetInfo:Value;children:Set<string>;childTargets:Map<string,string>;downloadStatus:DownloadStatus};
type Download={session:Session;frameId:string;record:BrowserDownloadRecord};
export interface PairedRelayConfig {root:string;extensionId:string;profileId:string;timeoutMs?:number}
const uuid=(v:unknown):v is string=>typeof v==='string'&&/^[0-9a-f-]{36}$/i.test(v);
const object=(v:unknown):Value=>v&&typeof v==='object'&&!Array.isArray(v)?v as Value:{};
const safeCode=(v:unknown)=>typeof v==='string'&&/^[a-z_]{1,80}$/.test(v)?v:'extension_operation_failed';
// A JavaScript dialog can hold its admitted CDP input response until handled.
// Allow the provider's finite 30-second action ceiling plus 15 seconds to drain;
// timeout still fences the exact relay and never replays the command.
const extensionCommandTimeoutMs=45000;

/** One authenticated extension connection and one admitted CDP controller. */
export class PairedRelay {
  private server?:Server;private wss?:any;private extension?:any;private cdp?:any;
  private readonly identity=randomUUID();private readonly secret=randomBytes(32).toString('base64url');
  private readonly extensionPath='/extension/'+randomBytes(32).toString('base64url');
  private readonly cdpPath='/cdp/'+randomBytes(32).toString('base64url');
  private endpoint='';private record='';private starting?:Promise<void>;
  private connected?:{resolve:()=>void;reject:(error:Error)=>void};private ready?:Promise<void>;
  private serial=0;private pending=new Map<number,{resolve:(value:any)=>void;reject:(error:Error)=>void;timer:NodeJS.Timeout}>();
  private initialization=new Map<string,{promise:Promise<void>;resolve:()=>void;reject:(error:Error)=>void}>();
  private browserSessions=new Set<string>();private sessions=new Map<string,Session>();private inspections=new Map<string,Session>();private tabCounter=0;
  private downloadRecords=new Map<string,Download>();private pageTargets=new WeakMap<Page,Session>();
  private browser?:Browser;private context?:BrowserContext;private pwStarting?:Promise<void>;
  private controllerContext?:DispatchContext;private epoch=randomUUID();private activationAttempted=false;private active=false;private fenced=false;private closed=false;private broken=false;
  private retirement?:Promise<void>;private retiring=false;private browserEpoch?:string;private created=new Set<string>();
  constructor(private readonly config:PairedRelayConfig){
    if(!isAbsolute(config.root)||!/[a-p]{32}/.test(config.extensionId)||config.extensionId.length!==32||!uuid(config.profileId))throw new Error('Explicit paired profile, extension identity and private root required');
  }
  private admit(context?:DispatchContext){
    context?.authorize?.();
    this.controllerContext?.authorize?.();
    if(this.controllerContext?.signal.aborted)throw new NoDispatchError('Browser controller revoked');
    if(this.closed||this.fenced||this.broken||context?.signal.aborted)throw new NoDispatchError('Paired browser connection retired or unavailable; no input sent');
  }
  async start():Promise<void>{
    this.admit();if(this.starting)return this.starting;
    this.starting=(async()=>{
      await mkdir(this.config.root,{recursive:true,mode:0o700});
      const stat=await lstat(this.config.root);if(!stat.isDirectory()||stat.isSymbolicLink()||stat.uid!==process.getuid?.()||stat.mode&0o077)throw new Error('Pairing root must be an owned private directory');
      const file=await open(join(this.config.root,'config.json'),constants.O_RDONLY|constants.O_NOFOLLOW);let config:any;
      try{const info=await file.stat();if(!info.isFile()||info.uid!==process.getuid?.()||info.mode&0o077||info.size>16384)throw new Error('Private browser pairing record required');config=JSON.parse(await file.readFile('utf8'));}finally{await file.close();}
      if(config.version!==1||config.root!==this.config.root||config.extensionId!==this.config.extensionId||config.pairedProfileId!==this.config.profileId)throw new NoDispatchError('Browser profile is not paired with this runtime');
      this.admit();this.ready=new Promise((resolve,reject)=>{this.connected={resolve,reject};});void this.ready.catch(()=>{});
      const server=createServer((_req,res)=>{res.writeHead(404);res.end();});this.server=server;
      const wss=new WebSocketServer({noServer:true,maxPayload:16*1024*1024});this.wss=wss;
      server.on('upgrade',(req,socket,head)=>{
        const path=req.url,origin=req.headers.origin;
        const local=['127.0.0.1','::ffff:127.0.0.1'].includes(req.socket.remoteAddress??'');
        const extension=path===this.extensionPath&&origin==='chrome-extension://'+this.config.extensionId;
        const cdp=path===this.cdpPath&&!origin;
        if(!local||(!extension&&!cdp)||this.closed){socket.destroy();return;}
        wss.handleUpgrade(req,socket,head,(ws:any)=>extension?this.attachExtension(ws):this.attachCDP(ws));
      });
      await new Promise<void>((resolve,reject)=>{server.once('error',reject);server.listen(0,'127.0.0.1',resolve);});
      const address=server.address();if(!address||typeof address==='string')throw new Error('Browser relay listen failed');
      this.endpoint='ws://127.0.0.1:'+address.port;this.admit();
      const registry=join(this.config.root,'connections');await mkdir(registry,{recursive:true,mode:0o700});
      const dir=await lstat(registry);if(!dir.isDirectory()||dir.isSymbolicLink()||dir.uid!==process.getuid?.()||dir.mode&0o077)throw new Error('Invalid browser registry');
      const record=join(registry,this.identity+'.json');
      // Publish a complete private ticket atomically. Native-host directory
      // notifications must never expose a newly created, partially written JSON.
      const staging=join(this.config.root,'.connection-'+this.identity+'-pending');
      const ticket=await open(staging,'wx',0o600);
      try{
        try{await ticket.writeFile(JSON.stringify({version:1,id:this.identity,endpoint:this.endpoint+this.extensionPath,secret:this.secret,pid:process.pid,extensionId:this.config.extensionId})+'\n');}finally{await ticket.close();}
        this.admit();await link(staging,record);this.record=record;this.admit();
      }finally{await unlink(staging);}
    })();
    try{await this.starting;}catch(error){await this.disposeSockets();throw error;}
  }
  private attachExtension(ws:any){
    if(this.extension||this.fenced||this.broken){ws.close(1008,'Connection unavailable');return;}
    let authenticated=false;const timer=setTimeout(()=>ws.close(1008,'Handshake timeout'),3000);
    ws.on('error',()=>{});
    ws.on('message',(data:Buffer)=>{
      let message:Value;try{message=object(JSON.parse(data.toString()));}catch{ws.close(1008,'Invalid message');return;}
      if(!authenticated){
        const supplied=Buffer.from(typeof message.secret==='string'?message.secret:'');const expected=Buffer.from(this.secret);
        if(this.extension||message.type!=='hello'||message.version!==1||message.profileId!==this.config.profileId||supplied.length!==expected.length||!timingSafeEqual(supplied,expected)) {clearTimeout(timer);ws.close(1008,'Authentication refused');return;}
        authenticated=true;clearTimeout(timer);this.extension=ws;ws.send(JSON.stringify({type:'ready',version:1}));this.connected?.resolve();return;
      }
      if(this.extension!==ws)return;
      if(Number.isSafeInteger(message.id)){
        const call=this.pending.get(message.id);if(!call)return;this.pending.delete(message.id);clearTimeout(call.timer);
        if(message.error)call.reject(new Error(safeCode(object(message.error).code)));else call.resolve(message.result);
      }else if(typeof message.method==='string'){
        try{this.event(message.method,message.params);}catch{this.broken=true;this.fenced=true;this.cdp?.close(1011,'Browser event processing failed');ws.close(1011,'Browser event processing failed');}
      }
    });
    ws.on('close',()=>{
      clearTimeout(timer);if(this.extension!==ws)return;this.extension=undefined;this.broken=true;this.fenced=true;
      for(const call of this.pending.values()){clearTimeout(call.timer);call.reject(new Error('Extension disconnected; effects may be unknown'));}this.pending.clear();
      this.cdp?.close(1011,'Extension disconnected');this.connected?.reject(new Error('Extension disconnected'));
    });
  }
  private async connection(){
    await this.start();this.admit();let timer:NodeJS.Timeout|undefined;
    try{await Promise.race([this.ready,new Promise<never>((_,reject)=>{timer=setTimeout(()=>reject(new NoDispatchError('Paired browser extension unavailable; check installation and pairing')),this.config.timeoutMs??10000);})]);}
    finally{if(timer)clearTimeout(timer);}this.admit();
  }
  private send(method:string,params:any[]=[],cleanup=false):Promise<any>{
    if(!cleanup)this.admit();
    if(this.extension?.readyState!==1)return Promise.reject(new Error('Extension transport unavailable'));
    const id=++this.serial;
    return new Promise((resolve,reject)=>{
      const timer=setTimeout(()=>{this.pending.delete(id);this.fenced=true;reject(new Error('Extension response timed out; cleanup required, no replay'));},extensionCommandTimeoutMs);
      this.pending.set(id,{resolve,reject,timer});this.extension.send(JSON.stringify({id,method,params,...(this.active||cleanup?{epoch:this.epoch}:{})}), (error:Error)=>{if(error){clearTimeout(timer);this.pending.delete(id);this.fenced=true;reject(new Error('Extension write failed; outcome unknown'));}});
    });
  }
  async inventory(context:DispatchContext):Promise<any>{
    this.admit(context);await this.connection();this.admit(context);const result=await this.send('companion.inventory');this.admit(context);
    if(result.profileId!==this.config.profileId||!uuid(result.browserEpoch)||!Array.isArray(result.tabs))throw new NoDispatchError('Browser inventory identity is unverified');
    if(this.browserEpoch&&this.browserEpoch!==result.browserEpoch){this.fenced=true;throw new NoDispatchError('Browser generation changed; fresh connection required');}
    this.browserEpoch=result.browserEpoch;return result;
  }
  async acquire(selector:{tabId:number}|{current:true},context:DispatchContext):Promise<any>{
    this.admit(context);await this.connection();this.admit(context);this.controllerContext=context;
    await this.activate(context);
    const result=await this.send('companion.acquire',[selector]);this.admit(context);
    if(!Number.isSafeInteger(result?.tab?.id)||!Number.isSafeInteger(result.tab.windowId)||typeof result?.targetInfo?.targetId!=='string'||result.targetInfo.type!=='page')throw new Error('Exact browser acquisition is unverified; cleanup required');
    const existing=this.sessions.get(result.targetInfo.targetId);
    if(existing&&existing.tabId!==result.tab.id){this.fenced=true;throw new Error('Browser target mapping changed');}
    if(!existing){const session=this.newSession(result.tab.id,result.targetInfo);this.sessions.set(result.targetInfo.targetId,session);if(this.cdp)this.emitAttached(session);}
    if(result.created===true)this.created.add(result.targetInfo.targetId);
    return result;
  }
  async relatedTabs(tabId:number,context:DispatchContext):Promise<any>{
    this.admit(context);const parent=[...this.sessions.values()].find(session=>session.tabId===tabId);
    if(!this.active||!parent)throw new NoDispatchError('Exact popup parent is not acquired');
    if(this.browserEpoch===undefined)await this.inventory(context);this.admit(context);
    let result:any;
    try{result=await this.send('companion.relatedTabs',[{tabId}]);}
    catch(error){this.admit(context);if(error instanceof Error&&['related_tabs_unavailable','related_tabs_mapping_unverified','related_tabs_limit'].includes(error.message))throw new NoDispatchError('Exact popup discovery unavailable: '+error.message);throw error;}
    this.admit(context);
    if(result?.browserEpoch!==this.browserEpoch){this.fenced=true;throw new NoDispatchError('Browser generation changed; fresh connection required');}
    if(this.sessions.get(parent.targetInfo.targetId)!==parent||result?.profileId!==this.config.profileId||result.browserEpoch!==this.browserEpoch||result.parent?.tabId!==tabId||result.parent.targetId!==parent.targetInfo.targetId||!Array.isArray(result.tabs)||result.tabs.length>256)throw new NoDispatchError('Exact popup relationship identity is unverified');
    if(result.provenance==='chrome-navigation-target'){
      const seen=new Set<number>();
      if(result.scope!=='observed-tracking-lifetime')throw new NoDispatchError('Popup observation scope is unverified');
      for(const child of result.tabs){if(!Number.isSafeInteger(child?.tabId)||child.tabId<=0||child.tabId===tabId||child.sourceTabId!==tabId||!Number.isSafeInteger(child.sourceFrameId)||child.sourceFrameId<0||seen.has(child.tabId))throw new NoDispatchError('Exact popup navigation identity is unverified');seen.add(child.tabId);}
      return result;
    }
    const token=(value:unknown):value is string=>typeof value==='string'&&value.length>0&&value.length<=256;
    const openers=new Set([parent.targetInfo.targetId,...parent.childTargets.values()]),ids=new Set<number>(),targets=new Set<string>();
    for(const tab of result.tabs){
      if(!Number.isSafeInteger(tab?.tabId)||tab.tabId<=0||tab.tabId===tabId||!token(tab.targetId)||!token(tab.openerTargetId)||!openers.has(tab.openerTargetId)||ids.has(tab.tabId)||targets.has(tab.targetId))throw new NoDispatchError('Exact popup relationship mapping is unverified');
      ids.add(tab.tabId);targets.add(tab.targetId);
    }
    return result;
  }
  private async activate(context:DispatchContext){
    this.admit(context);this.controllerContext=context;
    if(!this.active){
      this.activationAttempted=true;let receipt;
      try{receipt=await this.send('companion.activate',[this.epoch]);}
      catch(error){if(error instanceof Error&&['competing_controller','execution_retired','cleanup_unconfirmed','connection_rotation_required'].includes(error.message)){this.activationAttempted=false;throw new NoDispatchError('Browser controller unavailable: '+error.message);}throw error;}
      this.admit(context);if(receipt?.active!==true)throw new Error('Browser controller admission unconfirmed');this.active=true;
    }
  }
  async createTab(url:string,context:DispatchContext):Promise<any>{
    const parsed=new URL(url);if(!['http:','https:'].includes(parsed.protocol)&&url!=='about:blank')throw new NoDispatchError('Only http(s) and about:blank tabs are supported');
    this.admit(context);await this.connection();await this.activate(context);
    const result=await this.send('companion.create',[{url}]);this.admit(context);
    if(!Number.isSafeInteger(result?.tab?.id)||typeof result?.targetInfo?.targetId!=='string'||result.targetInfo.type!=='page')throw new Error('Created tab identity unverified; do not replay creation');
    const session=this.newSession(result.tab.id,result.targetInfo);
    this.sessions.set(result.targetInfo.targetId,session);this.created.add(result.targetInfo.targetId);if(this.cdp)this.emitAttached(session);return result;
  }
  private newSession(tabId:number,targetInfo:Value):Session{return {tabId,sessionId:'companion-tab-'+(++this.tabCounter),targetInfo,children:new Set<string>(),childTargets:new Map<string,string>(),downloadStatus:{overflow:false,invalidEvents:false,unattributedProgress:false}};}
  private downloadEvent(session:Session,event:string,data:Value){
    const status=session.downloadStatus;
    const token=(value:unknown):value is string=>typeof value==='string'&&value.length>0&&value.length<=256;
    if(!token(data.guid)){status.invalidEvents=true;return;}
    const known=this.downloadRecords.get(data.guid);
    if(known&&known.session!==session){status.invalidEvents=true;known.session.downloadStatus.invalidEvents=true;return;}
    if(event==='Page.downloadWillBegin'){
      if(!token(data.frameId)||typeof data.url!=='string'||data.url.length>16384||typeof data.suggestedFilename!=='string'||data.suggestedFilename.length>4096){status.invalidEvents=true;return;}
      if(known){if(known.frameId!==data.frameId||known.record.url!==data.url||known.record.suggestedFilename!==data.suggestedFilename)status.invalidEvents=true;return;}
      if(this.downloadRecords.size>=128){status.overflow=true;return;}
      this.downloadRecords.set(data.guid,{session,frameId:data.frameId,record:{id:randomUUID(),url:data.url,suggestedFilename:data.suggestedFilename,state:'inProgress',receivedBytes:0,totalBytes:0}});return;
    }
    if(!Number.isSafeInteger(data.receivedBytes)||data.receivedBytes<0||!Number.isSafeInteger(data.totalBytes)||data.totalBytes<0||!['inProgress','completed','canceled'].includes(data.state)){status.invalidEvents=true;return;}
    if(!known){status.unattributedProgress=true;return;}
    const record=known.record;
    if(data.receivedBytes<record.receivedBytes||(record.state!=='inProgress'&&(record.state!==data.state||record.receivedBytes!==data.receivedBytes||record.totalBytes!==data.totalBytes))){status.invalidEvents=true;return;}
    record.receivedBytes=data.receivedBytes;record.totalBytes=data.totalBytes;record.state=data.state;
  }
  private downloadsForPage(page:Page):BrowserDownloadSnapshot{
    this.admit();const session=this.pageTargets.get(page);
    if(!session||page.isClosed()||this.sessions.get(session.targetInfo.targetId)!==session)throw new NoDispatchError('Download target is unproved, detached or retired');
    const status=session.downloadStatus;
    return {records:[...this.downloadRecords.values()].filter(value=>value.session===session).map(value=>({...value.record})),completeness:{scope:'observed-events-only',complete:!status.overflow&&!status.invalidEvents&&!status.unattributedProgress,...status},attribution:'exact-acquired-tab',location:'browser-managed',pathUnavailable:true};
  }
  private emit(message:Value){if(this.cdp?.readyState===1)this.cdp.send(JSON.stringify(message));}
  private prepareInitialization(sessionId:string){
    if(this.initialization.has(sessionId))return;
    if(this.initialization.size>=1024){this.fenced=true;throw new Error('Browser frame initialization limit reached');}
    let resolve!:()=>void,reject!:(error:Error)=>void;const promise=new Promise<void>((a,b)=>{resolve=a;reject=b;});void promise.catch(()=>{});
    this.initialization.set(sessionId,{promise,resolve,reject});
  }
  private acknowledgeFrameTree(sessionId:string|undefined,error?:Error){
    if(!sessionId)return;const gate=this.initialization.get(sessionId);if(!gate)return;
    if(error)gate.reject(error);else gate.resolve();
  }
  private emitAttached(session:Session){this.prepareInitialization(session.sessionId);this.emit({method:'Target.attachedToTarget',params:{sessionId:session.sessionId,targetInfo:{...session.targetInfo,attached:true},waitingForDebugger:false}});}
  private event(method:string,params:any){
    if(!Array.isArray(params))return;
    if(method==='chrome.debugger.onEvent'){
      const [source,event,data]=params;const session=[...this.sessions.values()].find(s=>s.tabId===source?.tabId);if(!session||typeof event!=='string'||(source.sessionId!==undefined&&!session.children.has(source.sessionId)))return;
      if(event==='Page.downloadWillBegin'||event==='Page.downloadProgress'){if(!this.fenced&&!this.closed&&!this.broken)this.downloadEvent(session,event,object(data));}
      if(event==='Target.attachedToTarget'&&data?.sessionId){session.children.add(data.sessionId);if(data.targetInfo?.type==='iframe'){if(typeof data.targetInfo.targetId==='string'&&data.targetInfo.targetId.length>0&&data.targetInfo.targetId.length<=256)session.childTargets.set(data.sessionId,data.targetInfo.targetId);this.prepareInitialization(data.sessionId);}}
      if(event==='Target.detachedFromTarget'&&data?.sessionId){session.children.delete(data.sessionId);session.childTargets.delete(data.sessionId);this.initialization.get(data.sessionId)?.reject(new Error('Frame detached during initialization'));this.initialization.delete(data.sessionId);}
      this.emit({sessionId:source.sessionId??session.sessionId,method:event,params:data});
    }else if(method==='chrome.debugger.onDetach'||method==='chrome.tabs.onRemoved'){
      const id=method==='chrome.tabs.onRemoved'?params[0]:params[0]?.tabId;
      for(const [target,session] of this.sessions)if(session.tabId===id){this.sessions.delete(target);for(const [guid,download] of this.downloadRecords)if(download.session===session)this.downloadRecords.delete(guid);this.emit({method:'Target.detachedFromTarget',params:{sessionId:session.sessionId,targetId:target}});}
    }
  }
  private attachCDP(ws:any){
    if(this.cdp||!this.active||this.fenced||this.closed){ws.close(1008,'Controller unavailable');return;}
    this.cdp=ws;ws.on('error',()=>{});ws.on('message',async(data:Buffer)=>{
      let message:Value;try{message=object(JSON.parse(data.toString()));}catch{ws.close(1008,'Malformed CDP');return;}
      try{const result=await this.cdpCommand(message);if(ws.readyState===1){ws.send(JSON.stringify({id:message.id,sessionId:message.sessionId,result}));if(message.method==='Page.getFrameTree')this.acknowledgeFrameTree(message.sessionId);}}
      catch{if(message.method==='Page.getFrameTree')this.acknowledgeFrameTree(message.sessionId,new Error('Frame tree initialization failed'));if(ws.readyState===1)ws.send(JSON.stringify({id:message.id,sessionId:message.sessionId,error:{message:'Browser command refused or failed; do not replay uncertain input'}}));}
    });ws.on('close',()=>{if(this.cdp===ws)this.cdp=undefined;});
  }
  private async cdpCommand(message:Value):Promise<any>{
    this.admit();if(!this.active)throw new Error('No controller');const {method,params={},sessionId}=message;
    if(method==='Browser.setDownloadBehavior'||method==='Page.setDownloadBehavior')throw new Error('Browser-managed downloads are monitored without behavior overrides');
    if(!sessionId||this.browserSessions.has(sessionId)){
      if(method==='Target.attachToBrowserTarget'){const id='companion-browser-'+randomUUID();this.browserSessions.add(id);return {sessionId:id};}
      if(method==='Browser.getVersion')return {protocolVersion:'1.3',product:'Chrome/Companion-Extension',userAgent:'Companion Browser Bridge',jsVersion:''};
      if(method==='Target.setAutoAttach'){for(const session of this.sessions.values())this.emitAttached(session);return {};}
      if(['Target.setDiscoverTargets','Target.setRemoteLocations'].includes(method))return {};
      if(method==='Target.getTargets')return {targetInfos:[...this.sessions.values()].map(s=>s.targetInfo)};
      if(method==='Target.attachToTarget'){
        const session=this.sessions.get(params.targetId);if(!session)throw new Error('Unacquired target');const id='companion-inspect-'+randomUUID();this.inspections.set(id,session);return {sessionId:id};
      }
      if(method==='Target.detachFromTarget'){this.inspections.delete(params.sessionId);this.browserSessions.delete(params.sessionId);return {};}
      if(method==='Target.closeTarget'&&this.created.has(params.targetId)){const session=this.sessions.get(params.targetId);if(!session)throw new Error('Created target unavailable');await this.send('companion.close',[{tabId:session.tabId}]);this.created.delete(params.targetId);return {success:true};}
      // Target creation/closure are admitted through explicit high-level APIs,
      // not side effects of Playwright's browser initialization.
      if(['Target.createTarget','Target.closeTarget','Browser.close','Target.createBrowserContext','Target.disposeBrowserContext','Target.activateTarget'].includes(method))throw new Error('Explicit tab operation required');
    }
    const session=sessionId?this.inspections.get(sessionId)??[...this.sessions.values()].find(s=>s.sessionId===sessionId||s.children.has(sessionId)):[...this.sessions.values()][0];
    if(!session)throw new Error('No exact acquired tab');
    if(method==='Target.closeTarget'&&this.created.has(params.targetId)){const close=this.sessions.get(params.targetId);if(!close)throw new Error('Created target unavailable');await this.send('companion.close',[{tabId:close.tabId}]);this.created.delete(params.targetId);return {success:true};}
    if(method==='Target.getTargetInfo')return {targetInfo:session.targetInfo};
    if(method==='Page.bringToFront')throw new Error('Background operations do not activate tabs');
    const child=session.children.has(sessionId)?sessionId:undefined;
    // chrome.debugger events may overtake its command response over extension IPC.
    // Playwright installs renderer listeners only after Page.getFrameTree resolves;
    // do not enable Runtime until that response has been queued to its client.
    if(method==='Runtime.enable'){await this.initialization.get(sessionId)?.promise;this.admit();}
    return this.send('chrome.debugger.sendCommand',[{tabId:session.tabId,...(child?{sessionId:child}:{})},method,params]);
  }
  async connectPlaywright():Promise<BrowserConnection>{
    this.admit();if(!this.active||!this.sessions.size)throw new NoDispatchError('Acquire an exact tab before Playwright connection');
    this.pwStarting??=(async()=>{this.browser=await chromium.connectOverCDP(this.endpoint+this.cdpPath,{timeout:10000,noDefaults:true} as any);this.admit();if(this.browser.contexts().length!==1)throw new Error('Unexpected browser context');this.context=this.browser.contexts()[0];})();
    await this.pwStarting;this.admit();return {browser:this.browser!,context:this.context!,preparePointerInput:extensionPointerPreparation(this.browser!),downloads:page=>this.downloadsForPage(page)};
  }
  async pageForTarget(target:string):Promise<Page>{
    await this.connectPlaywright();const deadline=Date.now()+5000;
    while(Date.now()<deadline){
      for(const page of this.context!.pages()){
        this.admit();if(page.isClosed())continue;
        const session=await this.context!.newCDPSession(page);
        try{const result=await session.send('Target.getTargetInfo');this.admit();if(result.targetInfo.targetId===target){const acquired=this.sessions.get(target);if(!acquired)throw new NoDispatchError('Acquired target retired before page verification');this.pageTargets.set(page,acquired);return page;}}finally{await session.detach().catch(()=>{});}
      }
      await new Promise(resolve=>setTimeout(resolve,20));
    }
    throw new NoDispatchError('Acquired Chrome target has no proved Playwright page');
  }
  retire():Promise<void>{
    this.fenced=true;this.retiring=true;this.downloadRecords.clear();this.pageTargets=new WeakMap<Page,Session>();for(const gate of this.initialization.values())gate.reject(new Error('Browser controller retired'));if(this.retirement)return this.retirement;
    this.cdp?.close(1000,'Controller retired');
    const cleanup=(async()=>{
      const acknowledgement=this.activationAttempted?this.send('companion.retire',[this.epoch],true):Promise.resolve({cleanup:'confirmed'});
      await this.pwStarting?.catch(()=>{});
      const receipt=await acknowledgement;if(receipt?.cleanup!=='confirmed')throw new Error('Browser cleanup unconfirmed');
      await this.browser?.close();this.sessions.clear();this.inspections.clear();this.browserSessions.clear();this.initialization.clear();this.active=false;this.retiring=false;
    })();this.retirement=cleanup;
    void cleanup.catch(()=>{if(this.retirement===cleanup)this.retirement=undefined;});return cleanup;
  }
  private async disposeSockets(){
    this.extension?.close(1000,'Connection closed');this.cdp?.close(1000,'Connection closed');
    for(const call of this.pending.values()){clearTimeout(call.timer);call.reject(new Error('Browser relay closed'));}this.pending.clear();
    for(const ws of this.wss?.clients??[])ws.terminate();
    await new Promise<void>(resolve=>this.server?.listening?this.server.close(()=>resolve()):resolve());
    this.wss?.close();
    if(this.record){try{const value=JSON.parse(await readFile(this.record,'utf8'));if(value.id===this.identity&&value.pid===process.pid&&value.secret===this.secret)await unlink(this.record);}catch(error:any){if(error.code!=='ENOENT')throw error;}}
  }
  async close(){if(this.closed)return;await this.retire();this.closed=true;await this.disposeSockets();}
}

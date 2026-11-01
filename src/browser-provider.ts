import {diagnosticSpan,diagnosticStep,emitDiagnostic} from './diagnostics.js';
import {randomUUID} from 'node:crypto';
import {isAbsolute} from 'node:path';
import {chromium,type Browser,type BrowserContext,type Page,type Frame,type Locator,type Dialog} from 'playwright-core';
import {NoDispatchError,type DispatchContext} from './contract.js';
import {validateBrowser,type BrowserProvider,type BrowserRequest,type LocatorStep} from './browser-contract.js';

export const isolatedBrowserId='chromium-isolated';
type DialogRecord={id:string;dialog:Dialog;document:string;navigation:string;state:'open'|'resolving'|'uncertain'};
type InputResult={ok:true;value:unknown}|{ok:false;error:unknown};
type InputDeadline={signal:AbortSignal;absoluteTimeoutMs:number;pause:()=>void;resume:()=>void;stop:()=>void;snapshot:()=>{activeTimeoutMs:number;activeRemainingMs:number;absoluteTimeoutMs:number;absoluteRemainingMs:number}};
type SuspendedInput={settlement:Promise<InputResult>;outcome?:InputResult;deadline?:InputDeadline};
type DialogWaiter={promise:Promise<void>;dispose:()=>void};
type FrameRecord={id:string;frame:Frame;document:string};
type TabRecord={id:string;page:Page;document:string;navigation:string;needsObservation:boolean;closed:boolean;owned:boolean;claimed:boolean;frames:Map<string,FrameRecord>;dialog?:DialogRecord;suspendedInput?:SuspendedInput;dialogWaiters:Set<()=>void>};
type Generation={retired:boolean;browser?:Browser;context?:BrowserContext;preparePointerInput?:BrowserConnection['preparePointerInput'];downloads?:BrowserConnection['downloads'];starting?:Promise<void>;pending:Set<Promise<unknown>>;tabs:Map<string,TabRecord>};
type Launch=()=>Promise<Browser>;
export interface BrowserDownloadRecord {id:string;url:string;suggestedFilename:string;state:'inProgress'|'completed'|'canceled';receivedBytes:number;totalBytes:number}
export interface BrowserDownloadSnapshot {
  records:BrowserDownloadRecord[];
  completeness:{scope:'observed-events-only';complete:boolean;overflow:boolean;invalidEvents:boolean;unattributedProgress:boolean};
  attribution:'exact-acquired-tab';location:'browser-managed';pathUnavailable:true;
}
export interface BrowserConnection {
  browser:Browser;context?:BrowserContext;
  /** Exact-page event monitoring only. No saved-file access or download control. */
  downloads?:(page:Page)=>BrowserDownloadSnapshot|Promise<BrowserDownloadSnapshot>;
  /** Optional exact-tab preparation. Caller owns the returned cleanup through input completion. */
  preparePointerInput?:(page:Page,validate:()=>void)=>Promise<()=>Promise<void>>;
}
export interface BrowserBackend {id:string;mode:'isolated'|'extension';connect:()=>Promise<BrowserConnection>}
/** One state owner for exact tabs and documents; connection ownership selects cleanup. */
export class PlaywrightBrowserProvider implements BrowserProvider {
  private current?:Generation;
  private retirement?:Promise<void>;
  private retirementPending=false;
  private retirementFailed=false;
  private closed=false;
  constructor(private readonly backend:BrowserBackend) {}
  private generation():Generation {
    if(this.closed||this.retirementPending||this.retirementFailed||this.current?.retired)throw new NoDispatchError('Browser generation fenced; owned process retirement pending or unconfirmed');
    return this.current??=( {retired:false,pending:new Set(),tabs:new Map()} );
  }
  private admit(g:Generation,context:DispatchContext):void {
    context.authorize?.();
    if(this.closed||g.retired||context.signal.aborted||this.current!==g)throw new NoDispatchError('Browser session revoked; no further browser step sent');
  }
  private async start(g:Generation,context:DispatchContext):Promise<void> {
    this.admit(g,context);
    await diagnosticSpan(context.recordDiagnostic,'browser_readiness',async()=>{
    if(!g.starting)g.starting=(async()=>{
      // Retain ownership even when revocation occurs while launch is pending.
      const connection=await this.backend.connect();g.browser=connection.browser;g.preparePointerInput=connection.preparePointerInput;g.downloads=connection.downloads;this.admit(g,context);
      g.context=connection.context??await g.browser.newContext({acceptDownloads:false,serviceWorkers:'block',viewport:{width:1000,height:720}});
      this.admit(g,context);if(this.backend.mode==='isolated'){g.context.setDefaultTimeout(2000);g.context.setDefaultNavigationTimeout(5000);}
      g.context.on('page',page=>this.register(g,page));
      for(const page of g.context.pages())this.register(g,page);
    })();
    await g.starting;this.admit(g,context);
    if(!g.browser?.isConnected())throw new NoDispatchError('Owned browser disconnected; reset before recovery');
    },{connectionState:g.browser?.isConnected()?'warm':'cold'});
  }
  /** Bind a page whose exact Chrome target was proved by the paired relay. */
  async bindPage(page:Page,context:DispatchContext,owned=false):Promise<unknown>{
    const g=this.generation();this.admit(g,context);await this.start(g,context);this.admit(g,context);
    if(!g.context?.pages().includes(page))throw new NoDispatchError('Acquired page is outside the owned browser connection');
    const tab=this.register(g,page);tab.claimed=true;if(owned)tab.owned=true;return this.observe(g,tab,context);
  }
  private register(g:Generation,page:Page):TabRecord {
    const existing=[...g.tabs.values()].find(tab=>tab.page===page);if(existing)return existing;
    const document=randomUUID();const record:TabRecord={id:randomUUID(),page,document,navigation:document,needsObservation:false,closed:page.isClosed(),owned:false,claimed:false,frames:new Map<string,FrameRecord>(),dialogWaiters:new Set()};g.tabs.set(record.id,record);
    // Retain the exact public Dialog object. Normal execution never auto-handles it.
    page.on('dialog',dialog=>{
      record.dialog={id:randomUUID(),dialog,document:record.document,navigation:record.navigation,state:'open'};
      record.suspendedInput?.deadline?.pause();
      for(const notify of record.dialogWaiters)notify();record.dialogWaiters.clear();
    });
    page.on('dialogclosed',dialog=>{if(record.dialog?.dialog===dialog){record.dialog=undefined;record.suspendedInput?.deadline?.resume();}});
    page.on('close',()=>{record.closed=true;record.dialog=undefined;});
    page.on('framenavigated',frame=>{
      if(frame===page.mainFrame()){record.document=randomUUID();record.navigation=randomUUID();record.frames.clear();}
      else this.invalidateFrame(record,frame,false);
    });
    page.on('framedetached',frame=>this.invalidateFrame(record,frame,true));
    return record;
  }
  private tab(g:Generation,id:string,document?:string,c?:DispatchContext):TabRecord {
    const tab=diagnosticStep(c?.recordDiagnostic,'target_resolution',()=>{
      const target=g.tabs.get(id);
      if(!target||target.closed||target.page.isClosed()||!this.allowedPage(target.page))throw new NoDispatchError('Exact tab is closed or foreign; no replacement target selected');
      return target;
    });
    if(document!==undefined)diagnosticStep(c?.recordDiagnostic,'document_validation',()=>{
      if(document!==tab.document)throw new NoDispatchError('Stale document; observe this exact tab and create fresh locators; no input sent');
    },{targetAlias:tab.id,documentAlias:tab.document});
    return tab;
  }
  private async info(tab:TabRecord){return {id:tab.id,browserId:this.backend.id,title:await tab.page.title(),url:tab.page.url(),owned:tab.owned,claimed:tab.claimed,document:tab.document};}
  private allowedPage(page:Page):boolean {
    try{const url=new URL(page.url());return url.href==='about:blank'||url.protocol==='http:'||url.protocol==='https:';}catch{return false;}
  }
  private description(){return {id:this.backend.id,name:this.backend.mode==='isolated'?'Isolated Chromium':'Connected Chrome',type:this.backend.mode,headless:this.backend.mode==='isolated',capabilities:{snapshot:'main-document-aria',locators:true,screenshot:true,navigation:true,existingProfiles:this.backend.mode==='extension',extension:this.backend.mode==='extension',borrowedTabs:this.backend.mode==='extension',inventoryScope:this.backend.mode==='extension'?'extension-granted-tabs':'owned-context',frames:true,dialogs:true,uploads:true,downloads:false,preview:false}};}
  call(input:BrowserRequest,context:DispatchContext):Promise<unknown> {
    let request:BrowserRequest,g:Generation;
    try{request=validateBrowser(input);g=this.generation();this.admit(g,context);}catch(error){return Promise.reject(error instanceof NoDispatchError?error:new NoDispatchError(error instanceof Error?error.message:String(error)));}
    const delivery={sent:false};
    const pending=this.perform(g,request,context,delivery).catch(error=>{
      if(delivery.sent&&error instanceof NoDispatchError)throw new Error('Browser step interrupted after dispatch; effects may be unknown');
      throw error;
    });g.pending.add(pending);
    return pending.finally(()=>g.pending.delete(pending));
  }
  /** Dispatch marker proves a browser API was invoked, not independent target-side delivery/effect. */
  private dispatched(delivery:{sent:boolean},c:DispatchContext,tab?:TabRecord):void {
    delivery.sent=true;
    emitDiagnostic(c.recordDiagnostic,{event:'browser_dispatch',method:'browser',route:'dom',effect:'unverifiable',...(tab?{targetAlias:tab.id,documentAlias:tab.document}:{})});
  }
  private async perform(g:Generation,r:BrowserRequest,c:DispatchContext,delivery:{sent:boolean}):Promise<unknown> {
    if(r.operation==='popups')throw new NoDispatchError('Exact Chrome opener discovery requires the paired extension provider');
    if(r.operation==='acquire')throw new NoDispatchError('Current/exact-profile acquisition requires the paired extension provider');
    if(r.operation==='openclaw')throw new NoDispatchError('OpenClaw API requires its explicit provider');
    if(r.operation==='upstream')throw new NoDispatchError('Driver browser API requires the upstream browser provider');
    this.admit(g,c);
    if(r.operation==='list')return [this.description()];
    if(r.operation==='select') {this.requireBrowser(r.id);return this.description();}
    if(r.operation==='tabs') {
      this.requireBrowser(r.browser);
      if(!g.starting&&this.backend.mode==='isolated')return [];
      await this.start(g,c);const result=[];
      for(const tab of g.tabs.values())if(!tab.closed&&!tab.page.isClosed()&&this.allowedPage(tab.page)){this.admit(g,c);result.push(await this.info(tab));}
      return result;
    }
    if(r.operation==='new') {
      this.requireNoSuspendedInput(g);this.requireBrowser(r.browser);const url=browserURL(r.url??'about:blank');
      await this.start(g,c);this.dispatched(delivery,c);const page=await g.context!.newPage();this.admit(g,c);
      const tab=this.register(g,page);tab.owned=true;tab.claimed=true;
      if(this.backend.mode==='extension'){
        // Scope the existing setup's Local System compatibility marker to pages
        // we created. Borrowed pages and the shared context receive no init script.
        await page.addInitScript(()=>{
          const mark=()=>{if(!document.documentElement)return false;document.documentElement.setAttribute('data-pw-browser-automation','1');return true;};
          if(!mark()){const observer=new MutationObserver(()=>{if(mark())observer.disconnect();});observer.observe(document,{childList:true});}
        });this.admit(g,c);
      }
      // Exact owned page is retained if navigation fails. Never create a replacement/replay.
      if(url!=='about:blank'){this.admit(g,c);await diagnosticSpan(c.recordDiagnostic,'navigation',()=>page.goto(url,{waitUntil:'domcontentloaded'}));}
      this.admit(g,c);return this.observe(g,tab,c);
    }
    const tab=this.tab(g,r.tab,'document' in r?r.document:undefined,c),page=tab.page;
    this.admit(g,c);
    if(r.operation==='claim'){tab.claimed=true;return this.observe(g,tab,c);}
    const mutation=['goto','back','forward','reload','close','dialog_handle'].includes(r.operation)||(r.operation==='locator'&&['click','fill','press','check','uncheck','setInputFiles'].includes(r.action));
    diagnosticStep(c.recordDiagnostic,'browser_permission',()=>{
      if(mutation&&r.operation!=='dialog_handle')this.requireNoSuspendedInput(g);
      if(mutation&&!tab.owned&&!tab.claimed)throw new NoDispatchError('Borrowed tab requires browser.user.claimTab(id) before input; no input sent');
      if(r.operation==='close'&&!tab.owned)throw new NoDispatchError('Borrowed tabs cannot be closed by this provider');
    },{targetAlias:tab.id,documentAlias:tab.document});
    switch(r.operation){
      case 'bind':case 'snapshot':return this.observe(g,tab,c);
      case 'frames':return this.frameInventory(g,tab,c);
      case 'frame_snapshot':return this.observeFrame(g,tab,r.frame,c);
      case 'downloads':{
        if(!g.downloads)throw new NoDispatchError('Exact-tab download monitoring is unavailable for this browser provider');
        const result=await g.downloads(page);this.admit(g,c);this.tab(g,tab.id,undefined,c);return result;
      }
      case 'dialog':return tab.dialog?this.dialogInfo(tab,tab.dialog):null;
      case 'dialog_handle':return this.handleDialog(g,tab,r,c,delivery);
      case 'url':return page.url();
      case 'title':return page.title();
      case 'close':this.dispatched(delivery,c,tab);await page.close({runBeforeUnload:false});return;
      case 'screenshot':{
        const document=tab.document;const bytes=await diagnosticSpan(c.recordDiagnostic,'snapshot',()=>page.screenshot({type:'png',fullPage:r.fullPage??false,timeout:5000}),{targetAlias:tab.id,documentAlias:tab.document});
        this.admit(g,c);this.tab(g,tab.id,document,c);return {bytes:Array.from(bytes)};
      }
      case 'goto':case 'back':case 'forward':case 'reload':{
        const url=r.operation==='goto'?browserURL(r.url!):undefined;
        return this.inputWithDialogs(g,tab,c,async deadline=>{
          this.admit(g,c);this.dispatched(delivery,c,tab);
          await diagnosticSpan(c.recordDiagnostic,'navigation',()=>r.operation==='goto'?page.goto(url!,{waitUntil:'domcontentloaded',timeout:deadline!.absoluteTimeoutMs,signal:deadline!.signal}):r.operation==='back'?page.goBack({waitUntil:'domcontentloaded',timeout:deadline!.absoluteTimeoutMs,signal:deadline!.signal}):r.operation==='forward'?page.goForward({waitUntil:'domcontentloaded',timeout:deadline!.absoluteTimeoutMs,signal:deadline!.signal}):page.reload({waitUntil:'domcontentloaded',timeout:deadline!.absoluteTimeoutMs,signal:deadline!.signal}));
          this.admit(g,c);return {document:tab.document};
        },{delivery,activeTimeoutMs:this.backend.mode==='isolated'?5000:30000});
      }
      case 'locator':{
        const frame=r.frame===undefined?undefined:this.frame(tab,r.frame,r.frameDocument);
        const validate=()=>{this.admit(g,c);this.tab(g,tab.id,r.document,c);if(frame)this.frame(tab,frame.id,r.frameDocument);};
        validate();const locator=this.locator(frame?.frame??page,r.steps);
        validate();
        const timeout=r.options?.timeoutMs??2000;
        if(['click','fill','press','check','uncheck','setInputFiles'].includes(r.action)){
          // Pin the resolved node before input. Locator auto-wait must not cross
          // a navigation and re-resolve the same query in a different document.
          const element=await diagnosticSpan(c.recordDiagnostic,'locator_resolution',()=>locator.elementHandle({timeout}),{targetAlias:tab.id,documentAlias:tab.document});
          if(!element)throw new NoDispatchError('No exact element resolved; no input sent');
          return this.inputWithDialogs(g,tab,c,async deadline=>{
          let release:(()=>Promise<void>)|undefined;
          const validateDeadline=()=>{if(deadline?.signal.aborted)throw deadline.signal.reason;};
          try{
            validate();validateDeadline();
            if(g.preparePointerInput&&['click','check','uncheck'].includes(r.action)){
              this.dispatched(delivery,c,tab);
              try{release=await diagnosticSpan(c.recordDiagnostic,'pointer_preparation',()=>g.preparePointerInput!(page,validate),{targetAlias:tab.id,documentAlias:tab.document});}
              catch(error){g.retired=true;throw error;}
              validate();validateDeadline();
            }
            this.dispatched(delivery,c,tab);
            const actionOptions={timeout:deadline!.absoluteTimeoutMs,signal:deadline!.signal};
            await diagnosticSpan(c.recordDiagnostic,'locator_action',async()=>{
            switch(r.action){
              case 'click':await element.click({...actionOptions,button:r.options?.button});break;
              case 'fill':await element.fill(r.value!,actionOptions);break;
              case 'press':await element.press(r.value!,actionOptions);break;
              case 'check':await element.check(actionOptions);break;
              case 'uncheck':await element.uncheck(actionOptions);break;
              case 'setInputFiles':await element.setInputFiles(r.files!.map(file=>({name:file.name,mimeType:file.mimeType,buffer:Buffer.from(file.bytes)})),actionOptions);break;
            }
            },{targetAlias:tab.id,documentAlias:tab.document});
            validate();return;
          }finally{
            try{await release?.();}catch(error){g.retired=true;throw error;}
            finally{await element.dispose().catch(()=>{});}
          }
          },{delivery,activeTimeoutMs:timeout,refusedCleanup:()=>element.dispose().catch(()=>{})});
        }
        let result:unknown;
        await diagnosticSpan(c.recordDiagnostic,'locator_action',async()=>{
        switch(r.action){
          case 'count':result=await locator.count();break;
          case 'innerText':result=await locator.innerText({timeout});break;
          case 'textContent':result=await locator.textContent({timeout});break;
          case 'allTextContents':result=await locator.allTextContents();break;
          case 'getAttribute':result=await locator.getAttribute(r.value!,{timeout});break;
          case 'isVisible':result=await locator.isVisible();break;
          case 'isEnabled':result=await locator.isEnabled({timeout});break;
        }
        },{targetAlias:tab.id,documentAlias:tab.document});
        validate();return result;
      }
    }
    this.admit(g,c);return {document:tab.document};
  }
  /** Shared admission for paired tab creation, before any external mutation. */
  assertCanMutate(context:DispatchContext):void {const g=this.generation();this.admit(g,context);this.requireNoSuspendedInput(g);}
  private requireNoSuspendedInput(g:Generation):void {
    const live=[...g.tabs.values()].filter(tab=>!tab.closed&&!tab.page.isClosed());
    if(live.some(tab=>tab.needsObservation))throw new NoDispatchError('Fresh exact-tab observation required after an uncertain browser input; no new input sent');
    for(const tab of live)if(tab.suspendedInput?.outcome&&!tab.dialog)tab.suspendedInput=undefined;
    if(live.some(tab=>tab.dialog||tab.suspendedInput))throw new NoDispatchError('Browser input is suspended by an exact pending dialog; inspect and handle it or reset before further input');
  }
  private invalidateInputObservation(tab:TabRecord):void {
    if(tab.closed||tab.page.isClosed())return;
    if(!tab.needsObservation){tab.document=randomUUID();tab.frames.clear();}
    tab.needsObservation=true;
  }
  private dialogInfo(tab:TabRecord,record:DialogRecord){
    return {id:record.id,tab:tab.id,document:record.document,type:record.dialog.type(),message:record.dialog.message(),defaultValue:record.dialog.defaultValue(),state:record.state};
  }
  private dialogReceipt(tab:TabRecord){const owner=tab.suspendedInput;return {status:'dialog_pending',dialog:this.dialogInfo(tab,tab.dialog!),...(owner?{action:{state:owner.outcome?'settled':'running',...(owner.outcome?{outcome:owner.outcome.ok?'completed':'unknown'}:owner.deadline?{deadline:owner.deadline.snapshot()}:{})}}:{})};}
  private dialogWait(tab:TabRecord):DialogWaiter {
    let notify!:()=>void;const promise=new Promise<void>(resolve=>notify=resolve);tab.dialogWaiters.add(notify);
    return {promise,dispose:()=>tab.dialogWaiters.delete(notify)};
  }
  private inputDeadline(activeTimeoutMs:number,parent:AbortSignal):InputDeadline {
    // Playwright keeps a finite hard ceiling; the independent active-time budget
    // pauses only for this exact tab's dialog. Abort cannot retract admitted CDP input.
    const controller=new AbortController(),absoluteTimeoutMs=30000,absoluteAt=performance.now()+absoluteTimeoutMs;
    let remaining=activeTimeoutMs,activeSince:number|undefined,activeTimer:NodeJS.Timeout|undefined,stopped=false;
    const expire=(message:string)=>{if(!controller.signal.aborted)controller.abort(new Error(message));};
    const pause=()=>{if(activeSince!==undefined){remaining=Math.max(0,remaining-(performance.now()-activeSince));activeSince=undefined;}if(activeTimer)clearTimeout(activeTimer);activeTimer=undefined;};
    const resume=()=>{if(stopped||controller.signal.aborted||activeSince!==undefined)return;activeSince=performance.now();activeTimer=setTimeout(()=>{remaining=0;expire('Browser input active-time budget expired; admitted effects may be unknown');},remaining);};
    const absoluteTimer=setTimeout(()=>expire('Browser input absolute 30000 ms ceiling expired; admitted effects may be unknown'),absoluteTimeoutMs);
    const abort=()=>expire('Browser input cancelled; admitted effects may be unknown');parent.addEventListener('abort',abort,{once:true});if(parent.aborted)abort();resume();
    return {signal:controller.signal,absoluteTimeoutMs,pause,resume,stop:()=>{if(stopped)return;stopped=true;pause();clearTimeout(absoluteTimer);parent.removeEventListener('abort',abort);},snapshot:()=>({activeTimeoutMs,activeRemainingMs:Math.max(0,Math.ceil(remaining-(activeSince===undefined?0:performance.now()-activeSince))),absoluteTimeoutMs,absoluteRemainingMs:Math.max(0,Math.ceil(absoluteAt-performance.now()))})};
  }
  /** The input task retains its element and focus lease until it truly settles. */
  private async inputWithDialogs(g:Generation,tab:TabRecord,c:DispatchContext,run:(deadline?:InputDeadline)=>Promise<unknown>,options:{refusedCleanup?:()=>Promise<void>;activeTimeoutMs?:number;delivery?:{sent:boolean}}={}):Promise<unknown> {
    try{this.admit(g,c);this.requireNoSuspendedInput(g);}catch(error){await options.refusedCleanup?.();throw error;}
    const waiter=this.dialogWait(tab);
    const owner:SuspendedInput={settlement:undefined!,...(options.activeTimeoutMs===undefined?{}:{deadline:this.inputDeadline(options.activeTimeoutMs,c.signal)})};tab.suspendedInput=owner;
    owner.settlement=(async()=>run(owner.deadline))().then(value=>({ok:true as const,value}),error=>({ok:false as const,error})).then(outcome=>{
      owner.deadline?.stop();owner.outcome=outcome;
      if(!outcome.ok&&options.delivery?.sent)this.invalidateInputObservation(tab);
      return outcome;
    });
    g.pending.add(owner.settlement);void owner.settlement.then(()=>g.pending.delete(owner.settlement));
    return this.awaitInput(g,tab,owner,c,waiter);
  }
  private async awaitInput(g:Generation,tab:TabRecord,owner:SuspendedInput,c:DispatchContext,waiter:DialogWaiter):Promise<unknown> {
    try{
      if(!tab.dialog)await Promise.race([owner.settlement,waiter.promise]);
      if(owner.outcome&&!owner.outcome.ok&&(g.retired||!tab.dialog))throw owner.outcome.error;
      this.admit(g,c);
      if(tab.dialog)return this.dialogReceipt(tab);
      const outcome=await owner.settlement;
      if(!outcome.ok)throw outcome.error;this.admit(g,c);
      if(tab.suspendedInput===owner)tab.suspendedInput=undefined;
      return outcome.value;
    }finally{waiter.dispose();}
  }
  private async handleDialog(g:Generation,tab:TabRecord,r:Extract<BrowserRequest,{operation:'dialog_handle'}>,c:DispatchContext,delivery:{sent:boolean}):Promise<unknown> {
    const record=tab.dialog;
    if(!record||record.id!==r.dialog)throw new NoDispatchError('Exact dialog is missing or stale; inspect this tab, no replacement handled');
    if(record.navigation!==tab.navigation||record.state!=='open')throw new NoDispatchError('Dialog document is stale or its previous handling is uncertain; reset before recovery');
    if(r.promptText!==undefined&&(!r.accept||record.dialog.type()!=='prompt'))throw new NoDispatchError('promptText requires accepting an exact prompt dialog');
    const waiter=this.dialogWait(tab);record.state='resolving';this.dispatched(delivery,c,tab);
    try{
      try{if(r.accept)await record.dialog.accept(r.promptText);else await record.dialog.dismiss();}
      catch(error){record.state='uncertain';this.invalidateInputObservation(tab);throw error;}
      this.admit(g,c);if(tab.dialog===record){tab.dialog=undefined;tab.suspendedInput?.deadline?.resume();}
      const owner=tab.suspendedInput;
      if(owner){const result=await this.awaitInput(g,tab,owner,c,waiter);return result??{status:'completed'};}
      if(tab.dialog)return this.dialogReceipt(tab);
      return {status:'completed'};
    }finally{waiter.dispose();}
  }
  private requireBrowser(id:string):void {if(id!==this.backend.id)throw new NoDispatchError('Browser provider unavailable: '+id+'; select an advertised provider');}
  private async observe(g:Generation,tab:TabRecord,c:DispatchContext){
    if(tab.needsObservation&&tab.suspendedInput&&!tab.suspendedInput.outcome)throw new NoDispatchError('Prior uncertain input is still settling; wait or reset before observing recovery');
    const document=tab.document,recovering=tab.needsObservation;
    const state=(recovering?'[Fresh observation after prior uncertain input; effects were not replayed]\n':'')+'[Main-document ARIA snapshot; use tab.frames() and tab.frame(id) for iframe content]\n'+await diagnosticSpan(c.recordDiagnostic,'snapshot',()=>tab.page.locator('body').ariaSnapshot({timeout:2000}),{targetAlias:tab.id,documentAlias:tab.document});
    this.admit(g,c);this.tab(g,tab.id,document,c);
    const info=await this.info(tab);this.admit(g,c);this.tab(g,tab.id,document,c);
    if(recovering){tab.needsObservation=false;if(tab.suspendedInput?.outcome)tab.suspendedInput=undefined;}
    return {...info,document,state};
  }
  /** Frame objects, not URLs/names/positions, are the registry authority. */
  private frameRecord(tab:TabRecord,frame:Frame):FrameRecord {
    const existing=[...tab.frames.values()].find(record=>record.frame===frame);if(existing)return existing;
    const record={id:randomUUID(),frame,document:randomUUID()};tab.frames.set(record.id,record);return record;
  }
  private descendant(frame:Frame,ancestor:Frame):boolean {
    for(let current=frame.parentFrame();current;current=current.parentFrame())if(current===ancestor)return true;
    return false;
  }
  private invalidateFrame(tab:TabRecord,frame:Frame,detached:boolean):void {
    for(const [id,record] of tab.frames){
      if(record.frame===frame){if(detached)tab.frames.delete(id);else record.document=randomUUID();}
      else if(this.descendant(record.frame,frame))tab.frames.delete(id);
    }
  }
  private frame(tab:TabRecord,id:string,document?:string):FrameRecord {
    const record=tab.frames.get(id);
    if(!record||record.frame.isDetached()||!tab.page.frames().includes(record.frame))throw new NoDispatchError('Exact frame is detached or foreign; observe this tab frame inventory; no replacement selected');
    if(document!==undefined&&record.document!==document)throw new NoDispatchError('Stale frame document; observe this exact frame and create fresh locators; no input sent');
    return record;
  }
  private frameInventory(g:Generation,tab:TabRecord,c:DispatchContext){
    this.admit(g,c);const document=tab.document,frames=tab.page.frames();
    // Register every live frame before parent lookup; frame enumeration order is not identity.
    for(const frame of frames)if(!frame.isDetached())this.frameRecord(tab,frame);
    const result=frames.filter(frame=>!frame.isDetached()).map(frame=>{
      const record=this.frameRecord(tab,frame),parent=frame.parentFrame();
      return {id:record.id,frameDocument:record.document,main:frame===tab.page.mainFrame(),...(parent?{parent:this.frameRecord(tab,parent).id}:{}),url:frame.url(),name:frame.name()};
    });
    this.admit(g,c);this.tab(g,tab.id,document,c);return {tab:tab.id,mainDocument:document,frames:result};
  }
  private async observeFrame(g:Generation,tab:TabRecord,id:string,c:DispatchContext){
    const document=tab.document,record=this.frame(tab,id),frameDocument=record.document;
    const state='[Exact-frame ARIA snapshot]\n'+await diagnosticSpan(c.recordDiagnostic,'snapshot',()=>record.frame.locator('body').ariaSnapshot({timeout:2000}),{targetAlias:tab.id,documentAlias:tab.document});
    this.admit(g,c);this.tab(g,tab.id,document,c);this.frame(tab,id,frameDocument);
    return {tab:tab.id,document,frame:id,frameDocument,state};
  }
  private locator(page:Page|Frame,steps:LocatorStep[]):Locator {
    let scope:Page|Frame|Locator=page;
    for(const step of steps){
      if(step.kind==='first'||step.kind==='last'||step.kind==='nth'){
        if(!('nth' in scope))throw new NoDispatchError('Locator refinement requires a locator');
        const previous=scope as Locator;
        scope=step.kind==='first'?previous.first():step.kind==='last'?previous.last():previous.nth((step as Extract<LocatorStep,{kind:'nth'}>).index);
      } else switch(step.kind){
        case 'locator':scope=scope.locator('css='+step.value);break;
        case 'getByTestId':scope=scope.getByTestId(step.value);break;
        case 'getByRole':scope=scope.getByRole(step.value as Parameters<Page['getByRole']>[0],step.options);break;
        case 'getByText':scope=scope.getByText(step.value,step.options);break;
        case 'getByLabel':scope=scope.getByLabel(step.value,step.options);break;
        case 'getByPlaceholder':scope=scope.getByPlaceholder(step.value,step.options);break;
      }
    }
    if(!('nth' in scope))throw new NoDispatchError('Expected a locator');return scope;
  }
  revoke():Promise<void> {
    if(this.retirementPending)return this.retirement!;
    const g=this.current;if(!g)return Promise.resolve();
    g.retired=true;this.retirementPending=true;
    this.retirement=(async()=>{
      // Launch completion assigns the exact owned browser before observing retirement.
      await g.starting?.catch(()=>undefined);
      // For an extension CDP connection close() closes the transport, not Chrome
      // or its context. Borrowed and created physical tabs survive retirement.
      if(g.browser)await g.browser.close();
      await Promise.allSettled([...g.pending]);
      g.tabs.clear();if(this.current===g)this.current=undefined;
    })().then(()=>{this.retirementFailed=false;},error=>{this.retirementFailed=true;throw error;}).finally(()=>{this.retirementPending=false;});
    void this.retirement.catch(()=>{});return this.retirement;
  }
  async close():Promise<void>{this.closed=true;await this.revoke();}
}
function browserURL(value:string):string {
  try{const url=new URL(value);if(url.href==='about:blank'||url.protocol==='http:'||url.protocol==='https:')return url.href;}catch{}
  throw new NoDispatchError('Only http(s) and about:blank browser URLs are supported');
}

/** Owns a fresh browser process; preserved public constructor for fixture clients. */
export class IsolatedBrowserProvider extends PlaywrightBrowserProvider {
  constructor(config:{executablePath:string},launch?:Launch){
    if(!isAbsolute(config.executablePath))throw new Error('Browser executablePath must be absolute');
    super({id:isolatedBrowserId,mode:'isolated',connect:async()=>({browser:await (launch??(()=>chromium.launch({executablePath:config.executablePath,headless:true,chromiumSandbox:true,timeout:10000,handleSIGINT:false,handleSIGTERM:false,handleSIGHUP:false})))()})});
  }
}

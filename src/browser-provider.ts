import {randomUUID} from 'node:crypto';
import {isAbsolute} from 'node:path';
import {chromium,type Browser,type BrowserContext,type Page,type Locator} from 'playwright-core';
import {NoDispatchError,type DispatchContext} from './contract.js';
import {validateBrowser,type BrowserProvider,type BrowserRequest,type LocatorStep} from './browser-contract.js';

export const isolatedBrowserId='chromium-isolated';
type TabRecord={id:string;page:Page;document:string;closed:boolean;owned:boolean;claimed:boolean};
type Generation={retired:boolean;browser?:Browser;context?:BrowserContext;preparePointerInput?:BrowserConnection['preparePointerInput'];starting?:Promise<void>;pending:Set<Promise<unknown>>;tabs:Map<string,TabRecord>};
type Launch=()=>Promise<Browser>;
export interface BrowserConnection {
  browser:Browser;context?:BrowserContext;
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
    if(!g.starting)g.starting=(async()=>{
      // Retain ownership even when revocation occurs while launch is pending.
      const connection=await this.backend.connect();g.browser=connection.browser;g.preparePointerInput=connection.preparePointerInput;this.admit(g,context);
      g.context=connection.context??await g.browser.newContext({acceptDownloads:false,serviceWorkers:'block',viewport:{width:1000,height:720}});
      this.admit(g,context);if(this.backend.mode==='isolated'){g.context.setDefaultTimeout(2000);g.context.setDefaultNavigationTimeout(5000);}
      g.context.on('page',page=>this.register(g,page));
      for(const page of g.context.pages())this.register(g,page);
    })();
    await g.starting;this.admit(g,context);
    if(!g.browser?.isConnected())throw new NoDispatchError('Owned browser disconnected; reset before recovery');
  }
  private register(g:Generation,page:Page):TabRecord {
    const existing=[...g.tabs.values()].find(tab=>tab.page===page);if(existing)return existing;
    const record={id:randomUUID(),page,document:randomUUID(),closed:page.isClosed(),owned:false,claimed:false};g.tabs.set(record.id,record);
    // Keep dialogs pending: this adapter has no dialog API and must not silently dismiss them.
    page.on('dialog',()=>{});
    page.on('close',()=>{record.closed=true;});
    page.on('framenavigated',frame=>{if(frame===page.mainFrame())record.document=randomUUID();});
    return record;
  }
  private tab(g:Generation,id:string,document?:string):TabRecord {
    const tab=g.tabs.get(id);
    if(!tab||tab.closed||tab.page.isClosed()||!this.allowedPage(tab.page))throw new NoDispatchError('Exact tab is closed or foreign; no replacement target selected');
    if(document!==undefined&&document!==tab.document)throw new NoDispatchError('Stale document; observe this exact tab and create fresh locators; no input sent');
    return tab;
  }
  private async info(tab:TabRecord){return {id:tab.id,browserId:this.backend.id,title:await tab.page.title(),url:tab.page.url(),owned:tab.owned,claimed:tab.claimed,document:tab.document};}
  private allowedPage(page:Page):boolean {
    try{const url=new URL(page.url());return url.href==='about:blank'||url.protocol==='http:'||url.protocol==='https:';}catch{return false;}
  }
  private description(){return {id:this.backend.id,name:this.backend.mode==='isolated'?'Isolated Chromium':'Connected Chrome',type:this.backend.mode,headless:this.backend.mode==='isolated',capabilities:{snapshot:'main-document-aria',locators:true,screenshot:true,navigation:true,existingProfiles:this.backend.mode==='extension',extension:this.backend.mode==='extension',borrowedTabs:this.backend.mode==='extension',inventoryScope:this.backend.mode==='extension'?'extension-granted-tabs':'owned-context',frames:false,preview:false}};}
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
  private async perform(g:Generation,r:BrowserRequest,c:DispatchContext,delivery:{sent:boolean}):Promise<unknown> {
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
      this.requireBrowser(r.browser);const url=browserURL(r.url??'about:blank');
      await this.start(g,c);delivery.sent=true;const page=await g.context!.newPage();this.admit(g,c);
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
      if(url!=='about:blank'){this.admit(g,c);await page.goto(url,{waitUntil:'domcontentloaded'});}
      this.admit(g,c);return this.observe(g,tab,c);
    }
    const tab=this.tab(g,r.tab,'document' in r?r.document:undefined),page=tab.page;
    this.admit(g,c);
    if(r.operation==='claim'){tab.claimed=true;return this.observe(g,tab,c);}
    const mutation=['goto','back','forward','reload','close'].includes(r.operation)||(r.operation==='locator'&&['click','fill','press','check','uncheck'].includes(r.action));
    if(mutation&&!tab.owned&&!tab.claimed)throw new NoDispatchError('Borrowed tab requires browser.user.claimTab(id) before input; no input sent');
    if(r.operation==='close'&&!tab.owned)throw new NoDispatchError('Borrowed tabs cannot be closed by this provider');
    switch(r.operation){
      case 'bind':case 'snapshot':return this.observe(g,tab,c);
      case 'url':return page.url();
      case 'title':return page.title();
      case 'close':delivery.sent=true;await page.close({runBeforeUnload:false});return;
      case 'screenshot':{
        const document=tab.document;const bytes=await page.screenshot({type:'png',fullPage:r.fullPage??false,timeout:5000});
        this.admit(g,c);this.tab(g,tab.id,document);return {bytes:Array.from(bytes)};
      }
      case 'goto':{const url=browserURL(r.url!);delivery.sent=true;await page.goto(url,{waitUntil:'domcontentloaded'});break;}
      case 'back':delivery.sent=true;await page.goBack({waitUntil:'domcontentloaded'});break;
      case 'forward':delivery.sent=true;await page.goForward({waitUntil:'domcontentloaded'});break;
      case 'reload':delivery.sent=true;await page.reload({waitUntil:'domcontentloaded'});break;
      case 'locator':{
        const locator=this.locator(page,r.steps);
        this.admit(g,c);this.tab(g,tab.id,r.document);
        const timeout=r.options?.timeoutMs??2000;
        if(['click','fill','press','check','uncheck'].includes(r.action)){
          // Pin the resolved node before input. Locator auto-wait must not cross
          // a navigation and re-resolve the same query in a different document.
          const element=await locator.elementHandle({timeout});
          if(!element)throw new NoDispatchError('No exact element resolved; no input sent');
          let release:(()=>Promise<void>)|undefined;
          try{
            this.admit(g,c);this.tab(g,tab.id,r.document);
            if(g.preparePointerInput&&['click','check','uncheck'].includes(r.action)){
              delivery.sent=true;
              try{release=await g.preparePointerInput(page,()=>{this.admit(g,c);this.tab(g,tab.id,r.document);});}
              catch(error){g.retired=true;throw error;}
              this.admit(g,c);this.tab(g,tab.id,r.document);
            }
            delivery.sent=true;
            switch(r.action){
              case 'click':await element.click({timeout,button:r.options?.button});break;
              case 'fill':await element.fill(r.value!,{timeout});break;
              case 'press':await element.press(r.value!,{timeout});break;
              case 'check':await element.check({timeout});break;
              case 'uncheck':await element.uncheck({timeout});break;
            }
            this.admit(g,c);return;
          }finally{
            try{await release?.();}catch(error){g.retired=true;throw error;}
            finally{await element.dispose().catch(()=>{});}
          }
        }
        let result:unknown;
        switch(r.action){
          case 'count':result=await locator.count();break;
          case 'innerText':result=await locator.innerText({timeout});break;
          case 'textContent':result=await locator.textContent({timeout});break;
          case 'allTextContents':result=await locator.allTextContents();break;
          case 'getAttribute':result=await locator.getAttribute(r.value!,{timeout});break;
          case 'isVisible':result=await locator.isVisible();break;
          case 'isEnabled':result=await locator.isEnabled({timeout});break;
        }
        this.admit(g,c);this.tab(g,tab.id,r.document);return result;
      }
    }
    this.admit(g,c);return {document:tab.document};
  }
  private requireBrowser(id:string):void {if(id!==this.backend.id)throw new NoDispatchError('Browser provider unavailable: '+id+'; select an advertised provider');}
  private async observe(g:Generation,tab:TabRecord,c:DispatchContext){
    const document=tab.document;
    const state='[Main-document ARIA snapshot; expanded iframe content unavailable]\n'+await tab.page.locator('body').ariaSnapshot({timeout:2000});
    this.admit(g,c);this.tab(g,tab.id,document);
    const info=await this.info(tab);this.admit(g,c);this.tab(g,tab.id,document);
    return {...info,document,state};
  }
  private locator(page:Page,steps:LocatorStep[]):Locator {
    let scope:Page|Locator=page;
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

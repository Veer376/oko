import {randomUUID} from 'node:crypto';
import {constants} from 'node:fs';
import {open,mkdir,unlink,mkdtemp,rmdir,lstat} from 'node:fs/promises';
import {join} from 'node:path';
import {z} from 'zod';
import {NoDispatchError,type DispatchContext} from './contract.js';
import {emitDiagnostic,diagnosticSpan} from './diagnostics.js';
import {OpenClawServiceError,type OpenClawServiceClient} from './openclaw-service.js';
import {validateBrowser,type BrowserProvider,type BrowserRequest} from './browser-contract.js';

export interface OpenClawBrowserConfig {baseURL?:string;tokenFile?:string;profile?:string;version?:string;service?:Pick<OpenClawServiceClient,'acquire'|'request'|'retire'|'close'|'diagnosticIdentity'>;allowBorrowedClose?:boolean;selectedApps?:string[];retirementMode?:'client-only'|'exclusive-profile'}
type ObjectValue=Record<string,any>;
type Tab={id:string;target:string;owned:boolean;document?:string;refs:Set<string>};
type Request={abort:AbortController;mutation:boolean;finished:Promise<void>};
type Generation={retired:boolean;uncertain:boolean;tabs:Map<string,Tab>;pending:Set<Request>;calls:Set<Promise<unknown>>;uploads:Map<string,string>;ready?:Promise<void>};
const object=(v:unknown):ObjectValue=>v!==null&&typeof v==='object'&&!Array.isArray(v)?v as ObjectValue:{};
const upstreamTab=z.object({targetId:z.string().min(1).max(256),title:z.string().max(16384).optional(),url:z.string().max(16384).optional(),active:z.boolean().optional()}).passthrough();
const allowedRefusal=new Set(['ACT_KIND_REQUIRED','ACT_INVALID_REQUEST','ACT_SELECTOR_UNSUPPORTED','ACT_EVALUATE_DISABLED','ACT_TARGET_ID_MISMATCH','ACT_EXISTING_SESSION_UNSUPPORTED','BROWSER_DOWNLOAD_ARTIFACT_UNAVAILABLE']);
const filename=(v:string)=>{if(!v||v==='.'||v==='..'||/[\\/\u0000-\u001f\u007f]/.test(v))throw new NoDispatchError('A plain download filename is required');return v;};

/** Opt-in prototype over documented HTTP routes; no OpenClaw private imports. */
export class OpenClawBrowserProvider implements BrowserProvider {
  private current?:Generation;
  private closed=false;
  private retirement?:Promise<void>;
  private readonly base?:URL;
  constructor(private readonly config:OpenClawBrowserConfig,private readonly requestFetch:typeof fetch=fetch){
    if(config.service)return;
    const url=new URL(config.baseURL??'');
    if(url.protocol!=='http:'||!['127.0.0.1','[::1]'].includes(url.hostname)||!url.port||url.pathname!=='/'||url.username||url.password||url.search||url.hash)throw new Error('Explicit numeric-loopback OpenClaw API URL required');
    if(!config.tokenFile?.startsWith('/')||!/^[-\w]{1,80}$/.test(config.profile??'')||!/^\d{4}\.\d{1,2}\.\d{1,2}$/.test(config.version??''))throw new Error('Explicit private token file, profile and pinned OpenClaw version required');
    this.base=url;
  }
  private descriptor(){return {id:'chrome',name:'OpenClaw Chrome',family:'chrome',type:'service',version:this.config.version,capabilities:{api:'openclaw',inventoryScope:'upstream-profile',currentTab:!!this.config.service,playwright:false,refs:true,drag:false,history:true,popupTracking:'optional-permission; since-tracking-start',frames:'embedded-refs; frame-selector',dialogs:true,uploads:true,downloads:'saved-artifacts-unavailable',stopAcknowledgement:this.config.service?'exact-controller-session':this.config.retirementMode==='exclusive-profile'?'owned-service-profile':false}};}
  private generation(c:DispatchContext){
    c.authorize?.();if(this.closed||c.signal.aborted||this.current?.retired)throw new NoDispatchError('OpenClaw generation fenced; uncertain cleanup requires operator recovery');
    return this.current??={retired:false,uncertain:false,tabs:new Map(),pending:new Set(),calls:new Set(),uploads:new Map()};
  }
  private admit(g:Generation,c:DispatchContext){c.authorize?.();if(this.closed||this.current!==g||g.retired||g.uncertain||c.signal.aborted)throw new NoDispatchError('OpenClaw execution retired; no later dispatch');}
  private async token(){
    try{
      const fd=await open(this.config.tokenFile!,constants.O_RDONLY|constants.O_NOFOLLOW);
      try{const s=await fd.stat();if(!s.isFile()||s.uid!==process.getuid?.()||s.mode&0o077||s.size>4096)throw new NoDispatchError('Private owned OpenClaw token file required');const token=(await fd.readFile('utf8')).trim();if(!/^[A-Za-z0-9_-]{24,256}$/.test(token))throw new NoDispatchError('Invalid OpenClaw token file');return token;}finally{await fd.close();}
    }catch(error){throw error instanceof NoDispatchError?error:new NoDispatchError('OpenClaw credential unavailable; request not dispatched');}
  }

  private async waitForManagedReadiness(g:Generation,c:DispatchContext,parentSignal:AbortSignal):Promise<void>{
    // The extension retries a disconnected relay at intervals up to30s. This cold
    // readiness budget begins after the owned Gateway is ready, not before its startup.
    const deadline=new AbortController(),timer=setTimeout(()=>deadline.abort(),35000);
    const signal=AbortSignal.any([parentSignal,deadline.signal]);
    const interrupted=()=>new NoDispatchError(deadline.signal.aborted?'Paired extension is not connected; browser input was not dispatched':'Browser readiness cancelled before input');
    const pause=()=>new Promise<void>((resolve,reject)=>{
      if(signal.aborted){reject(interrupted());return;}
      const timer=setTimeout(done,100);
      function done(){signal.removeEventListener('abort',cancelled);resolve();}
      function cancelled(){clearTimeout(timer);reject(interrupted());}
      signal.addEventListener('abort',cancelled,{once:true});
    });
    try{
      for(;;){
        this.admit(g,c);if(signal.aborted)throw interrupted();
        let status:Awaited<ReturnType<OpenClawServiceClient['request']>>;
        try{status=await this.config.service!.request('GET','/',undefined,undefined,signal);}
        catch(error){if(signal.aborted)throw interrupted();throw error;}
        this.admit(g,c);if(signal.aborted)throw interrupted();
        const ready=object(status.body);
        if(status.status===200&&ready.running===true&&ready.cdpReady===true)return;
        await pause();
      }
    }finally{clearTimeout(timer);}
  }

  private async http(g:Generation,c:DispatchContext,method:string,path:string,body?:ObjectValue,query:ObjectValue={},cleanup=false){
    if(!cleanup)this.admit(g,c);
    const abort=new AbortController(),mutation=method!=='GET';let finish!:()=>void,dispatched=false;
    const request:Request={abort,mutation,finished:new Promise(resolve=>finish=resolve)};g.pending.add(request);
    const cancel=()=>{if(mutation&&dispatched)g.uncertain=true;abort.abort();};c.signal.addEventListener('abort',cancel,{once:true});
    let timer:ReturnType<typeof setTimeout>|undefined;
    if(!this.config.service)timer=setTimeout(cancel,30000);
    try{
      let status:number,result:ObjectValue;
      if(this.config.service){
        if(cleanup)throw new Error('Managed retirement belongs to the service owner');
        const started=performance.now();const spanId=randomUUID();emitDiagnostic(c.recordDiagnostic,{event:'span_start',phase:'browser_factory',spanId,browserBackend:'openclaw-api'});
        try{await this.config.service.acquire({...c,signal:abort.signal});emitDiagnostic(c.recordDiagnostic,{event:'span_end',phase:'browser_factory',spanId,browserBackend:'openclaw-api',...this.config.service.diagnosticIdentity,outcome:'completed',elapsedMs:performance.now()-started});}catch(error){emitDiagnostic(c.recordDiagnostic,{event:'span_end',phase:'browser_factory',spanId,browserBackend:'openclaw-api',...this.config.service.diagnosticIdentity,outcome:'failed',elapsedMs:performance.now()-started});throw error;}this.admit(g,c);
        const readinessState=g.ready?'warm':'cold';
        await diagnosticSpan(c.recordDiagnostic,'browser_readiness',async()=>{
        if(!g.ready){
          const readiness=this.waitForManagedReadiness(g,c,abort.signal);
          g.ready=readiness;void readiness.catch(()=>{if(g.ready===readiness)g.ready=undefined;});
        }
        await g.ready;this.admit(g,c);
        },{browserBackend:'openclaw-api',...this.config.service.diagnosticIdentity,connectionState:readinessState});
        // Startup/readiness has a separate bounded budget; only dispatched API work
        // consumes this operation deadline. Caller cancellation remains authoritative.
        timer=setTimeout(cancel,30000);
        dispatched=true;const response=await diagnosticSpan(c.recordDiagnostic,'browser_operation',async()=>await this.config.service!.request(method,path,body,query,abort.signal),{browserBackend:'openclaw-api',...this.config.service.diagnosticIdentity});
        status=response.status;result=object(response.body);
      }else{
        const token=await this.token();if(!cleanup)this.admit(g,c);
        const url=new URL(path,this.base);url.searchParams.set('profile',this.config.profile!);for(const [k,v] of Object.entries(query))if(v!==undefined)url.searchParams.set(k,String(v));
        dispatched=true;const response=await this.requestFetch(url,{method,headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},body:body===undefined?undefined:JSON.stringify(body),redirect:'error',signal:abort.signal});
        const reader=response.body?.getReader();if(!reader)throw new Error('Missing OpenClaw response');const chunks:Uint8Array[]=[];let size=0;
        try{while(true){const value=await reader.read();if(value.done)break;size+=value.value.length;if(size>8*1024*1024){await reader.cancel();throw new Error('OpenClaw response limit exceeded');}chunks.push(value.value);}}finally{reader.releaseLock();}
        status=response.status;result=object(JSON.parse(Buffer.concat(chunks).toString('utf8')));
      }
      if(status<200||status>=300){if([401,403,404,501].includes(status)||allowedRefusal.has(result.code))throw new NoDispatchError('OpenClaw request refused: '+(allowedRefusal.has(result.code)?result.code:status));throw new Error('OpenClaw operation failed: HTTP '+status);}
      if(!cleanup)this.admit(g,c);return result;
    }catch(error){
      if(error instanceof OpenClawServiceError&&!error.uncertain)throw new NoDispatchError('OpenClaw service unavailable before dispatch: '+error.code);
      if(mutation&&dispatched&&!(error instanceof NoDispatchError))g.uncertain=true;
      if(error instanceof NoDispatchError)throw error;
      if(!dispatched&&!(error instanceof OpenClawServiceError&&error.uncertain))throw new NoDispatchError('OpenClaw browser unavailable; request not dispatched');
      throw error instanceof NoDispatchError?error:new Error(error instanceof Error&&/^OpenClaw operation failed: HTTP [0-9]{3}$/.test(error.message)?error.message+'; effects may be unknown':'OpenClaw response unavailable; dispatched effects may be unknown');
    }finally{if(timer!==undefined)clearTimeout(timer);c.signal.removeEventListener('abort',cancel);g.pending.delete(request);finish();}
  }
  private async tabs(g:Generation,c:DispatchContext){
    const result=await this.http(g,c,'GET','/tabs');const rows=z.array(upstreamTab).max(256).parse(result.tabs);const targets=new Set<string>();
    const inventory=[];for(const row of rows){if(targets.has(row.targetId))throw new NoDispatchError('Ambiguous OpenClaw target inventory');targets.add(row.targetId);let t=[...g.tabs.values()].find(t=>t.target===row.targetId);if(!t){t={id:randomUUID(),target:row.targetId,owned:false,refs:new Set()};g.tabs.set(t.id,t);}inventory.push({id:t.id,browserId:'chrome',title:row.title??'',url:row.url??'',...(row.active===undefined?{}:{active:row.active}),owned:t.owned});}
    for(const [id,t] of g.tabs)if(!targets.has(t.target))g.tabs.delete(id);
    this.admit(g,c);return inventory;
  }
  private tab(g:Generation,id:string,document?:string){const tab=g.tabs.get(id);if(!tab)throw new NoDispatchError('Unknown exact OpenClaw tab; no replacement selected');if(document!==undefined&&document!==tab.document)throw new NoDispatchError('Old OpenClaw observation; take a fresh snapshot');return tab;}
  private async observe(g:Generation,c:DispatchContext,tab:Tab,frame?:string){
    const result=await this.http(g,c,'GET','/snapshot',undefined,{targetId:tab.target,format:'ai',frame,...(frame?{refs:'role'}:{})});
    if(result.targetId!==undefined&&result.targetId!==tab.target)throw new Error('OpenClaw returned a different raw target; no replacement accepted');
    tab.document=randomUUID();tab.refs=new Set(Object.keys(object(result.refs)));
    if(typeof result.snapshot==='string')for(const match of result.snapshot.matchAll(/\bref=([a-zA-Z0-9_-]+)/g))tab.refs.add(match[1]);
    return {api:'openclaw',id:tab.id,browserId:'chrome',document:tab.document,state:result};
  }
  async call(input:BrowserRequest,c:DispatchContext):Promise<unknown>{
    const r=validateBrowser(input);const g=this.generation(c);this.admit(g,c);
    const call=this.perform(r,g,c);g.calls.add(call);try{return await call;}finally{g.calls.delete(call);}
  }
  private async perform(r:BrowserRequest,g:Generation,c:DispatchContext):Promise<unknown>{
    const allowed=!this.config.selectedApps?.length||this.config.selectedApps.includes('com.google.Chrome');
    if(r.operation==='list')return allowed?[this.descriptor()]:[];
    if(!allowed)throw new NoDispatchError('Chrome is outside the configured application scope');
    if(r.operation==='select'){if(r.id!=='chrome')throw new NoDispatchError('Requested browser unavailable');return this.descriptor();}
    if('browser' in r&&r.browser!=='chrome')throw new NoDispatchError('Requested browser unavailable');
    if(r.operation==='tabs')return this.tabs(g,c);
    if(r.operation==='acquire'){
      if(!this.config.service||r.selection!=='current')throw new NoDispatchError('OpenClaw does not prove the focused Chrome window; list and select an exact tab');
      const result=await this.http(g,c,'GET','/tabs/current');const parsed=upstreamTab.safeParse(result.tab),selection=object(result.selection);
      if(!parsed.success||selection.source!=='extension-last-focused-window'||!Number.isSafeInteger(selection.windowId)||!Number.isSafeInteger(selection.webExtensionTabId)||parsed.data.webExtensionTabId!==selection.webExtensionTabId)throw new NoDispatchError('Current tab identity unavailable; no alternate tab selected');
      const raw=parsed.data.targetId;let tab=[...g.tabs.values()].find(t=>t.target===raw);if(!tab){tab={id:randomUUID(),target:raw,owned:false,refs:new Set()};g.tabs.set(tab.id,tab);}
      return {...await this.observe(g,c,tab),selection};
    }
    if(r.operation==='new'){
      if(!r.url||!/^https?:/.test(r.url))throw new NoDispatchError('Explicit HTTP(S) URL required');
      const result=await this.http(g,c,'POST','/tabs/open',{url:r.url});const parsed=upstreamTab.safeParse(result);if(!parsed.success){g.uncertain=true;throw new Error('Created target identity unavailable; creation must not be replayed');}const row=parsed.data;
      const tab:Tab={id:randomUUID(),target:row.targetId,owned:true,refs:new Set()};g.tabs.set(tab.id,tab);return this.observe(g,c,tab);
    }
    if(r.operation==='bind'||r.operation==='claim'){
      const before=this.tab(g,r.tab);await this.tabs(g,c);const current=this.tab(g,r.tab);if(current!==before)throw new NoDispatchError('Exact tab changed');return this.observe(g,c,current);
    }
    if(r.operation==='close'){
      const tab=this.tab(g,r.tab);if(!tab.owned&&!this.config.allowBorrowedClose)throw new NoDispatchError('Borrowed tabs need trusted explicit close authorization');await this.http(g,c,'DELETE','/tabs/'+encodeURIComponent(tab.target));g.tabs.delete(tab.id);return;
    }
    if(r.operation==='popups'){
      const source=this.tab(g,r.tab);await this.tabs(g,c);this.tab(g,r.tab);
      const result=await this.http(g,c,'GET','/tabs/popups',undefined,{targetId:source.target});
      const parsed=z.object({targetId:z.literal(source.target),tracking:z.object({available:z.boolean(),complete:z.boolean(),epoch:z.string().min(1).max(256),startedAt:z.string().min(1).max(128),source:z.literal('webNavigation.onCreatedNavigationTarget'),scope:z.literal('since-tracking-start'),reason:z.string().max(128).optional()}).strict(),popups:z.array(z.object({targetId:z.string().min(1).max(256),webExtensionTabId:z.number().int().nonnegative().safe(),sourceFrameId:z.number().int().nonnegative().safe()}).strict()).max(4096)}).passthrough().safeParse(result);
      if(!parsed.success||(!parsed.data.tracking.available&&(parsed.data.tracking.complete||parsed.data.popups.length)))throw new NoDispatchError('Exact popup relationship evidence is unavailable');
      const inventory=await this.tabs(g,c);this.tab(g,r.tab);const seen=new Set<string>();
      const popups=parsed.data.popups.map(row=>{if(row.targetId===source.target||seen.has(row.targetId))throw new NoDispatchError('Ambiguous popup target');seen.add(row.targetId);const tab=[...g.tabs.values()].find(t=>t.target===row.targetId);const description=tab&&inventory.find(r=>r.id===tab.id);if(!description)throw new NoDispatchError('Observed popup target is no longer present');return {...description,sourceFrameId:row.sourceFrameId};});
      return {tracking:parsed.data.tracking,popups};
    }
    if(r.operation==='goto'){
      if(!r.url||!/^https?:/.test(r.url))throw new NoDispatchError('Explicit HTTP(S) navigation required');
      const tab=this.tab(g,r.tab,r.document);try{return await this.http(g,c,'POST','/navigate',{targetId:tab.target,url:r.url});}finally{tab.document=undefined;tab.refs.clear();}
    }
    if(r.operation==='back'||r.operation==='forward'||r.operation==='reload'){
      const tab=this.tab(g,r.tab,r.document);
      try{const result=await this.http(g,c,'POST','/navigation',{targetId:tab.target,action:r.operation,timeoutMs:20000});if(result.targetId!==tab.target||result.action!==r.operation||typeof result.navigated!=='boolean'){g.uncertain=true;throw new Error('History navigation target or acknowledgement unavailable; do not replay');}return result;}
      finally{tab.document=undefined;tab.refs.clear();}
    }
    if(r.operation!=='openclaw')throw new NoDispatchError('Use the explicit OpenClaw reference API; Playwright locators are unavailable');
    const action=r.request,tab=this.tab(g,action.tab,'document' in action?action.document:undefined);
    if(action.action==='snapshot')return this.observe(g,c,tab,action.frame);
    if('ref' in action&&action.ref!==undefined&&!tab.refs.has(action.ref))throw new NoDispatchError('Reference does not belong to this exact snapshot');
    if(action.action==='drag')throw new NoDispatchError('OpenClaw drag is temporarily unavailable: interrupted pointer release is unconfirmed; no input was dispatched');
    if(action.action==='download')throw new NoDispatchError('Saved download artifacts are unavailable through this extension transport; no click was dispatched');
    try{
      if(action.action==='scroll'){const x=action.direction==='right'?action.pixels:action.direction==='left'?-action.pixels:0;const y=action.direction==='down'?action.pixels:action.direction==='up'?-action.pixels:0;return await this.http(g,c,'POST','/act',{kind:'evaluate',targetId:tab.target,...(action.ref?{ref:action.ref}:{}),fn:'(element) => { const target = element || window; target.scrollBy({left:'+x+',top:'+y+',behavior:"instant"}); }',timeoutMs:20000});}
      if(action.action==='screenshot'){if(!this.config.service)throw new NoDispatchError('Screenshot bytes require the managed browser service');const result=await this.http(g,c,'POST','/screenshot',{targetId:tab.target,fullPage:action.fullPage??false,type:'png',timeoutMs:20000});if(result.targetId!==tab.target||typeof result.dataURL!=='string'||!/^data:image\/(png|jpeg);base64,/.test(result.dataURL))throw new Error('Screenshot identity or bytes unavailable');return {dataURL:result.dataURL};}
      if(action.action==='dialogs')return this.http(g,c,'GET','/dialogs',undefined,{targetId:tab.target});
      if(action.action==='dialog')return await this.http(g,c,'POST','/hooks/dialog',{targetId:tab.target,dialogId:action.dialogId,accept:action.accept,...(action.promptText===undefined?{}:{promptText:action.promptText})});
      if(action.action==='upload'){
        filename(action.file.name);const root='/private/tmp/openclaw/uploads';await mkdir(root,{recursive:true,mode:0o700});this.admit(g,c);
        const info=await lstat(root);if(!info.isDirectory()||info.isSymbolicLink()||info.uid!==process.getuid?.()||info.mode&0o022)throw new NoDispatchError('Owned upload directory required');
        const directory=await mkdtemp(join(root,'companion-')),path=join(directory,action.file.name);g.uploads.set(path,directory);this.admit(g,c);
        const fd=await open(path,'wx',0o600);try{await fd.writeFile(Uint8Array.from(action.file.bytes));}finally{await fd.close();}
        return await this.http(g,c,'POST','/hooks/file-chooser',{targetId:tab.target,inputRef:action.ref,paths:[path],timeoutMs:20000});
      }
      const {action:kind,tab:_,document:__,...args}=action;
      return await this.http(g,c,'POST','/act',{kind,...args,targetId:tab.target,timeoutMs:20000});
    }catch(error){tab.document=undefined;tab.refs.clear();throw error;}
  }
  revoke():Promise<void>{
    const g=this.current;if(!g)return Promise.resolve();if(this.retirement)return this.retirement;g.retired=true;
    const retirement=(async()=>{
      for(const pending of g.pending){if(pending.mutation)g.uncertain=true;pending.abort.abort();}
      if(this.config.service){await this.config.service.retire();}
      else if(this.config.retirementMode==='exclusive-profile'){
        // Trusted host option only: this service/profile must have one owner.
        // Never send profile Stop to a general/shared user Gateway.
        const cleanup={operationId:'openclaw-owned-profile-retirement',generation:0,signal:new AbortController().signal};
        const status=await this.http(g,cleanup,'GET','/',undefined,{},true);
        if(status.driver!=='extension'||status.attachOnly!==true)throw new Error('Owned-service retirement requires an attach-only extension profile');
        const receipt=await this.http(g,cleanup,'POST','/stop',undefined,{},true);
        if(receipt.ok!==true||receipt.stopped!==true||receipt.profile!==this.config.profile)throw new Error('OpenClaw owned-service cleanup receipt unverified');
      }
      await Promise.allSettled([...g.calls]);
      if(this.config.service||this.config.retirementMode==='exclusive-profile')g.uncertain=false;
      if(g.uncertain)throw new Error('OpenClaw cleanup unconfirmed: client abort alone supplies no per-controller retirement acknowledgement; no takeover or replay');
      for(const [path,directory] of g.uploads){try{await unlink(path);}catch(error:any){if(error.code!=='ENOENT')throw error;}await rmdir(directory);}
      g.uploads.clear();g.tabs.clear();if(this.current===g)this.current=undefined;
    })();
    this.retirement=retirement;void retirement.then(()=>{if(this.retirement===retirement)this.retirement=undefined;},()=>{if(this.retirement===retirement)this.retirement=undefined;});return retirement;
  }

  async close(){this.closed=true;await this.revoke();await this.config.service?.close();}
}

import {randomUUID} from 'node:crypto';
import {NoDispatchError,type DispatchContext} from './contract.js';
import type {UpstreamClient} from './upstream-client.js';

type Connection=Pick<UpstreamClient,'call'|'revoke'|'close'>;
type Value=Record<string,any>;
type BoundTab={id:string;window:string;pid:number;windowId:number;target:string;upstreamTab:string;generation:number;title:string;url:string;active:boolean|null;document?:string;refs:Map<string,string>;busy:boolean};
type DocumentTarget={tab:string;document:string};
type RefTarget=DocumentTarget & {ref:string};
export type UpstreamBrowserRequest=
  | {action:'windows'}
  | {action:'bind';pid:number;windowId:number}
  | {action:'observe';tab:string;includeScreenshot?:boolean}
  | ({action:'click'} & RefTarget)
  | ({action:'type';text:string;replace?:boolean} & RefTarget)
  | ({action:'select';label?:string;value?:string} & RefTarget)
  | ({action:'navigate';url:string} & DocumentTarget);

const object=(value:unknown):Value=>value&&typeof value==='object'&&!Array.isArray(value)?value as Value:{};
const text=(value:unknown,limit=4096):string=>typeof value==='string'?value.slice(0,limit):'';
const identity=(value:unknown):value is string=>typeof value==='string'&&value.length>0&&value.length<=256;
const positive=(value:unknown):value is number=>Number.isSafeInteger(value)&&Number(value)>0;
const imageTypes=new Set(['image/png','image/jpeg','image/webp']);
const chromeBundle='com.google.Chrome';
const staleCodes=new Set(['browser_binding_stale','browser_wrong_target_refused','browser_tab_not_found','browser_ref_stale','browser_endpoint_owner_mismatch','browser_consent_revoked','browser_reconnect_exhausted']);
const noInputCodes=new Set([
  ...staleCodes,'browser_route_unavailable','browser_requires_setup','browser_binding_ambiguous','browser_tab_required',
  'browser_input_trust_unavailable','browser_consent_required','browser_action_unavailable','browser_origin_outside_scope','background_unavailable',
]);
const knownCodes=new Set([...noInputCodes,'browser_input_incomplete']);
const refusalReasons:Record<string,string>={
  browser_route_unavailable:'Authorized browser DOM connection unavailable',
  browser_requires_setup:'Browser connection requires explicit setup',
  browser_binding_ambiguous:'Exact browser window cannot be proved',
  browser_binding_stale:'Browser connection or target changed',
  browser_wrong_target_refused:'Exact browser target cannot be proved',
  browser_tab_required:'An exact bound tab is required',
  browser_tab_not_found:'Bound tab is closed or unavailable',
  browser_ref_stale:'Observe the exact tab and use a fresh reference',
  browser_input_trust_unavailable:'Trusted browser input is unavailable',
  browser_endpoint_owner_mismatch:'Browser endpoint ownership cannot be proved',
  browser_consent_required:'Existing-profile authorization is required',
  browser_consent_revoked:'Browser connection authorization was revoked',
  browser_reconnect_exhausted:'Browser reconnection requires explicit recovery',
  browser_action_unavailable:'The observed reference does not support this action',
  browser_origin_outside_scope:'Page origin is outside the authorized scope',
  background_unavailable:'Browser operation cannot run in the background',
};

/** Readable closed-vocabulary errors; vendor diagnostics/profile paths stay private. */
export class UpstreamBrowserRefusal extends NoDispatchError {
  constructor(readonly code:string,readonly reason:string){super(code+': '+reason);}
}
export class UpstreamBrowserUncertainError extends Error {
  constructor(readonly code:string,readonly reason:string){super(code+': '+reason);}
}

/** Explicit, exact-window Driver browser calls sharing the native session owner.
 * No preparation, launch, foreground retry, current-tab inference or input replay. */
export class UpstreamBrowserProvider {
  private readonly tabs=new Map<string,BoundTab>();
  private readonly windows=new Map<string,{id:string;tabs:Set<string>}>();
  private readonly binding=new Set<string>();
  private revision=0;
  private closed=false;
  constructor(private readonly client:Connection){}

  attachedTabs(context:DispatchContext):Value[]{
    this.admit(context,this.revision);
    return [...this.tabs.values()].filter(tab=>tab.generation===context.generation)
      .map(tab=>({id:tab.id,title:tab.title,url:tab.url,active:tab.active,browserId:'chrome',owned:false}));
  }

  private admit(context:DispatchContext,revision:number):void{
    context.authorize?.();
    if(this.closed||context.signal.aborted||revision!==this.revision)throw new NoDispatchError('Browser execution retired; bind and observe a fresh target');
  }
  private clearDocument(tab:BoundTab):void{tab.document=undefined;tab.refs.clear();}
  private forget(tab:BoundTab):void{
    this.clearDocument(tab);this.tabs.delete(tab.id);
    const key=tab.pid+':'+tab.windowId,window=this.windows.get(key);
    window?.tabs.delete(tab.id);if(window&&!window.tabs.size)this.windows.delete(key);
  }
  private async invoke(tool:string,args:Value,context:DispatchContext,revision:number,readOnly:boolean,tab?:BoundTab):Promise<{value:Value;images:Value[]}>{
    this.admit(context,revision);
    let result;
    try{result=await this.client.call(tool,args,context.signal);}
    catch(error){if(tab)this.clearDocument(tab);throw error;}
    if(this.closed||context.signal.aborted||revision!==this.revision||tab&&this.tabs.get(tab.id)!==tab)throw new Error('Browser response belongs to a retired execution or target; dispatched effects may be unknown');
    context.authorize?.();
    const value=object(result.structuredContent);
    const refusal=object(value.refusal);
    if(result.isError||value.status==='refused'||Object.keys(refusal).length||value.error){
      if(tab)this.clearDocument(tab);
      const rawCode=refusal.code??value.code;
      const code=typeof rawCode==='string'&&knownCodes.has(rawCode)?rawCode:'upstream_browser_failure';
      if(tab&&staleCodes.has(code)&&code!=='browser_ref_stale')this.forget(tab);
      const markerDenied=code==='browser_route_unavailable'&&typeof refusal.message==='string'&&refusal.message.includes('DevToolsActivePort')&&/Operation not permitted|Permission denied/.test(refusal.message);
      const reason=markerDenied?'Browser profile endpoint discovery is blocked by macOS privacy':refusalReasons[code]??'Browser request failed; observe before retrying';
      if(readOnly||noInputCodes.has(code))throw new UpstreamBrowserRefusal(code,reason);
      throw new UpstreamBrowserUncertainError(code,'Browser input result is unknown; observe before retrying');
    }
    if(!Object.keys(value).length){
      if(tab)this.clearDocument(tab);
      if(readOnly)throw new NoDispatchError('Browser observation is missing structured evidence');
      throw new Error('Browser input response is missing structured evidence; effects may be unknown');
    }
    return {value,images:(result.content??[]).filter(part=>part.type==='image') as Value[]};
  }
  private async chromeWindows(context:DispatchContext,revision:number):Promise<Value[]>{
    const {value:apps}=await this.invoke('list_apps',{},context,revision,true);
    if(!Array.isArray(apps.apps))throw new NoDispatchError('Browser process inventory is malformed');
    const pids=new Set(apps.apps.map(object).filter(app=>app.running===true&&app.bundle_id===chromeBundle&&positive(app.pid)).map(app=>app.pid));
    const {value}=await this.invoke('list_windows',{},context,revision,true);
    if(!Array.isArray(value.windows))throw new NoDispatchError('Browser window inventory is malformed');
    return value.windows.map(object).filter(window=>pids.has(window.pid)&&positive(window.window_id)&&(window.layer===undefined||window.layer===0))
      .map(window=>({pid:window.pid,windowId:window.window_id,title:text(window.title)}));
  }
  private tab(id:unknown,context:DispatchContext,revision:number,document?:unknown):BoundTab{
    this.admit(context,revision);
    const tab=typeof id==='string'?this.tabs.get(id):undefined;
    if(!tab||tab.generation!==context.generation)throw new NoDispatchError('Stale or foreign browser tab; bind the exact window again');
    if(document!==undefined&&(!identity(document)||document!==tab.document))throw new NoDispatchError('Stale browser document; observe the exact tab again');
    return tab;
  }
  private async validateWindow(tab:BoundTab,context:DispatchContext,revision:number):Promise<void>{
    const available=await this.chromeWindows(context,revision);
    if(!available.some(window=>window.pid===tab.pid&&window.windowId===tab.windowId)){
      this.forget(tab);throw new NoDispatchError('Bound Chrome window closed or process changed; no input sent');
    }
  }
  private state(tab:BoundTab,value:Value,images:Value[]):Value{
    if(value.status!=='ok'||value.mode!=='snapshot'||value.target_id!==tab.target||value.tab_id!==tab.upstreamTab||value.snapshot?.format!=='semantic_v2'||!identity(value.snapshot?.id)||!Array.isArray(value.refs)||!Array.isArray(value.content_refs))throw new NoDispatchError('Browser snapshot identity or semantic format is unverified');
    const page=object(value.page),snapshot=object(value.snapshot);
    const refs=new Map<string,string>(),aliases=new Map<string,string>();
    let localTruncated=value.refs.length>1000||value.content_refs.length>1000||typeof value.outline!=='string'||value.outline.length>128*1024;
    const mapped=(source:Value[],actionable:boolean)=>source.slice(0,1000).map(object).map(item=>{
      if(!identity(item.ref))throw new NoDispatchError('Browser snapshot contains an invalid reference');
      const alias=aliases.get(item.ref)??'ubr:'+randomUUID();aliases.set(item.ref,alias);if(actionable)refs.set(alias,item.ref);
      for(const key of ['role','name','value','frame','visibility'])if(typeof item[key]==='string'&&item[key].length>4096)localTruncated=true;
      return {ref:alias,role:text(item.role),name:text(item.name),value:typeof item.value==='string'?text(item.value):null,
        actions:Array.isArray(item.actions)?item.actions.filter((action:unknown)=>typeof action==='string'&&['click','type','upload','pointer','scroll'].includes(action)).slice(0,8):[],
        states:Object.fromEntries(Object.entries(object(item.states)).slice(0,20).filter(([key,state])=>/^[a-z][a-z_]{0,79}$/.test(key)&&(typeof state==='boolean'||typeof state==='number'&&Number.isFinite(state)||typeof state==='string')).map(([key,state])=>[key,typeof state==='string'?text(state,4096):state])),
        frame:text(item.frame,80),visibility:text(item.visibility,80)};
    });
    const actionRefs=mapped(value.refs,true),contentRefs=mapped(value.content_refs,false);
    this.clearDocument(tab);tab.document='ubd:'+randomUUID();tab.refs=refs;
    tab.title=text(page.title);tab.url=text(page.url,16384);
    const image=images.find(item=>imageTypes.has(item.mimeType)&&typeof item.data==='string');
    const outline=text(value.outline,128*1024).replace(/\bp\d+:\d+\b/g,ref=>aliases.get(ref)??'[unavailable ref]');
    return {tab:tab.id,document:tab.document,state:{format:'semantic_v2',url:tab.url,title:tab.title,outline,refs:actionRefs,contentRefs,
      complete:snapshot.complete===true&&!localTruncated,truncated:localTruncated||snapshot.complete!==true,
      selectedNodes:typeof snapshot.selected_nodes==='number'?snapshot.selected_nodes:null,totalNodes:typeof snapshot.total_nodes==='number'?snapshot.total_nodes:null,
      continuationAvailable:typeof snapshot.continuation==='string',oopif:{status:text(value.oopif?.status,40),frames:typeof value.oopif?.frames==='number'?value.oopif.frames:0}},
      ...(image?{screenshotBytes:Array.from(Buffer.from(image.data,'base64'))}:{})};
  }
  async call(request:UpstreamBrowserRequest,context:DispatchContext):Promise<unknown>{
    const revision=this.revision;this.admit(context,revision);
    if(request.action==='windows')return this.chromeWindows(context,revision);
    if(request.action==='bind'){
      if(!positive(request.pid)||!positive(request.windowId))throw new NoDispatchError('Browser binding requires exact positive pid and windowId');
      const key=request.pid+':'+request.windowId;
      if(this.binding.has(key))throw new NoDispatchError('Exact browser window binding is already pending');
      this.binding.add(key);
      try{
        if(!(await this.chromeWindows(context,revision)).some(window=>window.pid===request.pid&&window.windowId===request.windowId))throw new NoDispatchError('Requested exact Chrome window is unavailable');
        const {value}=await this.invoke('get_browser_state',{pid:request.pid,window_id:request.windowId},context,revision,true);
        if(value.status!=='ok'||value.mode!=='bind'||value.binding_quality!=='exact'||value.mutation_allowed!==true||!identity(value.target_id)||!Array.isArray(value.tabs)||value.tabs.length>10000)throw new NoDispatchError('Exact browser binding is unverified; no input allowed');
        const upstreamTabs=value.tabs.map(object),ids=new Set<string>();
        for(const tab of upstreamTabs){if(!identity(tab.tab_id)||ids.has(tab.tab_id))throw new NoDispatchError('Browser tab inventory is malformed');ids.add(tab.tab_id);}
        const previous=this.windows.get(key);if(previous)for(const id of [...previous.tabs]){const tab=this.tabs.get(id);if(tab)this.forget(tab);}
        const window={id:'ubw:'+randomUUID(),tabs:new Set<string>()};this.windows.set(key,window);
        const tabs=upstreamTabs.map(tab=>{
          const bound:BoundTab={id:'ubt:'+randomUUID(),window:window.id,pid:request.pid,windowId:request.windowId,target:value.target_id,upstreamTab:tab.tab_id,generation:context.generation,title:text(tab.title),url:text(tab.url,16384),active:typeof tab.active==='boolean'?tab.active:null,refs:new Map(),busy:false};
          this.tabs.set(bound.id,bound);window.tabs.add(bound.id);
          return {id:bound.id,title:bound.title,url:bound.url,active:bound.active};
        });
        return {window:window.id,pid:request.pid,windowId:request.windowId,bindingQuality:'exact',tabs};
      }finally{this.binding.delete(key);}
    }
    if(request.action!=='observe'&&!identity(request.document))throw new NoDispatchError('A fresh browser document observation is required before input');
    const tab=this.tab(request.tab,context,revision,request.action==='observe'?undefined:request.document);
    if(tab.busy)throw new NoDispatchError('A browser operation is already pending for this exact tab');
    tab.busy=true;
    try{
      await this.validateWindow(tab,context,revision);
      this.tab(tab.id,context,revision,request.action==='observe'?undefined:request.document);
      if(request.action==='observe'){
        if(request.includeScreenshot!==undefined&&typeof request.includeScreenshot!=='boolean')throw new NoDispatchError('includeScreenshot must be boolean');
        // Failed or interrupted observations cannot preserve an earlier ref map.
        this.clearDocument(tab);
        const {value,images}=await this.invoke('get_browser_state',{target_id:tab.target,tab_id:tab.upstreamTab,snapshot_format:'semantic_v2',include_screenshot:request.includeScreenshot===true},context,revision,true,tab);
        if(request.includeScreenshot&&!images.some(item=>imageTypes.has(item.mimeType)&&typeof item.data==='string'))throw new NoDispatchError('Requested browser screenshot is unavailable');
        return this.state(tab,value,images);
      }
      let tool:string,args:Value={target_id:tab.target,tab_id:tab.upstreamTab};
      if(request.action==='navigate'){
        let url:URL;try{if(typeof request.url!=='string'||request.url.length>16384)throw new Error();url=new URL(request.url);}catch{throw new NoDispatchError('A valid bounded browser navigation URL is required');}
        if(!['http:','https:'].includes(url.protocol)&&request.url!=='about:blank')throw new NoDispatchError('Only http(s) and about:blank navigation are supported');
        tool='browser_navigate';args.url=request.url;this.clearDocument(tab);
      }else{
        const upstreamRef=tab.refs.get(request.ref);if(!upstreamRef)throw new NoDispatchError('Stale or foreign browser reference; observe the exact tab again');
        args.ref=upstreamRef;
        if(request.action==='click'){tool='browser_click';args.delivery_mode='background';args.input_route='trusted';}
        else if(request.action==='type'){
          if(typeof request.text!=='string'||request.text.length>65536||request.replace!==undefined&&typeof request.replace!=='boolean')throw new NoDispatchError('Browser typing requires bounded text and an optional boolean replace');
          tool='browser_type';args.text=request.text;args.replace=request.replace??false;args.mode='insert_text';
        }else if(request.action==='select'){
          if((typeof request.label==='string')===(typeof request.value==='string')||request.label!==undefined&&(typeof request.label!=='string'||request.label.length>4096)||request.value!==undefined&&(typeof request.value!=='string'||request.value.length>4096))throw new NoDispatchError('Browser select requires exactly one bounded label or value');
          tool='browser_select';if(request.label!==undefined)args.label=request.label;else args.value=request.value;
        }else throw new NoDispatchError('Unsupported upstream browser operation');
      }
      const {value}=await this.invoke(tool,args,context,revision,false,tab);
      const effect=['confirmed','partial','unverifiable','suspected_noop','refused'].includes(value.effect)?value.effect:'unverifiable';
      const route=['accessibility','synthetic_events','global_input','system_api','dom','trusted_input'].includes(value.route)?value.route:'unknown';
      return {tab:tab.id,status:'completed',effect,route,requestedDelivery:'background',...(request.action==='navigate'?{observationRequired:true}:{})};
    }finally{tab.busy=false;}
  }
  async revoke():Promise<void>{++this.revision;this.tabs.clear();this.windows.clear();this.binding.clear();await this.client.revoke();}
  async close():Promise<void>{this.closed=true;++this.revision;this.tabs.clear();this.windows.clear();this.binding.clear();await this.client.close();}
}

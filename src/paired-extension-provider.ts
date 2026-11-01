import {randomUUID} from 'node:crypto';
import {isAbsolute} from 'node:path';
import type {Page} from 'playwright-core';
import {NoDispatchError,type DispatchContext} from './contract.js';
import {validateBrowser,type BrowserProvider,type BrowserRequest} from './browser-contract.js';
import {PlaywrightBrowserProvider,type BrowserConnection} from './browser-provider.js';
import {PairedRelay} from './paired-relay.js';

export interface PairedExtensionConfig {root:string;extensionId:string;profileId:string;selectedApps?:string[]}
export interface PairedTabInfo {id:number;windowId:number;title?:string;url?:string;active?:boolean;lastAccessed?:number;openerTabId?:number}
export interface PairedInventory {profileId:string;browserEpoch:string;selectionSequence:number;tabs:PairedTabInfo[];lastFocusedWindowId:number|null;selectionSource:string}
export interface PairedRelatedTabs {profileId:string;browserEpoch:string;parent:{tabId:number;targetId:string};provenance?:'chrome-navigation-target';scope?:'observed-tracking-lifetime';tabs:{tabId:number;targetId?:string;openerTargetId?:string;sourceTabId?:number;sourceFrameId?:number}[]}
export interface PairedAcquisition {created?:boolean;tab:PairedTabInfo;targetInfo:{targetId:string};selection:{source:string;sequence:number;observedAt:string|number}}
export interface PairedRelayConnection {
  start():Promise<void>;
  inventory(context:DispatchContext):Promise<PairedInventory>;
  acquire(selector:{tabId:number}|{current:true},context:DispatchContext):Promise<PairedAcquisition>;
  relatedTabs?(tabId:number,context:DispatchContext):Promise<PairedRelatedTabs>;
  connectPlaywright():Promise<BrowserConnection>;
  pageForTarget(targetId:string):Promise<Page>;
  createTab?(url:string,context:DispatchContext):Promise<PairedAcquisition>;
  retire():Promise<void>;
  close():Promise<void>;
}
type AcquireRequest={operation:'acquire';browser:string;selection:'current'|string};
type InventoryRecord={publicId:string;chromeId:number;windowId:number;browserEpoch:string};
type BoundRecord={chromeId:number;browserEpoch:string;targetId:string;page:Page};
type Generation={relay:PairedRelayConnection;playwright:PlaywrightBrowserProvider;starting?:Promise<void>;retired:boolean;pending:Set<Promise<unknown>>;inventory:Map<string,InventoryRecord>;bindings:Map<string,BoundRecord>;browserEpoch?:string};
const uuid=/^[a-f0-9]{8}-[a-f0-9]{4}-[1-5][a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/i;
const positive=(value:unknown):value is number=>Number.isSafeInteger(value)&&Number(value)>0;
const bounded=(value:unknown,max=4096)=>typeof value==='string'?value.slice(0,max):'';
const observationTime=(value:unknown):string|number=>{
  if(typeof value==='number'&&Number.isSafeInteger(value)&&value>=0)return value;
  if(typeof value==='string'&&/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d{1,3})?Z$/.test(value)&&Number.isFinite(Date.parse(value)))return value;
  throw new NoDispatchError('Browser acquisition observation time is invalid');
};
const eligible=(tab:PairedTabInfo)=>{try{const url=new URL(tab.url??'');return ['http:','https:'].includes(url.protocol)||url.href==='about:blank';}catch{return false;}};

/** One per-controller generation owns pairing metadata, exact acquisition and its Playwright connection. */
export class PairedExtensionBrowserProvider implements BrowserProvider {
  private current?:Generation;
  private closed=false;
  private retirement?:Promise<void>;
  private cleanup:'idle'|'pending'|'failed'='idle';
  constructor(private readonly config:PairedExtensionConfig,private readonly makeRelay:(config:PairedExtensionConfig)=>PairedRelayConnection=config=>new PairedRelay(config)){
    if(!isAbsolute(config.root)||!/^[a-p]{32}$/.test(config.extensionId)||!uuid.test(config.profileId))throw new Error('Explicit paired browser root, extension identity and profile identity required');
  }
  private descriptor(){return {id:'chrome',name:'Paired Chrome',family:'chrome',type:'extension',headless:false,availability:'not_probed',capabilities:{existingProfiles:true,extension:true,borrowedTabs:true,inventoryScope:'paired-profile',currentTab:true,popups:true,snapshot:'main-document-aria',locators:true,screenshot:true,navigation:true,frames:true,dialogs:true,uploads:true,files:false,downloads:'monitoring',downloadsToFile:false,preview:false}};}
  private generation(context:DispatchContext):Generation {
    context.authorize?.();
    if(this.closed||this.cleanup!=='idle'||context.signal.aborted)throw new NoDispatchError('Paired browser generation fenced; cleanup pending or unconfirmed');
    if(this.current)return this.current;
    const relay=this.makeRelay(this.config);
    const playwright=new PlaywrightBrowserProvider({id:'chrome',mode:'extension',connect:()=>relay.connectPlaywright()});
    return this.current={relay,playwright,retired:false,pending:new Set(),inventory:new Map(),bindings:new Map()};
  }
  private admit(g:Generation,context:DispatchContext):void {
    context.authorize?.();
    if(this.closed||g.retired||this.current!==g||this.cleanup!=='idle'||context.signal.aborted)throw new NoDispatchError('Paired browser execution retired; no later step dispatched');
  }
  private async start(g:Generation,context:DispatchContext):Promise<void>{
    this.admit(g,context);g.starting??=g.relay.start();await g.starting;this.admit(g,context);
  }
  private async inventory(g:Generation,context:DispatchContext):Promise<Record<string,unknown>[]> {
    await this.start(g,context);
    const inventory=await g.relay.inventory(context);this.admit(g,context);
    if(inventory.profileId!==this.config.profileId||!uuid.test(inventory.browserEpoch)||!Number.isSafeInteger(inventory.selectionSequence)||inventory.selectionSequence<0||!Array.isArray(inventory.tabs)||inventory.tabs.length>10000)throw new NoDispatchError('Paired browser inventory identity is invalid');
    if(g.browserEpoch!==undefined&&g.browserEpoch!==inventory.browserEpoch){
      // A new extension lifetime cannot inherit debugger attachments or page handles.
      g.retired=true;throw new NoDispatchError('Paired browser restarted; retire and acquire fresh targets');
    }
    g.browserEpoch=inventory.browserEpoch;
    const previous=g.inventory,next=new Map<string,InventoryRecord>(),seen=new Set<number>(),result:Record<string,unknown>[]=[];
    for(const tab of inventory.tabs){
      if(!positive(tab.id)||!positive(tab.windowId)||seen.has(tab.id)||tab.openerTabId!==undefined&&!positive(tab.openerTabId))throw new NoDispatchError('Paired browser tab inventory is malformed');
      seen.add(tab.id);if(!eligible(tab))continue;
      const old=[...previous.values()].find(record=>record.chromeId===tab.id&&record.browserEpoch===inventory.browserEpoch);
      const record={publicId:old?.publicId??randomUUID(),chromeId:tab.id,windowId:tab.windowId,browserEpoch:inventory.browserEpoch};next.set(record.publicId,record);
      result.push({id:record.publicId,browserId:'chrome',title:bounded(tab.title),url:bounded(tab.url,16384),active:tab.active===true,windowId:tab.windowId,owned:false,claimed:false,selectionSource:bounded(inventory.selectionSource,80),selectionSequence:inventory.selectionSequence});
    }
    this.admit(g,context);g.inventory=next;return result;
  }
  async call(input:BrowserRequest,context:DispatchContext):Promise<unknown>{
    let request:BrowserRequest|AcquireRequest,g:Generation;
    try{
      request=validateBrowser(input);context.authorize?.();
      if(this.closed||this.cleanup!=='idle'||context.signal.aborted)throw new NoDispatchError('Paired browser generation fenced; cleanup pending or unconfirmed');
      const permitted=!this.config.selectedApps?.length||this.config.selectedApps.includes('com.google.Chrome');
      if(!permitted){if(request.operation==='list')return [];throw new NoDispatchError('Chrome is outside the configured application scope');}
      g=this.generation(context);this.admit(g,context);
    }catch(error){return Promise.reject(error instanceof NoDispatchError?error:new NoDispatchError('Invalid paired browser request; no input sent'));}
    const pending=this.perform(g,request,context);g.pending.add(pending);
    try{return await pending;}finally{g.pending.delete(pending);}
  }
  private async acquire(g:Generation,selection:string,context:DispatchContext):Promise<unknown>{
    await this.start(g,context);
    if(g.browserEpoch===undefined)await this.inventory(g,context);
    this.admit(g,context);
    let selector:{current:true}|{tabId:number};
    if(selection==='current')selector={current:true};
    else{
      // Reconcile the exact opaque ID against fresh profile/extension metadata.
      const original=g.inventory.get(selection);if(!original)throw new NoDispatchError('Unknown inventory tab; list paired tabs before acquisition');
      await this.inventory(g,context);this.admit(g,context);
      const current=g.inventory.get(selection);
      if(!current||current.chromeId!==original.chromeId||current.browserEpoch!==original.browserEpoch)throw new NoDispatchError('Exact inventory tab is closed or stale; no replacement selected');
      selector={tabId:current.chromeId};
    }
    const acquired=await g.relay.acquire(selector,context);this.admit(g,context);
    if(!positive(acquired?.tab?.id)||!positive(acquired.tab.windowId)||!eligible(acquired.tab)||typeof acquired?.targetInfo?.targetId!=='string'||!acquired.targetInfo.targetId||acquired.targetInfo.targetId.length>256||'tabId' in selector&&acquired.tab.id!==selector.tabId)throw new Error('Browser acquisition returned unverified target identity; retire before retrying');
    const page=await g.relay.pageForTarget(acquired.targetInfo.targetId);this.admit(g,context);
    const value=await g.playwright.bindPage(page,context,acquired.created===true);this.admit(g,context);
    this.rememberBinding(g,acquired,page,value);
    return {...value as Record<string,unknown>,selection:{source:bounded(acquired.selection?.source,80),sequence:acquired.selection?.sequence,observedAt:observationTime(acquired.selection?.observedAt)},windowId:acquired.tab.windowId};
  }
  private rememberBinding(g:Generation,acquired:PairedAcquisition,page:Page,value:unknown):void {
    const id=(value as Record<string,unknown>)?.id;
    if(typeof id!=='string'||!id||id.length>256||!g.browserEpoch||!positive(acquired?.tab?.id)||typeof acquired?.targetInfo?.targetId!=='string'||!acquired.targetInfo.targetId)throw new Error('Acquired popup parent identity unverified; retire before retrying');
    const existing=g.bindings.get(id);
    if(existing&&(existing.chromeId!==acquired.tab.id||existing.targetId!==acquired.targetInfo.targetId||existing.page!==page||existing.browserEpoch!==g.browserEpoch)){g.retired=true;throw new Error('Acquired tab mapping changed; no replacement parent selected');}
    g.bindings.set(id,{chromeId:acquired.tab.id,targetId:acquired.targetInfo.targetId,page,browserEpoch:g.browserEpoch});
  }
  private async popups(g:Generation,tab:string,context:DispatchContext):Promise<unknown>{
    const parent=g.bindings.get(tab);
    if(!parent||parent.page.isClosed())throw new NoDispatchError('Exact popup parent is unknown or closed; no replacement selected');
    if(!g.relay.relatedTabs)throw new NoDispatchError('Exact popup discovery is unavailable for this relay');
    const related=await g.relay.relatedTabs(parent.chromeId,context);this.admit(g,context);
    if(related?.browserEpoch!==parent.browserEpoch){g.retired=true;throw new NoDispatchError('Paired browser restarted; retire and acquire fresh targets');}
    if(related?.profileId!==this.config.profileId||related.browserEpoch!==parent.browserEpoch||related.parent?.tabId!==parent.chromeId||related.parent.targetId!==parent.targetId||!Array.isArray(related.tabs)||related.tabs.length>256)throw new NoDispatchError('Exact popup relationship identity is unverified');
    const ids=new Set<number>(),targets=new Set<string>();
    for(const proof of related.tabs){
      if(!positive(proof?.tabId)||proof.tabId===parent.chromeId||ids.has(proof.tabId)||(related.provenance==='chrome-navigation-target'?(related.scope!=='observed-tracking-lifetime'||proof.sourceTabId!==parent.chromeId||typeof proof.sourceFrameId!=='number'||!Number.isSafeInteger(proof.sourceFrameId)||proof.sourceFrameId<0):(typeof proof.targetId!=='string'||!proof.targetId||proof.targetId.length>256||typeof proof.openerTargetId!=='string'||!proof.openerTargetId||proof.openerTargetId.length>256||targets.has(proof.targetId))))throw new NoDispatchError('Exact popup relationship mapping is unverified');
      ids.add(proof.tabId);if(typeof proof.targetId==='string')targets.add(proof.targetId);
    }
    const inventory=await this.inventory(g,context);this.admit(g,context);
    if(g.bindings.get(tab)!==parent||parent.page.isClosed()||parent.browserEpoch!==g.browserEpoch||![...g.inventory.values()].some(record=>record.chromeId===parent.chromeId&&record.browserEpoch===parent.browserEpoch))throw new NoDispatchError('Exact popup parent is closed or stale; no replacement selected');
    // CDP opener identity is separate from Chrome's tab-strip grouping relation.
    // Discovery never attaches or grants creation ownership to related tabs.
    return inventory.filter(info=>ids.has(g.inventory.get(String(info.id))!.chromeId)).map(info=>({...info,provenance:related.provenance==='chrome-navigation-target'?'chrome-navigation-target':'cdp-opener-relationship',scope:related.provenance==='chrome-navigation-target'?'observed-tracking-lifetime':'current-target-metadata'}));
  }
  private async perform(g:Generation,request:BrowserRequest|AcquireRequest,context:DispatchContext):Promise<unknown>{
    this.admit(g,context);
    const permitted=!this.config.selectedApps?.length||this.config.selectedApps.includes('com.google.Chrome');
    if(request.operation==='list')return permitted?[this.descriptor()]:[];
    if(!permitted)throw new NoDispatchError('Chrome is outside the configured application scope');
    if(request.operation==='select'){if(request.id!=='chrome')throw new NoDispatchError('Requested browser unavailable');return this.descriptor();}
    if('browser' in request&&request.browser!=='chrome')throw new NoDispatchError('Requested browser unavailable');
    if(request.operation==='tabs')return this.inventory(g,context);
    if(request.operation==='popups')return this.popups(g,request.tab,context);
    if(request.operation==='new'){
      g.playwright.assertCanMutate(context);
      await this.start(g,context);if(g.browserEpoch===undefined)await this.inventory(g,context);this.admit(g,context);g.playwright.assertCanMutate(context);if(!g.relay.createTab)throw new NoDispatchError('Explicit tab creation unavailable');
      const acquired=await g.relay.createTab(request.url??'about:blank',context);this.admit(g,context);
      const page=await g.relay.pageForTarget(acquired.targetInfo.targetId);this.admit(g,context);
      const observed=await g.playwright.bindPage(page,context,true);this.admit(g,context);this.rememberBinding(g,acquired,page,observed);return observed;
    }
    if(request.operation==='acquire')return this.acquire(g,request.selection,context);
    if(request.operation==='bind'||request.operation==='claim'){
      if(g.inventory.has(request.tab))return this.acquire(g,request.tab,context);
    }
    if(request.operation==='upstream')throw new NoDispatchError('Typed Driver refs are not paired Playwright locators');
    // Ordinary calls can target only page handles returned by explicit acquisition.
    // No page is opened or attached in response to an empty inventory.
    const result=await g.playwright.call(request,context);
    try{this.admit(g,context);}catch{throw new Error('Paired browser response belongs to retired execution; delivered effects may be unknown');}
    return result;
  }
  revoke():Promise<void>{
    if(this.cleanup==='pending')return this.retirement!;
    const g=this.current;if(!g)return Promise.resolve();
    g.retired=true;g.inventory.clear();g.bindings.clear();this.cleanup='pending';
    // Invoke the independent relay fence before awaiting Playwright cancellation.
    const relayRetirement=g.relay.retire();
    this.retirement=(async()=>{
      const results=await Promise.allSettled([relayRetirement,g.playwright.revoke()]);
      await Promise.allSettled([...g.pending]);
      if(results.some(result=>result.status==='rejected'))throw new Error('Paired browser retirement unconfirmed');
      await g.relay.close();
      if(this.current===g)this.current=undefined;
      this.cleanup='idle';
    })().catch(error=>{this.cleanup='failed';throw error;});
    void this.retirement.catch(()=>{});return this.retirement;
  }
  async close():Promise<void>{this.closed=true;await this.revoke();}
}

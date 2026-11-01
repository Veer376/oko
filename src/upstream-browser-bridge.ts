import {NoDispatchError,type DispatchContext} from './contract.js';
import {validateBrowser,type BrowserProvider,type BrowserRequest} from './browser-contract.js';
import {UpstreamBrowserProvider} from './upstream-browser-provider.js';
import type {UpstreamClient} from './upstream-client.js';

/** Maps facade discovery to the typed Driver browser API; never acquires a tab implicitly. */
export class UpstreamBrowserBridge implements BrowserProvider {
  private readonly provider:UpstreamBrowserProvider;
  private closed=false;
  private revision=0;
  constructor(client:Pick<UpstreamClient,'call'|'revoke'|'close'>,private readonly selectedApps:string[]=[]){this.provider=new UpstreamBrowserProvider(client);}
  private descriptor(){return {id:'chrome',name:'Google Chrome',family:'chrome',type:'cdp',capabilities:{api:'driver',existingTabs:true,inventoryScope:'explicitly_bound_windows',currentTab:false,newTabs:false,playwright:false}};}
  async call(input:BrowserRequest,context:DispatchContext):Promise<unknown>{
    const request=validateBrowser(input),revision=this.revision;
    context.authorize?.();
    if(this.closed||context.signal.aborted)throw new NoDispatchError('Browser generation retired');
    const allowed=!this.selectedApps.length||this.selectedApps.includes('com.google.Chrome');
    if(request.operation==='list')return allowed?[this.descriptor()]:[];
    if(!allowed)throw new NoDispatchError('Chrome is outside the configured application scope');
    if(request.operation==='select'){
      if(request.id!=='chrome')throw new NoDispatchError('Requested browser unavailable');
      return this.descriptor();
    }
    if(request.operation==='tabs'){
      if(request.browser!=='chrome')throw new NoDispatchError('Requested browser unavailable');
      const tabs=this.provider.attachedTabs(context);
      if(!tabs.length)throw new NoDispatchError('No browser window connected; use browser.windows() and browser.connect({pid,windowId})');
      return tabs;
    }
    const action=request.operation==='upstream'?request.request:
      request.operation==='bind'||request.operation==='claim'?{action:'observe' as const,tab:request.tab}:undefined;
    if(!action)throw new NoDispatchError('unsupported_capability: use the documented Driver browser API; no fallback performed');
    const result=await this.provider.call(action,context) as Record<string,any>;
    if(this.closed||context.signal.aborted||revision!==this.revision)throw new Error('Browser result belongs to a retired generation');
    context.authorize?.();
    return request.operation==='bind'||request.operation==='claim'?{...result,id:request.tab,browserId:'chrome',api:'driver',owned:false}:result;
  }
  async revoke(){++this.revision;await this.provider.revoke();}
  async close(){this.closed=true;++this.revision;await this.provider.close();}
}

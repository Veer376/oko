import type {Browser,Page} from 'playwright-core';
import {NoDispatchError} from './contract.js';

/** One pointer-input lease per tab. Never selects a Chrome tab or weakens actionability. */
export function extensionPointerPreparation(browser:Browser){
  const tails=new WeakMap<Page,Promise<void>>();
  return async(page:Page,validate:()=>void):Promise<()=>Promise<void>>=>{
    const previous=tails.get(page)??Promise.resolve();
    let unlock!:()=>void;
    const gate=new Promise<void>(resolve=>{unlock=resolve;});
    const tail=previous.then(()=>gate);tails.set(page,tail);
    await previous;
    let send:((enabled:boolean)=>Promise<unknown>)|undefined,attempted=false;
    const releaseQueue=()=>{if(tails.get(page)===tail)tails.delete(page);unlock();};
    const restore=async()=>{
      if(!attempted||!browser.isConnected())return;
      try{await send!(false);}catch{
        // Uncertain restoration retires this transport. No physical tab closes,
        // no further operations use it, and no input is replayed.
        await browser.close();throw new Error('Tab focus-emulation cleanup unconfirmed; connection retired');
      }
    };
    try{
      validate();
      if(!browser.isConnected()||page.isClosed())throw new NoDispatchError('Exact tab connection closed before pointer preparation');
      // Pinned 1.64.1 in-process factory: public newCDPSession requires
      // Target.attachToBrowserTarget, which Chrome's debugger extension refuses.
      // Reuse only this granted page's existing main-frame session. Version and
      // factory shape are checked by the worker; never select a replacement tab.
      const p=page as unknown as {_connection?:{toImpl?:(page:Page)=>{delegate?:{_mainFrameSession?:{_client?:{send:(method:string,args:{enabled:boolean})=>Promise<unknown>}}}}}};
      const session=p._connection?.toImpl?.(page)?.delegate?._mainFrameSession?._client;
      if(!session||typeof session.send!=='function')throw new NoDispatchError('Pinned exact-tab pointer preparation unavailable');
      send=enabled=>session.send('Emulation.setFocusEmulationEnabled',{enabled});
      attempted=true;await send(true);validate();
    }catch(error){try{await restore();}finally{releaseQueue();}throw error;}
    let released=false;
    return async()=>{
      if(released)return;released=true;
      try{await restore();}finally{releaseQueue();}
    };
  };
}

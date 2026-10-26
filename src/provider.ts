import { readFile, rm } from 'node:fs/promises';
import { randomUUID } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { isAbsolute, join } from 'node:path';
import { homedir } from 'node:os';
import { CuaDriverClient, OpenSky } from 'opensky-cua';
import { NoDispatchError, type NativeMethod, type NativeProvider, type DispatchContext } from './contract.js';
import { DispatchDriver, type NativeDriver } from './dispatch-driver.js';
import { DaemonSocketDriverClient } from './daemon-driver.js';

type ProviderConfig={binaryPath:string;appPath:string;socket?:string;homeDir?:string;foregroundPolicy?:'allow'|'deny';coordinatePolicy?:'allow'|'deny';nativeTransport?:'cli'|'daemon'};
type Generation={sdk:OpenSky;driver:DispatchDriver;stateDirectory:string;pending:Set<Promise<unknown>>;retired:boolean};

/** Native credentials, helper configuration and SDK ownership never enter evaluated JS. */
export class OpenSkyProvider implements NativeProvider {
  private current?:Generation;
  private lastStateDirectory='';
  private retirement?:Promise<void>;
  private retirementPending=false;
  private retirementFailed=false;
  private closed=false;
  private readonly native:NativeDriver;
  private readonly homeDir:string;
  /** Last/current generation's SDK files; native helper home/socket stay shared. */
  get stateDirectory():string {return this.lastStateDirectory;}
  constructor(private readonly config:ProviderConfig,driver?:NativeDriver) {
    if (!isAbsolute(config.binaryPath)||!isAbsolute(config.appPath)) throw new Error('Explicit absolute native binaryPath and appPath are required');
    this.homeDir=config.homeDir??join(homedir(),'Library','Application Support','CompanionComputerUse');
    if(!isAbsolute(this.homeDir)||(config.socket!==undefined&&!isAbsolute(config.socket)))throw new Error('Native homeDir and socket must be absolute');
    // Explicit labels live in SDK payloads, never the CLI's implicit-session
    // option (which enables automatic session revival and operation replay).
    const options={env:{...process.env,CUA_HOME:this.homeDir},binaryPath:config.binaryPath,appPath:config.appPath,socket:config.socket,autoStart:false,autoInstall:false,timeoutMs:null,allowExistingBrowserProfiles:false};
    if(config.nativeTransport==='daemon'&&!config.socket)throw new Error('Daemon transport requires an explicit socket');
    this.native=driver??(config.nativeTransport==='daemon'?new DaemonSocketDriverClient({...options,socket:config.socket!}):new CuaDriverClient(options));
    this.current=this.createGeneration();
  }
  resetRetiredDaemonIdentity():void {
    if(this.current||this.retirementPending||this.retirementFailed)throw new Error('Native retirement required before identity reset');
    if(this.native instanceof DaemonSocketDriverClient)this.native.forgetRetiredIdentity();
  }
  private createGeneration():Generation {
    const stateDirectory=join(this.homeDir,'clients',randomUUID());
    const driver=new DispatchDriver(this.native,this.config.foregroundPolicy);
    const sdk=new OpenSky({target:'mac',session:`companion-${randomUUID()}`,preferTypedBrowser:false,autoLaunch:true,homeDir:stateDirectory,driver,onRecovery:event=>driver.recordRecovery(event)});
    this.lastStateDirectory=stateDirectory;
    return {sdk,driver,stateDirectory,pending:new Set(),retired:false};
  }
  /** Fence immediately; pending/partial native cleanup never permits replacement input. */
  revoke():Promise<void> {
    if(this.retirementPending)return this.retirement!;
    const generation=this.current;
    if(!generation)return Promise.resolve();
    generation.retired=true;generation.driver.beginClose();
    this.retirementPending=true;this.retirementFailed=false;
    // Start outside the workflow lane: the helper must see pending termination
    // while an admitted AX worker is still waiting at a cooperative checkpoint.
    const stop=generation.pending.size?generation.driver.requestStop():Promise.resolve();
    this.retirement=(async()=>{
      // A final exact inactive receipt supersedes a failed early Stop request.
      // Neither an early transport failure nor pending cleanup proves no effect.
      const early=stop.catch(()=>undefined);
      await Promise.allSettled([...generation.pending]);
      await early;
      await generation.sdk.close();
      await rm(generation.stateDirectory,{recursive:true,force:true});
      if(this.current===generation)this.current=undefined;
    })().then(()=>{this.retirementFailed=false;},error=>{this.retirementFailed=true;throw error;})
      .finally(()=>{this.retirementPending=false;});
    // The caller may intentionally return Stop immediately; retain failure state
    // without turning deferred cleanup into an unhandled rejection.
    void this.retirement.catch(()=>{});
    return this.retirement;
  }
  async call(method:NativeMethod,args:Record<string,unknown>,context:DispatchContext):Promise<unknown> {
    if(method==='list_windows'||method==='get_app_state'&&typeof args.app!=='string')throw new NoDispatchError('Explicit window discovery/binding requires the upstream native provider; no input sent');
    if(this.closed||this.retirementPending||this.retirementFailed||this.current?.retired)throw new NoDispatchError('Native generation fenced; exact native session cleanup is pending or unconfirmed');
    if(context.signal.aborted) throw new NoDispatchError('Session revoked before native dispatch');
    if(this.config.coordinatePolicy==='deny'&&(method==='drag'||(['click','scroll'].includes(method)&&args.x!==undefined)))throw new NoDispatchError('Coordinate input policy refuses this operation before native dispatch');
    if ((method==='click' && (args.key!==undefined||args.duration!==undefined)) || (method==='press_key'&&args.duration!==undefined)) throw new NoDispatchError('unsupported_option: native adapter does not implement click chord/hold or key hold; no input sent');
    const generation=this.current??(this.current=this.createGeneration());
    const pending=generation.driver.run(context,async()=>{
      const sdk=generation.sdk;
      if(method==='get_app_state') {
        const state = await sdk.get_app_state({...args,app:args.app as string,includeScreenshot:true,scope:'app'});
        let screenshotBytes:number[]|undefined;
        if(state.screenshot) {
          const url = new URL(state.screenshot.url);
          if(url.protocol!=='file:') throw new Error('Native screenshot must be a local SDK file');
          screenshotBytes=Array.from(await readFile(fileURLToPath(url)));
        }
        return {...state,screenshotBytes};
      }
      if(method==='list_apps') return sdk.list_apps();
      if(method==='set_value') return sdk.set_value({...args,app:args.app as string,element_index:args.element_index as number,value:args.value as string,allow_scripted_rename:false});
      // The explicit allowlist above excludes SDK browser, navigation and raw-driver capabilities.
      const implementation = sdk[method] as (args:any)=>Promise<unknown>;
      return implementation.call(sdk,args);
    });
    generation.pending.add(pending);
    try{return await pending;}finally{generation.pending.delete(pending);}
  }
  async close():Promise<void> {this.closed=true;await this.revoke();}
}

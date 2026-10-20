import {connect} from 'node:net';
import {isAbsolute} from 'node:path';
import {CuaDriverClient,OpenSkyError,parseDriverOutput,parseDriverRefusal} from 'opensky-cua';
import {controlFailure,ControlFailure} from './control-error.js';
import type {NativeDriver} from './dispatch-driver.js';

type Options=ConstructorParameters<typeof CuaDriverClient>[0]&{socket:string};
const record=(v:unknown):Record<string,unknown>|undefined=>v!==null&&typeof v==='object'&&!Array.isArray(v)?v as Record<string,unknown>:undefined;
const failure=(message:string,code:string,delivery:'unknown'|'not_dispatched')=>new OpenSkyError(message,code,{delivery});

/** Same daemon-enforced explicit-session protocol as CLI calls. Each request
 * owns its socket, so exact-session Stop cannot queue behind an admitted AX call.
 * This is local standalone IPC; it does not inherit reference/embedded authority.
 */
export class DaemonSocketDriverClient implements NativeDriver {
 readonly sessionOwnership={kind:'cli-explicit'} as const;
 private readonly helper:CuaDriverClient;
 private daemonPid?:number;
 constructor(private readonly options:Options,private readonly timeoutMs=30_000,private readonly maxBytes=64*1024*1024){
  if(!options||!isAbsolute(options.socket))throw new Error('Explicit absolute daemon socket required');
  if(!Number.isSafeInteger(timeoutMs)||timeoutMs<=0||!Number.isSafeInteger(maxBytes)||maxBytes<=0)throw new Error('Positive bounded transport limits required');
  this.helper=new CuaDriverClient({...options,autoStart:false,autoInstall:false,session:undefined});
 }
 forgetRetiredIdentity(){this.daemonPid=undefined;}
 status(){return this.helper.status();}
 ensureDaemon(){return this.helper.ensureDaemon();}
 listTools(){return this.helper.listTools();}
 async call(tool:string,args:Record<string,unknown>={}):ReturnType<NativeDriver['call']>{
  if(typeof args.session!=='string'||!args.session.trim()||args.session==='default')throw failure('Explicit owned native session required; no input was sent','daemon_session_required','not_dispatched');
  // Freeze arguments before the readiness await. The SDK remains responsible
  // for session admission and no-replay cleanup, exactly as with the CLI.
  const frozen=JSON.parse(JSON.stringify(args)) as Record<string,unknown>;
  await this.helper.ensureDaemon();
  const payload=this.helper.prepareArguments(frozen,tool);
  const envelope=await this.exchange(tool,payload);
  const parsed=parseDriverOutput(JSON.stringify(envelope));
  const refusal=parseDriverRefusal(parsed.result.structured,parsed.result.text);
  const raw=record(parsed.result.raw),structured=record(parsed.result.structured);
  if(parsed.isError||refusal){
   const message=refusal?.message||parsed.message||'Native daemon operation failed';
   // Only a daemon-validated refusal receipt proves no registry dispatch.
   if(structured?.delivery==='not_dispatched'){
    const code=message.includes('idle timeout exceeded')?'policy_idle_expired':message.includes('capability manifest expired')?'policy_absolute_expired':message.includes('outside the capability manifest')?'app_not_approved':refusal?.code==='authorization_suspended'?'authorization_revoked':'authorization_denied';
    const recovery=code==='app_not_approved'?'approve_app':code.startsWith('policy_')?'reconnect':'repair_configuration';
    throw controlFailure(code,'authorization',message+(code.startsWith('policy_')?'. Renaming the app cannot renew this policy.':''),recovery);
   }
   throw new OpenSkyError(message,refusal?.code??(typeof structured?.code==='string'&&structured.code?structured.code:undefined),parsed.result.structured);
  }
  const images=Array.isArray(raw?.content)?raw.content.map(record).filter(x=>x?.type==='image'):[];
  if(images.length>1)throw failure('Multiple native images cannot be mapped to one screenshot','daemon_image_ambiguous','unknown');
  if(structured&&images.length===1){
   const image=images[0]!;if(typeof image.data!=='string'||typeof image.mimeType!=='string')throw failure('Invalid native image envelope','daemon_image_invalid','unknown');
   parsed.result.structured={...structured,screenshot_png_b64:image.data,screenshot_mime_type:image.mimeType};
  }
  return parsed.result;
 }
 private exchange(tool:string,args:Record<string,unknown>):Promise<unknown>{
  return new Promise((resolve,reject)=>{
   const socket=connect({path:this.options.socket});let buffer=Buffer.alloc(0),phase:'metadata'|'call'='metadata',dispatched=false,done=false;
   const end=(error?:unknown,value?:unknown)=>{if(done)return;done=true;clearTimeout(timer);socket.destroy();error?reject(error):resolve(value);};
   const transportError=(message:string,code:string)=>failure(message,code,dispatched?'unknown':'not_dispatched');
   const timer=setTimeout(()=>end(transportError('Native daemon deadline expired; uncertain input was not replayed','daemon_transport_timeout')),this.timeoutMs);
   socket.once('error',error=>end(transportError('Native daemon connection failed: '+error.message,'daemon_transport_error')));
   socket.once('close',()=>{if(!done)end(transportError('Native daemon disconnected before a complete reply; no replay','daemon_transport_disconnected'));});
   socket.once('connect',()=>socket.write(JSON.stringify({method:'metadata'})+'\n'));
   socket.on('data',chunk=>{
    if(done)return;buffer=Buffer.concat([buffer,chunk]);
    if(buffer.length>this.maxBytes){end(transportError('Native daemon response exceeded bound','daemon_response_bound'));return;}
    const newline=buffer.indexOf(10);if(newline<0)return;
    const remaining=buffer.subarray(newline+1);if(remaining.length){end(transportError('Unexpected additional daemon response','daemon_response_ambiguous'));return;}
    let response:Record<string,unknown>|undefined;try{response=record(JSON.parse(buffer.subarray(0,newline).toString('utf8')));}catch{/* refuse below */}buffer=Buffer.alloc(0);
    if(!response||typeof response.ok!=='boolean'){end(transportError('Malformed native daemon reply','daemon_response_invalid'));return;}
    if(!response.ok){if(response.code===75&&typeof response.error==='string'&&response.error.startsWith('permissions_pending:')){end(controlFailure('missing_macos_permission','authorization','The helper permission gate refused before native dispatch. Enable Accessibility and Screen Recording.','grant_macos_permission'));return;}end(transportError(typeof response.error==='string'?response.error:'Native daemon refused request','daemon_request_refused'));return;}
    if(phase==='metadata'){
     const meta=record(response.result);
     if(!meta||meta.contract_version!=='0.8.0-opensky.1'||meta.tools_list_schema_version!=='1'
      ||meta.embedded!==false||!Number.isSafeInteger(meta.pid)||Number(meta.pid)<=0){end(transportError('Incompatible standalone native daemon; no input was sent','daemon_metadata_mismatch'));return;}
     if(this.daemonPid!==undefined&&this.daemonPid!==meta.pid){end(transportError('Native daemon process changed; re-establish authority before input','daemon_replaced'));return;}
     this.daemonPid=Number(meta.pid);phase='call';dispatched=true;
     socket.write(JSON.stringify({method:'call',name:tool,args,session_id:'cli-explicit',observation_origin:'direct',client_kind:'cli'})+'\n');
    }else if(response.result===undefined)end(transportError('Native daemon omitted operation result','daemon_result_missing'));
    else end(undefined,response.result);
   });
  });
 }
}

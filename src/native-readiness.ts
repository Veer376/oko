import {connect} from 'node:net';
import {execFile} from 'node:child_process';
import {promisify} from 'node:util';
import {controlFailure,ControlFailure,issueFromWire} from './control-error.js';
import type {DesktopLease} from './desktop-lease.js';
const exec=promisify(execFile);
/** Content-free, non-refreshing daemon query, independent of action authority. */
export async function nativeQuery(socketPath:string,method:string):Promise<any>{
 return new Promise((resolve,reject)=>{
  const socket=connect(socketPath);let buffer='',done=false;
  const end=(error?:unknown,value?:unknown)=>{if(done)return;done=true;clearTimeout(timer);socket.destroy();error?reject(error):resolve(value);};
  const fail=()=>end(controlFailure('transport_failure','readiness','Native readiness acknowledgement unavailable; ownership remains fenced.','inspect_native_retirement'));
  const timer=setTimeout(fail,3000);socket.once('error',fail);socket.once('close',()=>{if(!done)fail();});
  socket.once('connect',()=>socket.write(JSON.stringify({method})+'\n'));
  socket.on('data',bytes=>{buffer+=bytes.toString('utf8');if(buffer.length>1024*1024){fail();return;}const at=buffer.indexOf('\n');if(at<0)return;
   try{const value=JSON.parse(buffer.slice(0,at));if(value.ok!==true)throw new Error();end(undefined,value.result);}catch{fail();}
  });
 });
}
export function lifetime(status:any):'valid'|'idle_expired'|'absolute_expired'{
 if(status?.companion_lifecycle_version!==2)throw controlFailure('helper_update_required','readiness','The helper lacks the required lifecycle contract. Install the matching native/runtime pair.','update_helper');
 if(status.authorization_suspended)throw controlFailure('authorization_revoked','authorization','Native authorization was revoked; it cannot be renewed as idle expiry.','repair_configuration');
 if(!['permission_mode_valid','user_policy_valid','managed_policy_valid','capability_manifest_valid','capability_manifest_approved_at_startup'].every(key=>status[key]===true))throw controlFailure('invalid_policy','readiness','The helper policy is invalid or unapproved.','repair_configuration');
 const state=status.capability_manifest?.lifetime_state;
 if(!['valid','idle_expired','absolute_expired'].includes(state))throw controlFailure('invalid_policy','readiness','The helper did not supply a valid lifetime state.','repair_configuration');
 return state;
}
export class NativeReadiness {
 constructor(private readonly socket:string,private readonly profile:string,private readonly bootstrap:string,private readonly admission:DesktopLease){}
 async inspect(){
  const status=await nativeQuery(this.socket,'authorization_status'),state=lifetime(status),permissions=status.macos_permissions;
  if(!permissions||typeof permissions.accessibility!=='boolean'||typeof permissions.screen_recording!=='boolean')throw controlFailure('transport_failure','readiness','Native permission preflight is unavailable.','reconnect');
  if(!permissions.accessibility||!permissions.screen_recording)throw controlFailure('missing_macos_permission','readiness','The helper lacks Accessibility or Screen Recording permission. No cell was evaluated.','grant_macos_permission');
  return state;
 }
 async renew(){
  try{await exec('/usr/bin/python3',[this.bootstrap,'--profile',this.profile,'--renew'],{env:{...process.env,COMPANION_CUA_ADMISSION_TOKEN:this.admission.admissionToken()},timeout:20000,maxBuffer:65536});}
  catch(error){
   const stderr=(error as {stderr?:string}).stderr;
   if(stderr)for(const line of stderr.trim().split('\n').reverse())try{const issue=issueFromWire(JSON.parse(line).computerUseError);if(issue)throw new ControlFailure('Native renewal refused. Follow the structured recovery action; the cell was not evaluated.',issue);}catch(found){if(found instanceof ControlFailure)throw found;}
   throw controlFailure('transport_failure','readiness','Helper renewal did not produce a readiness acknowledgement. No cell was evaluated.','inspect_native_retirement');
  }
 }
}

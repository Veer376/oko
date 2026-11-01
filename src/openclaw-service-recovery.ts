import {execFileSync,spawn} from 'node:child_process';
import {createHash} from 'node:crypto';
import {open,readdir,unlink,rmdir,lstat} from 'node:fs/promises';
import {constants} from 'node:fs';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {connect} from 'node:net';
import {OpenClawServiceError,privateBytes,privateDirectory,readServiceManifest,validateDesktopAdmission,type OpenClawAdmission,type OpenClawSession} from './openclaw-service-owner.js';
const fail=()=>new OpenClawServiceError('cleanup_unconfirmed','Crashed browser owner could not be retired with exact evidence',true);
function start(pid:number):string|undefined{try{return execFileSync('/bin/ps',['-p',String(pid),'-o','lstart='],{encoding:'utf8',stdio:['ignore','pipe','ignore']}).trim()||undefined;}catch{return;}}
async function closed(port:number){return new Promise<boolean>(resolve=>{const socket=connect(port,'127.0.0.1');socket.once('connect',()=>{socket.destroy();resolve(false);});socket.once('error',()=>resolve(true));socket.setTimeout(500,()=>{socket.destroy();resolve(false);});});}
const hash=(bytes:string|Buffer)=>createHash('sha256').update(bytes).digest('hex');
async function createProof(path:string,value:unknown){const file=await open(path,constants.O_WRONLY|constants.O_CREAT|constants.O_EXCL|constants.O_NOFOLLOW,0o600);try{await file.writeFile(JSON.stringify(value));await file.sync();}finally{await file.close();}}
/** Kernel ownership is released after helper crashes; the permanent lock inode is never reclaimed. */
export async function recoverCrashedOpenClaw(root:string,manifestPath:string,lease:OpenClawSession,admission:OpenClawAdmission):Promise<void>{
 await privateDirectory(root);const lock=join(root,'recovery.lock');const file=await open(lock,constants.O_WRONLY|constants.O_CREAT|constants.O_NOFOLLOW,0o600);await file.close();await privateBytes(lock,0);
 await new Promise<void>((resolve,reject)=>{
  const child=spawn('/usr/bin/lockf',['-k','-t','0',lock,process.execPath,fileURLToPath(import.meta.url),root,manifestPath],{stdio:['pipe','ignore','ignore']});
  // A client deadline never kills lockf separately from its worker: the worker retains
  // kernel serialization until it exits, and callers retain uncertain native authority.
  const timer=setTimeout(()=>{reject(fail());},45000);
  child.once('error',()=>{clearTimeout(timer);reject(fail());});child.once('exit',code=>{clearTimeout(timer);code===0?resolve():reject(fail());});child.stdin.on('error',()=>{});child.stdin.end(JSON.stringify({lease,admission}));
 });
}
async function recoverLocked(root:string,manifestPath:string,lease:OpenClawSession,admission:OpenClawAdmission):Promise<void>{
 const directory=join(root,'owner');
 if(!/^[a-f\d-]{36}$/.test(lease?.serviceEpoch??'')||!/^[a-f\d-]{36}$/.test(lease?.sessionId??''))throw fail();
 const {manifest,digest}=await readServiceManifest(manifestPath);await validateDesktopAdmission(admission,manifest.desktopLeasePath);
 const journalPath=join(root,'receipts',lease.serviceEpoch+'-'+lease.sessionId+'.recovery.json'),proof=join(root,'receipts',lease.serviceEpoch+'-'+lease.sessionId+'.json');
 let journal:any;try{journal=JSON.parse((await privateBytes(journalPath,16384)).toString('utf8'));}catch(error:any){if(error.code!=='ENOENT')throw fail();}
 try{await privateDirectory(directory);}catch(error:any){
  if(error.code!=='ENOENT')throw fail();
  // A completed exact receipt is idempotent after final rmdir. No absent/new directory is mutated.
  const receipt=JSON.parse((await privateBytes(proof,4096)).toString('utf8'));
  if(!journal||journal.version!==1||journal.manifestDigest!==digest||journal.serviceEpoch!==lease.serviceEpoch||journal.sessionId!==lease.sessionId||journal.controllerSHA256!==hash(admission.token)||journal.phase!=='stop_acknowledged'||journal.profile!==manifest.profile||typeof journal.stopped!=='boolean'||receipt.cleanup!=='confirmed'||receipt.manifestDigest!==digest||receipt.serviceEpoch!==lease.serviceEpoch||receipt.sessionId!==lease.sessionId)throw fail();
  return;
 }
 let recordBytes:Buffer;try{recordBytes=await privateBytes(join(directory,'owner.json'),8192);}catch(error:any){if(error.code!=='ENOENT'||typeof journal?.ownerRecordBytes!=='string')throw fail();recordBytes=Buffer.from(journal.ownerRecordBytes,'utf8');}
 const record=JSON.parse(recordBytes.toString('utf8')),directoryIdentity=await lstat(directory);
 if(record.manifestPath!==manifestPath||record.manifestDigest!==digest||record.serviceEpoch!==lease.serviceEpoch||record.bootSessionUUID!==admission.bootSessionUUID||!Number.isSafeInteger(record.pid)||record.pid<1||start(record.pid))throw fail();
 const controllerSHA256=hash(admission.token);
 if(record.activeSession&&(record.activeSession.sessionId!==lease.sessionId||record.activeSession.controllerSHA256!==controllerSHA256))throw fail();
 const gateway=record.gateway;if(!gateway||!Number.isSafeInteger(gateway.pid)||gateway.pid<1||typeof gateway.processStart!=='string')throw fail();
 const expected={version:1,serviceEpoch:lease.serviceEpoch,sessionId:lease.sessionId,manifestDigest:digest,ownerSHA256:hash(recordBytes),ownerDevice:directoryIdentity.dev,ownerInode:directoryIdentity.ino,controllerSHA256,gatewayPID:gateway.pid,gatewayStart:gateway.processStart};
 const sameOwner=async()=>{const info=await lstat(directory);if(info.dev!==expected.ownerDevice||info.ino!==expected.ownerInode)throw fail();try{if(hash(await privateBytes(join(directory,'owner.json'),8192))!==expected.ownerSHA256)throw fail();}catch(error:any){if(error.code!=='ENOENT'||!journal)throw error;}};
 if(journal){for(const [key,value]of Object.entries(expected))if(journal[key]!==value)throw fail();if(journal.phase!=='stop_acknowledged'||journal.profile!==manifest.profile||typeof journal.stopped!=='boolean')throw fail();}
 else{
  // A missing process proves neither completed Stop nor release of admitted work.
  if(start(gateway.pid)!==gateway.processStart)throw fail();
  const opened=execFileSync('/usr/sbin/lsof',['-p',String(gateway.pid),'-Fn'],{encoding:'utf8',stdio:['ignore','pipe','ignore']});
  if(!opened.split('\n').includes('n'+join(directory,'gateway.log'))||!opened.split('\n').includes('n'+manifest.node))throw fail();
  const config=JSON.parse((await privateBytes(join(directory,'gateway.json'),1024*1024)).toString('utf8')),token=config.gateway?.auth?.token;
  if(typeof token!=='string'||!/^[-\w]{24,256}$/.test(token)||config.gateway.port!==manifest.gatewayPort||config.browser?.profiles?.[manifest.profile]?.cdpPort!==manifest.relayPort)throw fail();
  const response=await fetch('http://127.0.0.1:'+manifest.apiPort+'/stop?profile='+encodeURIComponent(manifest.profile),{method:'POST',headers:{Authorization:'Bearer '+token},redirect:'error',signal:AbortSignal.timeout(15000)});
  const receipt=await response.json() as any;if(!response.ok||receipt.ok!==true||receipt.profile!==manifest.profile||typeof receipt.stopped!=='boolean')throw fail();
  await validateDesktopAdmission(admission,manifest.desktopLeasePath);await sameOwner();if(start(gateway.pid)!==gateway.processStart)throw fail();
  journal={...expected,ownerRecordBytes:recordBytes.toString('utf8'),phase:'stop_acknowledged',profile:manifest.profile,stopped:receipt.stopped};await createProof(journalPath,journal);
 }
 await validateDesktopAdmission(admission,manifest.desktopLeasePath);await sameOwner();
 const live=start(gateway.pid);if(live&&live!==gateway.processStart)throw fail();if(live)process.kill(gateway.pid,'SIGTERM');
 const deadline=Date.now()+12000;while(start(gateway.pid)===gateway.processStart){if(Date.now()>=deadline)throw fail();await new Promise(r=>setTimeout(r,50));}
 for(const port of [manifest.gatewayPort,manifest.apiPort,manifest.relayPort])if(!await closed(port))throw fail();
 await validateDesktopAdmission(admission,manifest.desktopLeasePath);await sameOwner();
 const allowed=new Set(['gateway.json','gateway.json.last-good','gateway.log','owner.json']);if((await readdir(directory)).some(name=>!allowed.has(name)))throw fail();
 await createProof(proof,{version:1,...lease,release:manifest.release,manifestDigest:digest,cleanup:'confirmed',recovery:'exact_surviving_gateway',retiredAt:new Date().toISOString()}).catch(async error=>{if(error.code!=='EEXIST')throw error;const old=JSON.parse((await privateBytes(proof,4096)).toString('utf8'));if(old.cleanup!=='confirmed'||old.serviceEpoch!==lease.serviceEpoch||old.sessionId!==lease.sessionId||old.manifestDigest!==digest)throw fail();});
 for(const name of ['gateway.json','gateway.json.last-good','gateway.log'])await unlink(join(directory,name)).catch(error=>{if(error.code!=='ENOENT')throw error;});
 const socket=join(root,'control.sock');try{if(!(await lstat(socket)).isSocket())throw fail();await unlink(socket);}catch(error:any){if(error.code!=='ENOENT')throw error;}
 // The durable journal remains outside the directory so interrupted final deletion can resume.
 await unlink(join(directory,'owner.json')).catch(error=>{if(error.code!=='ENOENT')throw error;});await rmdir(directory);
}
if(process.argv[1]===fileURLToPath(import.meta.url)){
 let input=Buffer.alloc(0);process.stdin.on('data',bytes=>{input=Buffer.concat([input,bytes]);if(input.length>16384)process.exit(1);});process.stdin.once('end',()=>{void(async()=>{const {lease,admission}=JSON.parse(input.toString('utf8'));await recoverLocked(process.argv[2],process.argv[3],lease,admission);})().catch(()=>{process.exitCode=1;});});
}

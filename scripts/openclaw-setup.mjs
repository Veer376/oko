#!/usr/bin/env node
// Host setup only. Pairing credentials stay in a private file/clipboard, never MCP output.
import {readFile,writeFile,chmod,unlink} from 'node:fs/promises';
import {join} from 'node:path';
import {execFileSync,spawn} from 'node:child_process';
import {promisify} from 'node:util';
import {execFile} from 'node:child_process';
import {DesktopLease} from '../dist/desktop-lease.js';
import {OpenClawServiceClient} from '../dist/openclaw-service.js';
import {readServiceManifest,privateBytes} from '../dist/openclaw-service-owner.js';
const exec=promisify(execFile),args=process.argv.slice(2),at=args.indexOf('--descriptor');
if(at<0||!args[at+1]?.startsWith('/'))throw Error('Explicit --descriptor /absolute/path required');
const descriptor=JSON.parse((await privateBytes(args[at+1],16384)).toString('utf8'));
const {manifest}=await readServiceManifest(descriptor.manifestPath,false);
const boot=execFileSync('/usr/sbin/sysctl',['-n','kern.bootsessionuuid'],{encoding:'utf8'}).trim();
const desktop=new DesktopLease(manifest.desktopLeasePath,boot);let owner;
const service=new OpenClawServiceClient({...descriptor,root:descriptor.serviceRoot,admission:()=>({token:desktop.admissionToken(),pid:process.pid,bootSessionUUID:boot,desktopLeasePath:manifest.desktopLeasePath}),requestTimeoutMs:45000,startupTimeoutMs:45000});
let failure,cleanup='not_required',pairingPath;
try{
 owner=await desktop.acquire();
 await service.acquire({signal:AbortSignal.timeout(50000)});
 const result=await exec(manifest.node,[join(manifest.packageRoot,'openclaw.mjs'),'browser','--browser-profile',manifest.profile,'extension','pair','--json'],{env:{HOME:process.env.HOME,PATH:process.env.PATH,TMPDIR:process.env.TMPDIR,OPENCLAW_STATE_DIR:manifest.stateRoot,OPENCLAW_CONFIG_PATH:join(descriptor.serviceRoot,'owner/gateway.json'),OPENCLAW_OAUTH_DIR:join(manifest.stateRoot,'credentials'),OPENCLAW_NO_RESPAWN:'1'},timeout:30000,maxBuffer:65536});
 const value=JSON.parse(result.stdout),pairing=value.pairingString;
 if(typeof pairing!=='string'||!pairing.startsWith('ws://127.0.0.1:'+manifest.relayPort+'/extension?')||!pairing.includes('#'))throw Error('Public CLI returned unexpected pairing shape');
 const pairingFile=join(descriptor.serviceRoot,'pairing.txt');pairingPath=pairingFile;await writeFile(pairingFile,pairing,{mode:0o600});await chmod(pairingFile,0o600);
 if(args.includes('--copy-pairing'))await new Promise((resolve,reject)=>{const child=spawn('/usr/bin/pbcopy',[],{stdio:['pipe','ignore','ignore']});child.once('error',reject);child.once('exit',code=>code===0?resolve():reject(Error('Clipboard unavailable')));child.stdin.end(pairing);});
 console.log(JSON.stringify({phase:'waiting_for_extension',extensionPath:manifest.extension?.path,extensionId:manifest.extension?.id,pairingFile,clipboardCopied:args.includes('--copy-pairing'),nativeBootstrapEnabled:false,release:manifest.release}));
 if(args.includes('--hold')){
  const deadline=Date.now()+10*60*1000;
  for(;;){
   const response=await service.request('GET','/');
   if(response.status===200&&response.body?.running===true&&response.body?.cdpReady===true){console.log(JSON.stringify({phase:'extension_connected',release:manifest.release}));break;}
   if(Date.now()>=deadline)throw Error('Extension pairing window expired');
   await new Promise(resolve=>setTimeout(resolve,1000));
  }
 }
}catch(error){failure=error?.code??'setup_failed';console.log(JSON.stringify({phase:'failed',code:failure}));process.exitCode=1;}
finally{
 try{await service.close();await owner?.release();cleanup='confirmed';}catch{cleanup='unconfirmed';process.exitCode=1;}
 if(pairingPath)await unlink(pairingPath).catch(()=>{});
 console.log(JSON.stringify({phase:'setup_retired',cleanup}));
}

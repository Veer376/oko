#!/usr/bin/env node
// Opt-in signed candidate acceptance. Only the disposable fixture is mutated.
import assert from 'node:assert/strict';
import {readFile,writeFile,mkdir,cp,readdir,rename,rm} from 'node:fs/promises';
import {execFileSync} from 'node:child_process';
import {createHash,randomUUID} from 'node:crypto';
import {join,dirname,resolve} from 'node:path';
import {homedir} from 'node:os';
import {Client} from '@modelcontextprotocol/sdk/client/index.js';
import {HostTestTransport} from './lib/host-test-transport.mjs';
import {DesktopLease} from '../dist/desktop-lease.js';
import {nativeQuery} from '../dist/native-readiness.js';
import {exactIndex} from './lib/native-cohort.mjs';
if(!process.argv.includes('--run'))throw Error('--run required for disposable signed fixture input');
const root=resolve('.'),stage='/tmp/ccu-lifecycle-acceptance/installed',run=randomUUID();
const out=join(root,'research/evidence/lifecycle-repair',run),oracle=join(out,'fixture');await mkdir(oracle,{recursive:true});
const fixture=join(root,'build/Companion Native Fixture.app'),fixtureBinary=join(fixture,'Contents/MacOS/fixture');
const read=async path=>JSON.parse(await readFile(path,'utf8'));
const save=async(path,value)=>writeFile(path,JSON.stringify(value,null,2)+'\n');
const digest=async path=>createHash('sha256').update(await readFile(path)).digest('hex');
const shared=new DesktopLease(join(homedir(),'Library/Application Support/CompanionComputerUse/desktop-control.lock'));
const base=await read(join(stage,'connection.json')),helperBinary=join(base.helperApp,'Contents/MacOS/opensky-driver');
const identities={helper:await digest(helperBinary),fixture:await digest(fixtureBinary),runtime:base.release};
const rows=[],profiles=[],connections=[];let fixturePID,failure,complete=false;
const wait=ms=>new Promise(r=>setTimeout(r,ms));
async function until(predicate){for(let i=0;i<300;i++){try{const value=await predicate();if(value)return value;}catch{}await wait(30);}throw Error('Target-side observation deadline');}
async function command(action,extra={}){const id=randomUUID(),tmp=join(oracle,id+'.tmp');await save(tmp,{id,action,...extra});await rename(tmp,join(oracle,'command.json'));return until(async()=>{const v=await read(join(oracle,'state.json'));return v.lastCommand===id&&v;});}
async function profile(name,idle,absolute,selectedApps=base.selectedApps){
 const home='/tmp/ccu-life-'+randomUUID().slice(0,8);await mkdir(home,{mode:0o700});const runtime=join(home,'runtime');await cp(base.runtime,runtime,{recursive:true});
 const manifest=await read(join(runtime,'native-manifest.json'));manifest.idle_timeout=idle;manifest.expires_after=absolute;await save(join(runtime,'native-manifest.json'),manifest);
 const files={...base.files,'native-manifest.json':await digest(join(runtime,'native-manifest.json'))};
 const p={...base,runtime,files,selectedApps,home:join(home,'personal'),desktopLease:join(home,'desktop.lock'),release:createHash('sha256').update(JSON.stringify(files)).digest('hex').slice(0,20)};
 const path=join(home,'connection.json');await save(path,p);execFileSync('/bin/chmod',['600',path]);profiles.push({name,path,...p});return profiles.at(-1);
}
async function connect(p){
 const transport=new HostTestTransport([join(p.runtime,'bootstrap.py'),'--profile',p.path],{executable:'/usr/bin/python3',env:{PATH:process.env.PATH,HOME:homedir(),COMPANION_CUA_HOST_FD:'3'}});
 const client=new Client({name:'lifecycle-repair-acceptance',version:'1'});try{await client.connect(transport);}catch(error){throw new Error('MCP startup failed: '+(transport.startupIssue?.code??transport.startupCategory??'unclassified'),{cause:error});}const grant=await transport.control('begin',{turnId:randomUUID(),ttlMs:600000});
 const state={client,transport,grant,profile:p,closed:false};connections.push(state);return state;
}
async function cell(c,code){return c.client.callTool({name:'js',arguments:{code,lease:c.grant.lease,timeout_ms:15000}});}
function okay(result){assert.notEqual(result.isError,true,JSON.stringify(result.content));}
async function end(c){const receipt=await c.transport.control('end',{lease:c.grant.lease,reason:'turn_end'});assert.equal(receipt.cleanup,'confirmed');await c.client.close();await c.transport.close();c.closed=true;rows.push({scenario:'exact_connection_retirement',profile:c.profile.name,cleanup:receipt.cleanup,phase:receipt.phase});return receipt;}
const bind=`let fixture=await cua.getApp(${JSON.stringify(fixture)});let state=await fixture.getAXState({emit:false,disableDiffing:true});let field=(${exactIndex.toString()})(state,'fixture.field.B');`;
try{
 await shared.acquire();
 execFileSync('/usr/bin/codesign',['--verify','--strict',base.helperApp]);execFileSync('/usr/bin/codesign',['--verify','--strict',fixture]);
 assert.ok(!execFileSync('/bin/ps',['-axo','comm='],{encoding:'utf8'}).split('\n').map(x=>x.trim()).includes(fixtureBinary),'Existing fixture is not owned by this run');
 execFileSync('/usr/bin/open',['-n',fixture,'--args',oracle]);const initial=await until(async()=>{const v=await read(join(oracle,'state.json'));return v.windows?.length===2&&v;});fixturePID=initial.pid;await command('focus',{window:1});
 const idle=await profile('idle','5s','2m');let c=await connect(idle);let result=await cell(c,bind+'await fixture.setValue(field,"IDLE_BEFORE");');okay(result);
 let observed=await until(async()=>{const v=await read(join(oracle,'state.json'));return v.windows[1].text==='IDLE_BEFORE'&&v;});assert.equal(observed.windows[0].text,initial.windows[0].text);
 const before=await nativeQuery(join(idle.home,'driver.sock'),'metadata');await wait(5300);
 result=await cell(c,'await fixture.setValue(field,"MUST_NOT_REPLAY");');assert.equal(result.structuredContent.error.code,'native_context_reset');assert.equal(result.structuredContent.error.delivery,'not_dispatched');
 observed=await read(join(oracle,'state.json'));assert.equal(observed.windows[1].text,'IDLE_BEFORE');
 const after=await nativeQuery(join(idle.home,'driver.sock'),'metadata');assert.notEqual(after.pid,before.pid);
 result=await cell(c,'nodeRepl.write(typeof fixture);'+bind+'await fixture.setValue(field,"IDLE_AFTER");');okay(result);assert.equal(result.content[0].text,'undefined');await until(async()=> (await read(join(oracle,'state.json'))).windows[1].text==='IDLE_AFTER');
 rows.push({scenario:'persistent_idle_renewal',cellNotEvaluated:true,helperReplaced:true,bindingsReset:true,independentEffectObserved:true});await end(c);
 // A new connection renews before evaluating its first cell, without another app approval.
 await wait(5300);c=await connect(idle);result=await cell(c,bind+'await fixture.setValue(field,"NEW_CONNECTION_AFTER_IDLE");');okay(result);await until(async()=> (await read(join(oracle,'state.json'))).windows[1].text==='NEW_CONNECTION_AFTER_IDLE');rows.push({scenario:'new_connection_idle_renewal',independentEffectObserved:true});
 // Stop after independent delivery evidence. The later mutation must never execute.
 const pending=cell(c,'await fixture.getAXState({emit:false});await fixture.setValue(field,"STOP_DELIVERED");await new Promise(()=>{});await fixture.setValue(field,"REPLAY_FORBIDDEN");');
 await until(async()=> (await read(join(oracle,'state.json'))).windows[1].text==='STOP_DELIVERED');
 const stopped=await c.transport.control('end',{lease:c.grant.lease,reason:'stop'});assert.equal(stopped.cleanup,'confirmed');await pending;await wait(300);assert.equal((await read(join(oracle,'state.json'))).windows[1].text,'STOP_DELIVERED');
 c.grant=await c.transport.control('begin',{turnId:randomUUID(),ttlMs:600000});result=await cell(c,bind+'await fixture.setValue(field,"RECOVERED_AFTER_STOP");');okay(result);await until(async()=> (await read(join(oracle,'state.json'))).windows[1].text==='RECOVERED_AFTER_STOP');await end(c);rows.push({scenario:'host_stop_and_fresh_request',inputBeforeStopObserved:true,interruptedInputNotReplayed:true,cleanup:'confirmed'});
 const absolute=await profile('absolute','5s','5s');c=await connect(absolute);result=await cell(c,bind+'await fixture.setValue(field,"ABSOLUTE_BEFORE");');okay(result);await wait(5300);
 result=await cell(c,'await fixture.setValue(field,"ABSOLUTE_REPLAY_FORBIDDEN");');assert.equal(result.structuredContent.error.code,'native_context_reset');assert.equal((await read(join(oracle,'state.json'))).windows[1].text,'ABSOLUTE_BEFORE');result=await cell(c,bind+'await fixture.setValue(field,"ABSOLUTE_AFTER");');okay(result);await until(async()=> (await read(join(oracle,'state.json'))).windows[1].text==='ABSOLUTE_AFTER');await end(c);rows.push({scenario:'absolute_expiry',cellNotEvaluated:true,independentEffectObserved:true});
 // Durable Chrome native approval is exact: an unrelated disposable app
 // still refuses. No existing Chrome content is observed by this lab.
 const denied=await profile('unapproved-app','5s','2m',['com.google.Chrome']);c=await connect(denied);
 result=await cell(c,`await cua.getApp(${JSON.stringify(fixture)})`);
 assert.equal(result.isError,true);assert.equal(result.structuredContent.error.code,'app_not_approved');assert.equal(result.structuredContent.error.delivery,'not_dispatched');
 assert.equal((await read(join(oracle,'state.json'))).windows[1].text,'ABSOLUTE_AFTER');await end(c);
 rows.push({scenario:'exact_native_app_scope',savedChrome:true,unapprovedFixtureRefused:true,inputNotDispatched:true,existingChromeContentNotObserved:true});
 complete=true;
}catch(error){failure=String(error.stack??error);process.exitCode=1;}
finally{
 let cleanupConfirmed=true;
 for(const c of connections.filter(x=>!x.closed))try{await end(c);}catch(error){cleanupConfirmed=false;rows.push({scenario:'connection_cleanup',cleanup:'unconfirmed'});}
 for(const p of profiles){const socket=join(p.home,'driver.sock');try{const meta=await nativeQuery(socket,'metadata');const inventory=await nativeQuery(socket,'sessions_list');assert.equal(inventory.count,0);assert.equal(inventory.unresolved_cleanup,0);
  // CLI's expected-PID stop follows an explicit quiescent native proof.
  const proof=JSON.parse(execFileSync('/usr/bin/python3',['-c',`import json,socket; s=socket.socket(socket.AF_UNIX);s.connect(${JSON.stringify(socket)});s.sendall((json.dumps({'method':'retire_if_quiescent','args':{'expected_pid':${meta.pid}}})+'\\n').encode());print(s.makefile().readline())`],{encoding:'utf8'}));assert.equal(proof.result?.cleanup,'confirmed');
  execFileSync(helperBinary,['stop','--socket',socket,'--expected-pid',String(meta.pid)]);rows.push({scenario:p.name+'_helper_retirement',cleanup:'confirmed'});
 }catch(error){cleanupConfirmed=false;rows.push({scenario:p.name+'_helper_retirement',cleanup:'unconfirmed',error:String(error.message)});}}
 if(fixturePID)try{await save(join(out,'final-target-state.json'),await read(join(oracle,'state.json')));await command('quit');}catch(error){/* quit may terminate before mailbox publication */if(execFileSync('/bin/ps',['-axo','pid='],{encoding:'utf8'}).split('\n').some(x=>Number(x.trim())===fixturePID))cleanupConfirmed=false;}
 if(cleanupConfirmed)await shared.release();
 assert.equal(await digest(helperBinary),identities.helper);assert.equal(await digest(fixtureBinary),identities.fixture);
 await save(join(out,'report.json'),{run,identities,complete,failure,cleanupConfirmed,rows,limits:['Standalone signed helper and MCP host harness; does not establish actual Companion GUI Force Stop.','Short ordinary manifests are isolated test policy variants; production limits unchanged.','No Chrome extension or profile repair attempted.']});
 console.log(JSON.stringify({out,complete,failure,cleanupConfirmed,rows}));
}

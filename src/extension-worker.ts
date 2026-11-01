import {randomUUID} from 'node:crypto';
import {AsyncLocalStorage} from 'node:async_hooks';
import {diagnosticSpan,type DiagnosticEvent} from './diagnostics.js';
import {createRequire} from 'node:module';
import {readFile} from 'node:fs/promises';
import {execFile} from 'node:child_process';
import {promisify} from 'node:util';
import {PlaywrightBrowserProvider} from './browser-provider.js';
import {validateBrowser} from './browser-contract.js';
import {readExtensionToken} from './extension-credentials.js';
import {extensionPointerPreparation} from './extension-focus.js';
import {NoDispatchError} from './contract.js';
import type {ExtensionConfig} from './extension-provider.js';
import type {Browser} from 'playwright-core';

process.title='Companion Chrome Bridge';
const send=(message:unknown)=>{try{if(process.connected)process.send?.(message);}catch{}};
const operationTrace=new AsyncLocalStorage<(event:DiagnosticEvent)=>void>();
let diagnosticSequence=0,connected=false;const sourceInstanceID=randomUUID();
let provider:PlaywrightBrowserProvider|undefined,retired=false;
const pending=new Map<number,{controller:AbortController;done:Promise<void>}>();
const require=createRequire(import.meta.url);
function refusal(error:unknown):string{
  const message=error instanceof Error?error.message:'';
  for(const [prefix,safe] of [
    ['Borrowed tab requires','Borrowed tab requires browser.user.claimTab(id) before input'],
    ['Borrowed tabs cannot','Borrowed tabs cannot be closed by this provider'],
    ['Exact tab','Exact tab is closed, foreign or outside the granted browser scope'],
    ['Stale document','Stale document; observe the exact tab and build fresh locators'],
    ['Only http(s)','Only http(s) and about:blank URLs are supported'],
    ['Chrome is not running','Chrome is not running; no browser launched'],
  ])if(message.startsWith(prefix))return safe;
  return 'Browser request refused before dispatch';
}
async function connect(config:ExtensionConfig){
  const record=operationTrace.getStore();
  await diagnosticSpan(record,'browser_preflight',async()=>{
    const running=await promisify(execFile)('/bin/ps',['-axo','comm='],{maxBuffer:8*1024*1024});
    if(!running.stdout.split('\n').map(s=>s.trim()).includes(config.executablePath))throw new NoDispatchError('Chrome is not running; no browser launched');
  });
  await diagnosticSpan(record,'browser_credentials',async()=>{
    try{process.env.PLAYWRIGHT_MCP_EXTENSION_TOKEN=await readExtensionToken(config.tokenFile);}catch{throw new NoDispatchError('Private extension authorization unavailable; check the configured local token file');}
  });
  const core=require('playwright-core/lib/coreBundle');
  const pkg=JSON.parse(await readFile(require.resolve('playwright-core/package.json'),'utf8'));
  if(pkg.version!=='1.64.1'||typeof core.tools?.createBrowserWithInfo!=='function')throw new NoDispatchError('Pinned Playwright extension factory unavailable');
  // The factory is the same extension/CDP transport used by Playwright CLI.
  // It uses noDefaults:true, avoiding viewport, media and permission overrides.
  const result=await diagnosticSpan(record,'browser_factory',async()=>core.tools.createBrowserWithInfo(
    {extension:true,browser:{browserName:'chromium',launchOptions:{}}},
    {cwd:config.workspace,clientName:config.clientName},
    {browser:'chrome',executablePath:config.executablePath,profileDirName:config.profileDirName},
    {title:config.clientName,workspaceDir:config.workspace},
  ));
  const browser=result.browser as Browser;
  await diagnosticSpan(record,'cdp_readiness',async()=>{
    if(result.ownership!=='attached'||!browser.isConnected()||browser.contexts().length!==1){await browser.close();throw new Error('Extension ownership/context mismatch');}
    connected=true;
  });
  return {browser,context:browser.contexts()[0],preparePointerInput:extensionPointerPreparation(browser)};
}
async function retire(){
  retired=true;
  for(const entry of pending.values())entry.controller.abort();
  try{
    await provider?.revoke();await Promise.allSettled([...pending.values()].map(x=>x.done));
    // This acknowledgement proves local workflows drained and CDP disconnected,
    // not that Chrome recalled previously delivered input or page side effects.
    process.send?.({kind:'retired'},undefined,{},()=>{process.disconnect();process.exit(0);});
  }catch{process.send?.({kind:'retirement_failed'},undefined,{},()=>{process.disconnect();process.exit(1);});}
}
process.on('message',(message:any)=>{
  if(message.kind==='initialize'){
    if(provider)return;
    const config=message.config as ExtensionConfig;
    provider=new PlaywrightBrowserProvider({id:'chrome',mode:'extension',connect:()=>connect(config)});
    send({kind:'ready'});return;
  }
  if(message.kind==='retire'){void retire();return;}
  if(message.kind!=='call')return;
  if(retired||!provider){send({kind:'result',id:message.id,error:'Browser connection retired',noDispatch:true});return;}
  const controller=new AbortController();
  const done=(async()=>{
    try{
      const request=validateBrowser(message.request);
      const record=(event:DiagnosticEvent)=>send({kind:'diagnostic',id:message.id,event:{...event,sourceInstanceID,sourceTimestamp:new Date().toISOString(),sourceSequence:++diagnosticSequence}});
      const value=await diagnosticSpan(record,'browser_operation',spanId=>{
        const nested=(event:DiagnosticEvent)=>record({parentSpanId:spanId,...event});
        return operationTrace.run(nested,()=>provider!.call(request,{operationId:message.operationId,generation:message.generation,signal:controller.signal,recordDiagnostic:nested}));
      },{browserOperation:request.operation,...(request.operation==='locator'?{browserAction:request.action}:{}),connectionState:connected?'warm':'cold'});
      if(!retired)send({kind:'result',id:message.id,value});
    }catch(error){if(!retired)send({kind:'result',id:message.id,error:error instanceof NoDispatchError?refusal(error):'Browser operation failed; effects may be unknown',noDispatch:error instanceof NoDispatchError});}
    finally{pending.delete(message.id);}
  })();
  pending.set(message.id,{controller,done});
});
process.on('disconnect',()=>{if(!retired)void retire();});
process.on('uncaughtException',()=>{process.exit(1);});
process.on('unhandledRejection',()=>{process.exit(1);});

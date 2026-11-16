import { nativeDocumentation } from '../native/documentation.js';
import { MAX_IMAGE_BYTES, MAX_TEXT_ITEM_BYTES } from '../shared/resource-limits.js';
/** Installed in the evaluator realm. Only JSON strings cross the host membrane. */
export const facadeFactory = `
const pending = new Map();
const tasks = new Set();
const drainWaiters = new Set();
const RealmError = Error;
const stringify = JSON.stringify;
const send = value => { const failure=__send(stringify(value));if(failure)throw new RealmError(failure); };
let sequence=0;
let active=null;
let docsEmitted=false;
const origins=new WeakMap();
const failure=(message)=>{const e=new Error(message);origins.set(e,{kind:'facade_validation',stage:'facade'});return e;};
const limit=message=>{send({kind:'resource_limit'});throw failure(message);};
const settled = task => { tasks.delete(task);if(!tasks.size){for(const resolve of drainWaiters)resolve();drainWaiters.clear();} };
// Return the rejecting promise to the caller. Observing it for draining must not
// suppress Node's unhandled-rejection detection or classify caught errors as failures.
const track = promise => { const task=Promise.resolve(promise).then(value=>{settled(task);return value;},error=>{settled(task);throw error;});tasks.add(task);return task; };
const trackMethod = method => (...args) => {try{if(args.length>method.length)throw failure('Unexpected extra argument; check cua.rewriteDocumentation()');return track(Promise.resolve(method(...args)));}catch(error){return track(Promise.reject(error));}};
const trackedAPI = methods => Object.freeze(Object.fromEntries(Object.entries(methods).map(([name,value])=>[name,typeof value==='function'?trackMethod(value):value])));
const rpc = (method,args={}) => {
  if (!active) throw new Error('Native capability unavailable outside active execution');
  const id=++sequence;
  const promise=new Promise((resolve,reject)=>pending.set(id,{resolve,reject}));
  try { send({kind:'rpc',id,execution:active,method,args}); }
  catch(error) {pending.delete(id);throw error;}
  return promise;
};
const emit = content => {if(!active)throw new Error('Output unavailable outside active execution');send({kind:'output',execution:active,content});};
const write = value => {const encoded=typeof value==='string'?value:JSON.stringify(value);const text=encoded===undefined?String(value):encoded;if(text.length>${MAX_TEXT_ITEM_BYTES})limit('Text output exceeds limit; request a narrower observation with query or max_elements');emit({type:'text',text});};
const emitImage = async value => {
  let bytes=value instanceof Uint8Array?value:value?.bytes;
  if(typeof value==='string') {if(value.length>${4 * Math.ceil(MAX_IMAGE_BYTES / 3) + 32})limit('Image output exceeds limit');const match=/^data:(image\\/(?:png|jpeg|webp));base64,([A-Za-z0-9+/]*={0,2})$/.exec(value);if(!match)throw new Error('Expected image data URL');return emit({type:'image',mimeType:match[1],data:match[2]}); }
  if(!(bytes instanceof Uint8Array))throw new Error('Expected Uint8Array image');
  if(bytes.byteLength>${MAX_IMAGE_BYTES})limit('Image output exceeds limit');
  send({kind:'image',execution:active,bytes:Array.from(bytes)});
};
const strict = (options, allowed) => { if(options===undefined)return {};if(!options||typeof options!=='object'||Array.isArray(options))throw failure('Options must be an object');for(const key of Object.keys(options))if(!allowed.includes(key))throw failure('Unsupported option: '+key);return options; };
const optionsObject=options=>{if(options===undefined)return {};if(!options||typeof options!=='object'||Array.isArray(options))throw failure('Options must be an object');return options;};
const observationOptions=options=>{const {emit,...native}=optionsObject(options);if(emit!==undefined&&typeof emit!=='boolean')throw failure('emit must be boolean');return {emit,native};};
const discoveryOptions=options=>{const o=strict(options,['emit']);return observationOptions(o);};
// JSON omits a function or symbol property. Never turn an invalid explicit target
// into an omitted one (which would send text or keys to the current focus).
const wireTarget=t=>{if(t===undefined||typeof t==='string'||typeof t==='number')return t;if(Array.isArray(t)&&t.length===2&&Number.isFinite(t[0])&&Number.isFinite(t[1]))return [t[0],t[1]];throw failure('Invalid target; expected an observed index, token or coordinates');};
const bound=info=>{
const app=info.handle;
const observation=(tree,screenshot,options)=>rpc('get_app_state',{app,include_accessibility_tree:tree,include_screenshot:screenshot,options});
return trackedAPI({
  pid:info.pid,windowId:info.windowId,title:info.title,capabilities:Object.freeze(info.capabilities),
  async getAXState(options){const o=observationOptions(options),s=await observation(true,false,o.native);if(o.emit!==false)write(s.state);return s.state;},
  async query(selector,options){const q=strict(selector,['role','name','text','id','within']),o=discoveryOptions(options);const result=await rpc('query_elements',{app,...q});if(o.emit!==false)write(result);return result;},
  async getScreenshot(options){const o=observationOptions(options),s=await observation(false,true,o.native);if(!s.screenshotBytes)throw new Error('Screenshot unavailable'+(s.state?.degraded_reason?': '+s.state.degraded_reason:''));const b=Uint8Array.from(s.screenshotBytes);if(o.emit!==false)await emitImage(b);return b;},
  async getAXStateAndScreenshot(options){const o=observationOptions(options),s=await observation(true,true,o.native);if(o.emit!==false)write(s.state);const result={state:s.state};if(s.screenshotBytes){result.screenshot=Uint8Array.from(s.screenshotBytes);if(o.emit!==false)await emitImage(result.screenshot);}return result;},
  async click(target,options){return rpc('click',{app,target:wireTarget(target),options:optionsObject(options)});},
  async doubleClick(target){return rpc('double_click',{app,target:wireTarget(target)});},
  async pressKey(key,target,options){return rpc('press_key',{app,key,target:wireTarget(target),options:optionsObject(options)});},
  async hotkey(keys,target,options){return rpc('hotkey',{app,keys,target:wireTarget(target),options:optionsObject(options)});},
  async scroll(target,direction,amount,options){return rpc('scroll',{app,target:wireTarget(target),direction,amount,options:optionsObject(options)});},
  async selectText(target,text,options){return rpc('select_text',{app,target:wireTarget(target),text,options:optionsObject(options)});},
  async setValue(target,value){return rpc('set_value',{app,target:wireTarget(target),value});},
  async typeText(text,target,options){return rpc('type_text',{app,text,target:wireTarget(target),options:optionsObject(options)});}
});};
const cua={
  async listApps(options){const o=discoveryOptions(options);const apps=await rpc('list_apps');if(o.emit!==false)write(apps);return apps;},
  async listWindows(options){const o=discoveryOptions(options);const windows=await rpc('list_windows');if(o.emit!==false)write(windows);return windows;},
  async getApp(app){const info=await rpc('get_app',{app});return bound(info);},
  async rewriteDocumentation(){if(docsEmitted)return;docsEmitted=true;write(${JSON.stringify(nativeDocumentation)});}
};
globalThis.cua=trackedAPI(cua);
globalThis.nodeRepl=Object.freeze({write,emitImage:trackMethod(emitImage)});
globalThis.console=Object.freeze({log:(...args)=>write(args.map(v=>typeof v==='string'?v:JSON.stringify(v)).join(' ')),error:(...args)=>write(args.map(String).join(' ')),warn:(...args)=>write(args.map(String).join(' '))});
return {
  begin(id){active=id;docsEmitted=false;},
  end(){active=null;},
  async complete(value,initialFailure){
    let failure=initialFailure;
    let failureOrigin;
    try{await value;}catch(error){failure=String(error?.message??error);failureOrigin=origins.get(error);}
    while(tasks.size)await new Promise(resolve=>drainWaiters.add(resolve));
    send({kind:'ready_to_complete',...(failure?{error:failure}:{}) ,...(failureOrigin?{failureOrigin}:{})});
  },
  finish(id,failure){
    if(active!==id)return;
    // User .then continuations can start another API call after the last task
    // settles. Recheck after the host barrier before declaring the cell done.
    if(tasks.size){void this.complete(undefined,failure);return;}
    send({kind:'done',...(failure?{error:failure}:{})});active=null;
  },
  originOf(error){return error&&typeof error==='object'?origins.get(error):undefined;},
  receive(raw){const message=JSON.parse(raw),item=pending.get(message.id);if(!item)return;pending.delete(message.id);if(message.error){const error=new Error(message.error);if(message.failureOrigin)origins.set(error,message.failureOrigin);if(message.nativeResult){error.nativeResult=message.nativeResult;error.code=message.nativeResult.error?.code??message.nativeResult.refusal?.code??message.nativeResult.code;error.hint=message.nativeResult.error?.hint??message.nativeResult.hint;}item.reject(error);}else item.resolve(message.value);}
};
`;

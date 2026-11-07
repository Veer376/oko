import { MAX_AX_ELEMENTS } from '../native/contract.js';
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
const trackMethod = method => (...args) => {try{return track(Promise.resolve(method(...args)));}catch(error){return track(Promise.reject(error));}};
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
const write = value => {const encoded=typeof value==='string'?value:JSON.stringify(value);const text=encoded===undefined?String(value):encoded;if(text.length>${MAX_TEXT_ITEM_BYTES})limit('Text output exceeds limit');emit({type:'text',text});};
const emitImage = async value => {
  let bytes=value instanceof Uint8Array?value:value?.bytes;
  if(typeof value==='string') {if(value.length>${4 * Math.ceil(MAX_IMAGE_BYTES / 3) + 32})limit('Image output exceeds limit');const match=/^data:(image\\/(?:png|jpeg|webp));base64,([A-Za-z0-9+/]*={0,2})$/.exec(value);if(!match)throw new Error('Expected image data URL');return emit({type:'image',mimeType:match[1],data:match[2]}); }
  if(!(bytes instanceof Uint8Array))throw new Error('Expected Uint8Array image');
  if(bytes.byteLength>${MAX_IMAGE_BYTES})limit('Image output exceeds limit');
  send({kind:'image',execution:active,bytes:Array.from(bytes)});
};
const strict = (options, allowed) => { if(options===undefined)return {};if(!options||typeof options!=='object'||Array.isArray(options))throw failure('Options must be an object');for(const key of Object.keys(options))if(!allowed.includes(key))throw failure('Unsupported option: '+key);return options; };
const observeOptions=options=>{const o=strict(options,['emit','disableDiffing','max_elements','query']);if(o.emit!==undefined&&typeof o.emit!=='boolean')throw failure('emit must be boolean');if(o.disableDiffing!==undefined&&typeof o.disableDiffing!=='boolean')throw failure('disableDiffing must be boolean');if(o.max_elements!==undefined&&(!Number.isInteger(o.max_elements)||o.max_elements<1||o.max_elements>${MAX_AX_ELEMENTS}))throw failure('max_elements must be an integer from 1 to ${MAX_AX_ELEMENTS}');return o;};
const target=value=>typeof value==='number'?{element_index:value}:Array.isArray(value)&&value.length===2?{x:value[0],y:value[1]}:(()=>{throw failure('Target must be index or [x,y]')})();
const duration=value=>{if(!Number.isSafeInteger(value)||value<0||value>30000)throw failure('durationMs must be integer 0..30000');return value/1000;};
const observe=(app,options)=>rpc('get_app_state',{app,...(options.query===undefined?{}:{query:options.query}),...(options.max_elements===undefined?{}:{max_elements:options.max_elements}),...(options.disableDiffing===undefined?{}:{disableDiff:options.disableDiffing}),...(options.includeScreenshot===undefined?{}:{includeScreenshot:options.includeScreenshot})});
const bound=initialApp=>{
let app=initialApp;
const observation=async options=>{const s=await observe(app,options);const next=s.targetHandle??s.app??app;if(next!==app){s.text='App window changed; use the indices in this state.\\n'+s.text;app=next;}return s;};
return trackedAPI({
  async getAXState(options){const o=observeOptions(options),s=await observation({...o,includeScreenshot:false});if(o.emit!==false)write(s.text);return s.text;},
  async query(selector,options){const q=strict(selector,['role','name','text']),o=strict(options,['emit']);observeOptions(o);const result=await rpc('query_elements',{app,...q});if(o.emit!==false)write(result);return result;},
  async getScreenshot(options){const o=strict(options,['emit']);observeOptions(o);const s=await observation({includeScreenshot:true});if(!s.screenshotBytes)throw new Error('Screenshot unavailable');const b=Uint8Array.from(s.screenshotBytes);if(o.emit!==false)await emitImage(b);return b;},
  async getAXStateAndScreenshot(options){const o=observeOptions(options),s=await observation({...o,includeScreenshot:true});if(o.emit!==false)write(s.text);const result={state:s.text};if(s.screenshotBytes){result.screenshot=Uint8Array.from(s.screenshotBytes);if(o.emit!==false)await emitImage(result.screenshot);}return result;},
  async click(value,options){const o=strict(options,['mouseButton','clickCount','key','durationMs']);await rpc('click',{app,...target(value),...(o.mouseButton===undefined?{}:{mouse_button:o.mouseButton}),...(o.clickCount===undefined?{}:{click_count:o.clickCount}),...(o.key===undefined?{}:{key:o.key}),...(o.durationMs===undefined?{}:{duration:duration(o.durationMs)})});},
  async drag(from,to){const a=target(from),b=target(to);if(a.x===undefined||b.x===undefined)throw new Error('Drag requires coordinate pairs');await rpc('drag',{app,from_x:a.x,from_y:a.y,to_x:b.x,to_y:b.y});},
  async paste(text,options){const o=strict(options,['format']);await rpc('paste',{app,text,format:o.format??'text'});},
  async pressKey(key,options){const o=strict(options,['durationMs']);await rpc('press_key',{app,key,...(o.durationMs===undefined?{}:{duration:duration(o.durationMs)})});},
  async scroll(value,direction,pages){await rpc('scroll',{app,...target(value),direction,...(pages===undefined?{}:{pages})});},
  async selectText(elementIndex,text,options){const o=strict(options,['prefix','suffix','selectionType']);await rpc('select_text',{app,element_index:elementIndex,text,...(o.prefix===undefined?{}:{prefix:o.prefix}),...(o.suffix===undefined?{}:{suffix:o.suffix}),...(o.selectionType===undefined?{}:{selection_type:o.selectionType})});},
  async setValue(elementIndex,value){await rpc('set_value',{app,element_index:elementIndex,value});},
  async typeText(text){await rpc('type_text',{app,text});},
  async performSecondaryAction(elementIndex,action){await rpc('perform_secondary_action',{app,element_index:elementIndex,action});}
});};
const computer={target:'mac'};
for(const method of ${JSON.stringify(['list_apps', 'get_app_state', 'click', 'drag', 'paste', 'perform_secondary_action', 'press_key', 'scroll', 'select_text', 'set_value', 'type_text'])})computer[method]=trackMethod(args=>rpc(method,args));
const cua={computer:Object.freeze(computer),
  async listApps(options){const o=strict(options,['emit']);observeOptions(o);const apps=await rpc('list_apps');if(o.emit!==false)write(apps);return apps;},
  async listWindows(options){const o=strict(options,['emit']);observeOptions(o);const windows=await rpc('list_windows');if(o.emit!==false)write(windows);return windows;},
  async getState(options){const o=strict(options,['emit']);observeOptions(o);const state={apps:[]};try{state.apps=await rpc('list_apps');}catch(error){state.errors=[String(error.message??error)];}if(o.emit!==false)write(state);return state;},
  async getApp(app){if(typeof app!=='string'){strict(app,['pid','windowId']);if(!Number.isSafeInteger(app?.pid)||app.pid<1||!Number.isSafeInteger(app?.windowId)||app.windowId<1)throw new Error('Exact app target requires positive pid and windowId');}else if(!app.trim())throw new Error('App target must be a nonempty string');const s=await rpc('get_app_state',{app,disableDiff:true,includeScreenshot:false});write(s.text);return bound(s.targetHandle??s.app??app);},
  async rewriteDocumentation(){if(docsEmitted)return;docsEmitted=true;write(${JSON.stringify(nativeDocumentation)});}
};
// The native and official browser routes share the exact same REPL turn,
// admission owner, generation and Stop fence. Browser support is explicitly
// opt-in and fails closed when no official Playwright process is configured.
const browserAPI={
  currentTab:trackMethod(()=>rpc('browser_current_tab',{})),
  tabs:trackMethod(options=>{const o=strict(options,['action','index','url']);if(!['list','select','new'].includes(o.action))throw failure('Use tabs({action:"list"|"select"|"new"})');return rpc('browser_tabs',o);}),
  snapshot:trackMethod(()=>rpc('browser_snapshot',{})),
  navigate:trackMethod(url=>rpc('browser_navigate',{url})),
  click:trackMethod((target,element)=>rpc('browser_click',{target,...(element===undefined?{}:{element})})),
  type:trackMethod((target,text,element)=>rpc('browser_type',{target,text,...(element===undefined?{}:{element})})),
};
cua.browser=Object.freeze(browserAPI);
cua.initialize=cua.getState;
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
  receive(raw){const message=JSON.parse(raw),item=pending.get(message.id);if(!item)return;pending.delete(message.id);if(message.error){const error=new Error(message.error);if(message.failureOrigin)origins.set(error,message.failureOrigin);item.reject(error);}else item.resolve(message.value);}
};
`;

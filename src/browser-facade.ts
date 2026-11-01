import {browserDocumentation,driverBrowserDocumentation,pairedBrowserDocumentation,openclawBrowserDocumentation} from './browser-contract.js';
/** Functions and locator plans stay in the evaluator realm; only validated JSON crosses IPC. */
export const browserFacadeFactory=`
const browserRPC=(operation,args={})=>rpc('browser',{operation,...args});
const browserString=value=>{if(typeof value!=='string'||!value.trim())throw new Error('Expected nonempty string');return value;};
const browserActionResult=value=>{if(value?.status==='dialog_pending')write(value);return value;};
const openclawRPC=request=>browserRPC('openclaw',{request});
const openclawTab=data=>{
  const tab=data.id;let document=data.document;
  const input=async(action,args)=>{if(!document)throw new Error('Observe this exact tab before input');try{return await openclawRPC({action,tab,document,...args});}catch(error){document=undefined;throw error;}};
  return trackedAPI({id:tab,browserId:'chrome',
    async getState(options){const o=strict(options,['frame','emit']);observeOptions({emit:o.emit});const value=await openclawRPC({action:'snapshot',tab,...(o.frame===undefined?{}:{frame:o.frame})});document=value.document;if(o.emit!==false)write(value.state);return value.state;},
    async click(ref){return input('click',{ref:browserString(ref)});},
    async type(ref,text){return input('type',{ref:browserString(ref),text});},
    async hover(ref){return input('hover',{ref:browserString(ref)});},
    async scrollIntoView(ref){return input('scrollIntoView',{ref:browserString(ref)});},
    async drag(startRef,endRef){return input('drag',{startRef:browserString(startRef),endRef:browserString(endRef)});},
    async scroll(options){const o=strict(options,['direction','pixels','ref']);return input('scroll',o);},
    async select(ref,values){return input('select',{ref:browserString(ref),values});},
    async press(key){return input('press',{key});},
    async upload(ref,file){return input('upload',{ref:browserString(ref),file});},
    async download(ref,filename){return input('download',{ref:browserString(ref),filename});},
    async screenshot(options){const o=strict(options,['fullPage','emit']);observeOptions({emit:o.emit});const value=await input('screenshot',{fullPage:o.fullPage});if(o.emit!==false)await emitImage(value.dataURL);return value.dataURL;},
    async popups(){return browserRPC('popups',{tab});},
    async getDialogs(){return openclawRPC({action:'dialogs',tab});},
    async handleDialog(dialogId,options){const o=strict(options,['accept','promptText']);return openclawRPC({action:'dialog',tab,dialogId,...o});},
    async goto(url){try{return await browserRPC('goto',{tab,document,url});}finally{document=undefined;}},
    async back(){try{return await browserRPC('back',{tab,document});}finally{document=undefined;}},
    async forward(){try{return await browserRPC('forward',{tab,document});}finally{document=undefined;}},
    async reload(){try{return await browserRPC('reload',{tab,document});}finally{document=undefined;}},
    async close(){return browserRPC('close',{tab});}
  });
};
const openclawBrowser=descriptor=>Object.freeze({browserId:descriptor.id,capabilities:Object.freeze(descriptor.capabilities),
  tabs:trackedAPI({async list(){return browserRPC('tabs',{browser:descriptor.id});},async get(id){return bindBrowserTab(id,descriptor.id);},async current(){const data=await browserRPC('acquire',{browser:descriptor.id,selection:'current'});write(data.state);return openclawTab(data);}})
});
const driverRPC=request=>browserRPC('upstream',{request});
const driverTab=data=>{
  const tab=data.tab??data.id;let document=data.document,state=data.state;
  const observe=async(options,includeScreenshot=false)=>{const o=strict(options,['emit']);observeOptions(o);const value=await driverRPC({action:'observe',tab,includeScreenshot});document=value.document;state=value.state;if(o.emit!==false)write(state);return value;};
  const input=async(action,args)=>{if(!document)throw new Error('Observe this tab before input');try{const result=await driverRPC({action,tab,document,...args});if(action==='navigate'){document=undefined;state=undefined;}return result;}catch(error){document=undefined;state=undefined;throw error;}};
  return trackedAPI({id:tab,browserId:'chrome',
    async getState(options){return (await observe(options)).state;},
    async screenshot(){const value=await observe({emit:false},true);if(!value.screenshotBytes)throw new Error('Browser screenshot unavailable');return Uint8Array.from(value.screenshotBytes);},
    async title(){if(!state)await observe({emit:false});return state.title;},async url(){if(!state)await observe({emit:false});return state.url;},
    async click(ref){return input('click',{ref:browserString(ref)});},
    async type(ref,text,options){const o=strict(options,['replace']);return input('type',{ref:browserString(ref),text,...o});},
    async select(ref,options){const o=strict(options,['label','value']);return input('select',{ref:browserString(ref),...o});},
    async goto(url){return input('navigate',{url:browserString(url)});}
  });
};
const driverBrowser=descriptor=>Object.freeze({browserId:descriptor.id,capabilities:Object.freeze(descriptor.capabilities),
  windows:trackMethod(()=>driverRPC({action:'windows'})),
  connect:trackMethod(async options=>{const o=strict(options,['pid','windowId','title']);const value=await driverRPC({action:'bind',pid:o.pid,windowId:o.windowId});return Object.freeze({...value,getTab:trackMethod(async id=>{if(!value.tabs.some(t=>t.id===id))throw new Error('Tab does not belong to this connected window');const observed=await driverRPC({action:'observe',tab:browserString(id)});write(observed.state);return driverTab(observed);})});}),
  tabs:trackedAPI({async list(){return browserRPC('tabs',{browser:descriptor.id});},async get(id){return bindBrowserTab(id,descriptor.id);}})
});
const locatorAPI=(tab,document,steps,frame,frameDocument)=>{
  const next=step=>locatorAPI(tab,document,[...steps,step],frame,frameDocument);
  const api={};
  for(const kind of ['locator','getByRole','getByText','getByLabel','getByPlaceholder','getByTestId'])api[kind]=(value,options)=>{
    browserString(value);const o=strict(options,kind==='getByRole'?['exact','name']:['locator','getByTestId'].includes(kind)?[]:['exact']);
    return next({kind,value,...(Object.keys(o).length?{options:o}:{})});
  };
  api.first=()=>next({kind:'first'});api.last=()=>next({kind:'last'});api.nth=index=>next({kind:'nth',index});
  for(const action of ['click','fill','press','count','innerText','textContent','allTextContents','getAttribute','isVisible','isEnabled','check','uncheck','setInputFiles']){
    api[action]=trackMethod((...args)=>{
      const hasValue=['fill','press','getAttribute'].includes(action),hasFiles=action==='setInputFiles',hasArgument=hasValue||hasFiles;
      const allowed=action==='click'?['timeoutMs','button']:['timeoutMs'];
      const options=strict(args[hasArgument?1:0],allowed);
      if(args.length>(hasArgument?2:1))throw new Error('Too many locator arguments');
      return browserRPC('locator',{tab,document,...(frame===undefined?{}:{frame,frameDocument}),steps,action,...(hasValue?{value:args[0]}:{}),...(hasFiles?{files:args[0]}:{}),options}).then(browserActionResult);
    });
  }
  return Object.freeze(api);
};
const browserFrame=data=>{
  const tab=data.tab,document=data.document,frame=data.frame;let frameDocument=data.frameDocument;
  const playwright={async domSnapshot(){const value=await browserRPC('frame_snapshot',{tab,document,frame});frameDocument=value.frameDocument;return value.state;}};
  for(const kind of ['locator','getByRole','getByText','getByLabel','getByPlaceholder','getByTestId'])playwright[kind]=(...args)=>locatorAPI(tab,document,[],frame,frameDocument)[kind](...args);
  return trackedAPI({id:frame,tabId:tab,playwright:Object.freeze({...playwright,domSnapshot:trackMethod(playwright.domSnapshot)})});
};
const browserTab=data=>{
  let document=data.document;
  const tab=data.id;
  const update=value=>{if(value?.document)document=value.document;return browserActionResult(value);};
  const playwright={
    async domSnapshot(){return update(await browserRPC('snapshot',{tab})).state;}
  };
  for(const kind of ['locator','getByRole','getByText','getByLabel','getByPlaceholder','getByTestId'])playwright[kind]=(...args)=>locatorAPI(tab,document,[])[kind](...args);
  const api={id:tab,browserId:data.browserId,owned:data.owned,playwright:Object.freeze({...playwright,domSnapshot:trackMethod(playwright.domSnapshot)}),
    async title(){return browserRPC('title',{tab});},async url(){return browserRPC('url',{tab});},
    async close(){await browserRPC('close',{tab});},
    async frames(){return browserRPC('frames',{tab,document});},
    async downloads(...args){if(args.length)throw new Error('downloads() takes no arguments');return browserRPC('downloads',{tab});},
    async popups(...args){if(args.length)throw new Error('popups() takes no arguments');return browserRPC('popups',{tab});},
    async getJsDialog(){return browserRPC('dialog',{tab});},
    async handleJsDialog(id,options){const o=strict(options,['accept','promptText']);return update(await browserRPC('dialog_handle',{tab,dialog:browserString(id),...o}));},
    async frame(id){const value=await browserRPC('frame_snapshot',{tab,document,frame:browserString(id)});write(value.state);return browserFrame(value);},
    async screenshot(options){const o=strict(options,['fullPage']);const value=await browserRPC('screenshot',{tab,document,...o});return Uint8Array.from(value.bytes);}
  };
  for(const operation of ['goto','back','forward','reload'])api[operation]=async(...args)=>{
    if(args.length>(operation==='goto'?1:0))throw new Error('Unexpected navigation arguments');
    return update(await browserRPC(operation,{tab,document,...(operation==='goto'?{url:args[0]}:{})}));
  };
  return trackedAPI(api);
};
const bindBrowserTab=async(id,browser,claim=false)=>{
  const data=await browserRPC(claim?'claim':'bind',{tab:browserString(id)});
  if(browser!==undefined&&browser!==data.browserId)throw new Error('Tab belongs to another browser');
  write(data.state);return data.api==='driver'?driverTab(data):data.api==='openclaw'?openclawTab(data):browserTab(data);
};
const newBrowserTab=async(browser,url)=>{const data=await browserRPC('new',{browser:browserString(browser),...(url===undefined?{}:{url})});write(data.state);return data.api==='openclaw'?openclawTab(data):browserTab(data);};
const browserAPI={
  async listBrowsers(options){const o=strict(options,['emit']);observeOptions(o);const browsers=await browserRPC('list');if(o.emit!==false)write(browsers);return browsers;},
  async getBrowser(options){const o=strict(options,['id']);const descriptor=await browserRPC('select',{id:browserString(o.id)});if(descriptor.capabilities?.api==='openclaw'){write(${JSON.stringify(openclawBrowserDocumentation)});return openclawBrowser(descriptor);}if(descriptor.capabilities?.api==='driver'){write(${JSON.stringify(driverBrowserDocumentation)});return driverBrowser(descriptor);}write(descriptor.capabilities?.inventoryScope==='paired-profile'?${JSON.stringify(pairedBrowserDocumentation)}:${JSON.stringify(browserDocumentation)});const browser=descriptor.id;return Object.freeze({browserId:browser,capabilities:Object.freeze(descriptor.capabilities),user:trackedAPI({async openTabs(){return browserRPC('tabs',{browser});},async claimTab(value){const id=typeof value==='string'?value:value?.id;return bindBrowserTab(id,browser,true);}}),tabs:trackedAPI({
    async current(){const data=await browserRPC('acquire',{browser,selection:'current'});write(data.state);return browserTab(data);},async list(){return browserRPC('tabs',{browser});},async get(id){return bindBrowserTab(id,browser);},async new(...args){if(args.length)throw new Error('tabs.new() takes no arguments');return newBrowserTab(browser);}
  })});},
  async getTab(id,options){const o=strict(options,['browser']);return bindBrowserTab(id,o.browser);},
  async createBrowserTab(browser,url,options){strict(options,[]);return newBrowserTab(browser,url);}
};
`;

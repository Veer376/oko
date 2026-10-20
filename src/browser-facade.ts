import {browserDocumentation} from './browser-contract.js';
/** Functions and locator plans stay in the evaluator realm; only validated JSON crosses IPC. */
export const browserFacadeFactory=`
const browserRPC=(operation,args={})=>rpc('browser',{operation,...args});
const browserString=value=>{if(typeof value!=='string'||!value.trim())throw new Error('Expected nonempty string');return value;};
const locatorAPI=(tab,document,steps)=>{
  const next=step=>locatorAPI(tab,document,[...steps,step]);
  const api={};
  for(const kind of ['locator','getByRole','getByText','getByLabel','getByPlaceholder','getByTestId'])api[kind]=(value,options)=>{
    browserString(value);const o=strict(options,kind==='getByRole'?['exact','name']:['locator','getByTestId'].includes(kind)?[]:['exact']);
    return next({kind,value,...(Object.keys(o).length?{options:o}:{})});
  };
  api.first=()=>next({kind:'first'});api.last=()=>next({kind:'last'});api.nth=index=>next({kind:'nth',index});
  for(const action of ['click','fill','press','count','innerText','textContent','allTextContents','getAttribute','isVisible','isEnabled','check','uncheck']){
    api[action]=trackMethod((...args)=>{
      const hasValue=['fill','press','getAttribute'].includes(action);
      const allowed=action==='click'?['timeoutMs','button']:['timeoutMs'];
      const options=strict(args[hasValue?1:0],allowed);
      if(args.length>(hasValue?2:1))throw new Error('Too many locator arguments');
      return browserRPC('locator',{tab,document,steps,action,...(hasValue?{value:args[0]}:{}),options});
    });
  }
  return Object.freeze(api);
};
const browserTab=data=>{
  let document=data.document;
  const tab=data.id;
  const update=value=>{document=value.document;return value;};
  const playwright={
    async domSnapshot(){return update(await browserRPC('snapshot',{tab})).state;}
  };
  for(const kind of ['locator','getByRole','getByText','getByLabel','getByPlaceholder','getByTestId'])playwright[kind]=(...args)=>locatorAPI(tab,document,[])[kind](...args);
  const api={id:tab,browserId:data.browserId,owned:data.owned,playwright:Object.freeze({...playwright,domSnapshot:trackMethod(playwright.domSnapshot)}),
    async title(){return browserRPC('title',{tab});},async url(){return browserRPC('url',{tab});},
    async close(){await browserRPC('close',{tab});},
    async screenshot(options){const o=strict(options,['fullPage']);const value=await browserRPC('screenshot',{tab,document,...o});return Uint8Array.from(value.bytes);}
  };
  for(const operation of ['goto','back','forward','reload'])api[operation]=async(...args)=>{
    if(args.length>(operation==='goto'?1:0))throw new Error('Unexpected navigation arguments');
    update(await browserRPC(operation,{tab,document,...(operation==='goto'?{url:args[0]}:{})}));
  };
  return trackedAPI(api);
};
const bindBrowserTab=async(id,browser,claim=false)=>{
  const data=await browserRPC(claim?'claim':'bind',{tab:browserString(id)});
  if(browser!==undefined&&browser!==data.browserId)throw new Error('Tab belongs to another browser');
  write(data.state);return browserTab(data);
};
const newBrowserTab=async(browser,url)=>{const data=await browserRPC('new',{browser:browserString(browser),...(url===undefined?{}:{url})});write(data.state);return browserTab(data);};
const browserAPI={
  async listBrowsers(options){const o=strict(options,['emit']);observeOptions(o);const browsers=await browserRPC('list');if(o.emit!==false)write(browsers);return browsers;},
  async getBrowser(options){const o=strict(options,['id']);const descriptor=await browserRPC('select',{id:browserString(o.id)});write(${JSON.stringify(browserDocumentation)});const browser=descriptor.id;return Object.freeze({browserId:browser,capabilities:Object.freeze(descriptor.capabilities),user:trackedAPI({async openTabs(){return browserRPC('tabs',{browser});},async claimTab(value){const id=typeof value==='string'?value:value?.id;return bindBrowserTab(id,browser,true);}}),tabs:trackedAPI({
    async list(){return browserRPC('tabs',{browser});},async get(id){return bindBrowserTab(id,browser);},async new(...args){if(args.length)throw new Error('tabs.new() takes no arguments');return newBrowserTab(browser);}
  })});},
  async getTab(id,options){const o=strict(options,['browser']);return bindBrowserTab(id,o.browser);},
  async createBrowserTab(browser,url,options){strict(options,[]);return newBrowserTab(browser,url);}
};
`;

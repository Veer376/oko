import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
const source=await readFile(new URL('../browser-extension/popup.js',import.meta.url),'utf8');
const AsyncFunction=Object.getPrototypeOf(async function(){}).constructor;
async function popup({declared=true,request=async()=>false,reload=()=>{}}={}){
 const elements=new Map(),handlers=new Map();const document={getElementById(id){if(!elements.has(id))elements.set(id,{textContent:'',addEventListener(event,handler){handlers.set(id+':'+event,handler);}});return elements.get(id);}};
 let calls=0;const chrome={runtime:{sendMessage:async()=>({status:'paired'}),getManifest:()=>({optional_permissions:declared?['webNavigation']:[]}),reload},permissions:{request:(...args)=>{calls++;return request(...args);}}};
 await new AsyncFunction('chrome','document',source)(chrome,document);
 return{elements,handlers,get calls(){return calls;},async click(){handlers.get('popups:click')();await new Promise(r=>setImmediate(r));return elements.get('status').textContent;}};
}
test('stale Chrome manifest gives reload guidance without requesting undeclared permission',async()=>{const p=await popup({declared:false});assert.match(await p.click(),/old manifest/);assert.equal(p.calls,0);});
test('Chrome permission rejection retains exact bounded error instead of ambiguous unavailable',async()=>{const p=await popup({request:async()=>{throw Error('Only permissions specified in the manifest may be requested.');}});assert.match(await p.click(),/Chrome rejected popup tracking: Only permissions specified/);assert.equal(p.calls,1);});
test('permission denial and a successful grant are distinct; only grant reloads',async()=>{let reloads=0;const denied=await popup({request:async()=>false,reload:()=>reloads++});assert.equal(await denied.click(),'Popup tracking was not enabled.');assert.equal(reloads,0);const granted=await popup({request:async()=>true,reload:()=>reloads++});assert.match(await granted.click(),/enabled/);assert.equal(reloads,1);});
test('reload failure after grant never reports the permission request failed',async()=>{const p=await popup({request:async()=>true,reload:()=>{throw Error('Context unavailable');}});assert.match(await p.click(),/Permission granted; reload/);});

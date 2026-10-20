import {z} from 'zod';
import type {DispatchContext} from './contract.js';

const id=z.string().min(1).max(256);
const timeoutMs=z.number().int().min(1).max(30000).optional();
const matchOptions=z.object({exact:z.boolean().optional(),name:z.string().max(4096).optional()}).strict();
export const locatorStep=z.discriminatedUnion('kind',[
  z.object({kind:z.enum(['locator','getByText','getByLabel','getByPlaceholder','getByRole','getByTestId']),value:z.string().min(1).max(4096),options:matchOptions.optional()}).strict(),
  z.object({kind:z.enum(['first','last'])}).strict(),
  z.object({kind:z.literal('nth'),index:z.number().int().min(0).max(10000)}).strict(),
]);
const page={tab:id};
const document={...page,document:id};
const browserRequest=z.discriminatedUnion('operation',[
  z.object({operation:z.literal('list')}).strict(),
  z.object({operation:z.literal('select'),id}).strict(),
  z.object({operation:z.literal('tabs'),browser:id}).strict(),
  z.object({operation:z.literal('new'),browser:id,url:z.string().max(16384).optional()}).strict(),
  z.object({operation:z.enum(['bind','claim']),...page}).strict(),
  z.object({operation:z.literal('snapshot'),...page}).strict(),
  z.object({operation:z.literal('screenshot'),...document,fullPage:z.boolean().optional()}).strict(),
  z.object({operation:z.enum(['url','title','close']),...page}).strict(),
  z.object({operation:z.enum(['goto','back','forward','reload']),...document,url:z.string().max(16384).optional()}).strict(),
  z.object({operation:z.literal('locator'),...document,steps:z.array(locatorStep).min(1).max(24),action:z.enum(['click','fill','press','count','innerText','textContent','allTextContents','getAttribute','isVisible','isEnabled','check','uncheck']),value:z.string().max(65536).optional(),options:z.object({timeoutMs,button:z.enum(['left','middle','right']).optional()}).strict().optional()}).strict(),
]);
export type BrowserRequest=z.infer<typeof browserRequest>;
export type LocatorStep=z.infer<typeof locatorStep>;
export interface BrowserCallRecord {operation:BrowserRequest['operation'];outcome:'completed'|'refused'|'unknown';elapsedMs:number}
export interface BrowserProvider {
  call(request:BrowserRequest,context:DispatchContext):Promise<unknown>;
  revoke():Promise<void>;
  close():Promise<void>;
}
export function validateBrowser(args:unknown):BrowserRequest {
  const request=browserRequest.parse(args);
  if(request.operation==='locator') {
    if(['fill','press','getAttribute'].includes(request.action)!==(request.value!==undefined))throw new Error('Locator value required only for fill, press and getAttribute');
    if(request.options?.button!==undefined&&request.action!=='click')throw new Error('button is only available for click');
    // A generic selector must not tunnel into an iframe while frame identity
    // is unavailable. Support CSS only; Playwright engine chains stay closed.
    for(const step of request.steps)if(step.kind==='locator'&&('value' in step)){
      if(step.value.includes('>>')||/^[a-zA-Z_][a-zA-Z0-9_-]*=/.test(step.value)||step.value.startsWith('//'))throw new Error('Only CSS selectors without engine/frame chains are currently supported');
    }
    for(const step of request.steps)if('options' in step&&step.options){
      if(step.kind==='locator'||step.kind==='getByTestId')throw new Error('This locator method accepts no options');
      if(step.kind!=='getByRole'&&step.options.name!==undefined)throw new Error('name is only available for getByRole');
    }
  }
  if(['goto','back','forward','reload'].includes(request.operation)) {
    const navigation=request as Extract<BrowserRequest,{operation:'goto'|'back'|'forward'|'reload'}>;
    if((navigation.operation==='goto')!==(navigation.url!==undefined))throw new Error('URL required only for goto');
  }
  return request;
}
export const browserDocumentation='Browser API (experimental, configured providers only): cua.listBrowsers(), cua.getBrowser({id}), cua.getTab(id,{browser}), cua.createBrowserTab(id,url). browser.tabs.list/get/new; tab.playwright.domSnapshot(), getByRole/getByText/getByLabel/getByPlaceholder/getByTestId/locator; locators first/last/nth, click/fill/press/count/innerText/textContent/allTextContents/getAttribute/isVisible/isEnabled/check/uncheck. tab.goto/back/forward/reload/title/url/close/screenshot. The configured provider is either chromium-isolated or chrome (authorized Playwright extension in running Chrome). Inventory covers only extension-granted tabs, not every profile tab. browser.user.openTabs()/claimTab(id) explicitly select borrowed tabs; claiming records client intent, not a separate human approval. Borrowed tabs cannot be closed. Chrome pointer actions temporarily emulate page visibility/focus through an exact-tab lease, then restore it; they do not select the Chrome tab. domSnapshot currently returns a labelled ARIA representation of the main document; expanded iframe content is unavailable. Old locators refuse after main-document navigation; observe and build a fresh locator. Selector engine/frame chains, RegExp matchers, frame locators, evaluate, dialogs, clipboard, native browser AX and coordinate input are unavailable. Reset closes an isolated browser or detaches the Chrome connection, preserving physical Chrome tabs and invalidating handles; already-dispatched effects may be unknown. Completion does not independently prove a page effect.';

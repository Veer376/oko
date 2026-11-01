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
const uploadFile=z.object({name:z.string().min(1).max(255),mimeType:z.string().min(1).max(255),bytes:z.array(z.number().int().min(0).max(255)).max(1048576)}).strict();
const page={tab:id};
const document={...page,document:id};
const upstreamAction=z.discriminatedUnion('action',[
  z.object({action:z.literal('windows')}).strict(),
  z.object({action:z.literal('bind'),pid:z.number().int().positive().safe(),windowId:z.number().int().positive().safe()}).strict(),
  z.object({action:z.literal('observe'),...page,includeScreenshot:z.boolean().optional()}).strict(),
  z.object({action:z.literal('click'),...document,ref:id}).strict(),
  z.object({action:z.literal('type'),...document,ref:id,text:z.string().max(65536),replace:z.boolean().optional()}).strict(),
  z.object({action:z.literal('select'),...document,ref:id,label:z.string().max(4096).optional(),value:z.string().max(4096).optional()}).strict(),
  z.object({action:z.literal('navigate'),...document,url:z.string().max(16384)}).strict(),
]);
const serviceRequest=z.discriminatedUnion('action',[
  z.object({action:z.literal('snapshot'),tab:id,frame:z.string().min(1).max(4096).optional()}).strict(),
  z.object({action:z.literal('click'),tab:id,document:id,ref:id}).strict(),
  z.object({action:z.literal('type'),tab:id,document:id,ref:id,text:z.string().max(65536)}).strict(),
  z.object({action:z.enum(['hover','scrollIntoView']),tab:id,document:id,ref:id}).strict(),
  z.object({action:z.literal('drag'),tab:id,document:id,startRef:id,endRef:id}).strict(),
  z.object({action:z.literal('scroll'),tab:id,document:id,ref:id.optional(),direction:z.enum(['up','down','left','right']),pixels:z.number().int().min(1).max(10000)}).strict(),

  z.object({action:z.literal('select'),tab:id,document:id,ref:id,values:z.array(z.string().max(4096)).min(1).max(32)}).strict(),
  z.object({action:z.literal('press'),tab:id,document:id,key:z.string().min(1).max(128)}).strict(),
  z.object({action:z.literal('screenshot'),tab:id,document:id,fullPage:z.boolean().optional()}).strict(),
  z.object({action:z.literal('dialogs'),tab:id}).strict(),
  z.object({action:z.literal('dialog'),tab:id,dialogId:id,accept:z.boolean(),promptText:z.string().max(65536).optional()}).strict(),
  z.object({action:z.literal('download'),tab:id,document:id,ref:id,filename:z.string().min(1).max(255)}).strict(),
  z.object({action:z.literal('upload'),tab:id,document:id,ref:id,file:uploadFile}).strict(),
]);
const browserRequest=z.discriminatedUnion('operation',[
  z.object({operation:z.literal('openclaw'),request:serviceRequest}).strict(),
  z.object({operation:z.literal('upstream'),request:upstreamAction}).strict(),
  z.object({operation:z.literal('acquire'),browser:id,selection:id}).strict(),
  z.object({operation:z.literal('list')}).strict(),
  z.object({operation:z.literal('select'),id}).strict(),
  z.object({operation:z.literal('tabs'),browser:id}).strict(),
  z.object({operation:z.literal('new'),browser:id,url:z.string().max(16384).optional()}).strict(),
  z.object({operation:z.enum(['bind','claim']),...page}).strict(),
  z.object({operation:z.literal('snapshot'),...page}).strict(),
  z.object({operation:z.literal('frames'),...document}).strict(),
  z.object({operation:z.literal('frame_snapshot'),...document,frame:id}).strict(),
  z.object({operation:z.literal('dialog'),...page}).strict(),
  z.object({operation:z.literal('downloads'),...page}).strict(),
  z.object({operation:z.literal('popups'),...page}).strict(),
  z.object({operation:z.literal('dialog_handle'),...page,dialog:id,accept:z.boolean(),promptText:z.string().max(65536).optional()}).strict(),
  z.object({operation:z.literal('screenshot'),...document,fullPage:z.boolean().optional()}).strict(),
  z.object({operation:z.enum(['url','title','close']),...page}).strict(),
  z.object({operation:z.enum(['goto','back','forward','reload']),...document,url:z.string().max(16384).optional()}).strict(),
  z.object({operation:z.literal('locator'),...document,frame:id.optional(),frameDocument:id.optional(),steps:z.array(locatorStep).min(1).max(24),action:z.enum(['click','fill','press','count','innerText','textContent','allTextContents','getAttribute','isVisible','isEnabled','check','uncheck','setInputFiles']),files:z.array(uploadFile).max(16).optional(),value:z.string().max(65536).optional(),options:z.object({timeoutMs,button:z.enum(['left','middle','right']).optional()}).strict().optional()}).strict(),
]);
export type BrowserRequest=z.infer<typeof browserRequest>;
export const driverBrowserDocumentation='CuaDriver browser API (experimental; explicitly configured upstream mode): const browser=await cua.getBrowser({id:"chrome"}); await browser.windows() enumerates native Chrome windows without page attachment. await browser.connect({pid,windowId}) explicitly binds an existing window and returns its tabs and getTab(id). Driver authorization, macOS App Data access and Chrome consent must already permit attachment; a refusal does not grant them. browser.tabs.list() lists attached windows only and refuses before any window is connected. A tab has getState({emit?}), screenshot(), title(), url(), click(ref), type(ref,text,{replace?}), select(ref,{label|value}), goto(url). getState returns semantic DOM state with opaque ref aliases; use refs from the current tab observation. Navigation and uncertain effects require a new observation. Driver refs are distinct from Playwright locators. No tab creation, current-tab inference, frame navigation, dialogs, files, downloads, history navigation or closure is implemented in this adapter yet. Attachment does not select a tab or authorize a new profile. Stop/reset invalidates bindings and retires the shared native/browser Driver session; admitted native effects may still finish before acknowledgement.';
export type LocatorStep=z.infer<typeof locatorStep>;
export interface BrowserCallRecord {operation:BrowserRequest['operation'];action?:Extract<BrowserRequest,{operation:'locator'}>['action']|Extract<BrowserRequest,{operation:'upstream'|'openclaw'}>['request']['action'];outcome:'completed'|'refused'|'unknown';elapsedMs:number}
export interface BrowserProvider {
  call(request:BrowserRequest,context:DispatchContext):Promise<unknown>;
  revoke():Promise<void>;
  close():Promise<void>;
}
export function validateBrowser(args:unknown):BrowserRequest {
  const request=browserRequest.parse(args);
  if(request.operation==='upstream'&&request.request.action==='select'&&((request.request.label===undefined)===(request.request.value===undefined)))throw new Error('Select requires exactly one label or value');
  if(request.operation==='locator') {
    if((request.action==='setInputFiles')!==(request.files!==undefined))throw new Error('Files are required only for setInputFiles');
    if(request.files){
      if(request.files.reduce((total,file)=>total+file.bytes.length,0)>1048576)throw new Error('Upload buffers exceed 1 MiB aggregate');
      for(const file of request.files){
        if(file.name==='.'||file.name==='..'||/[\\/\u0000-\u001f\u007f]/.test(file.name))throw new Error('Upload name must be a basename without control characters');
        if(/[\u0000-\u001f\u007f]/.test(file.mimeType))throw new Error('Upload MIME type cannot contain control characters');
      }
    }
    if((request.frame===undefined)!==(request.frameDocument===undefined))throw new Error('Frame identity and frame document must be supplied together');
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
export const browserDocumentation='Browser API (experimental, configured providers only): cua.listBrowsers(), cua.getBrowser({id}), cua.getTab(id,{browser}), cua.createBrowserTab(id,url). browser.tabs.list/get/new; tab.playwright.domSnapshot(), getByRole/getByText/getByLabel/getByPlaceholder/getByTestId/locator; locators first/last/nth, click/fill/press/count/innerText/textContent/allTextContents/getAttribute/isVisible/isEnabled/check/uncheck. tab.goto/back/forward/reload/title/url/close/screenshot. The configured provider is either chromium-isolated or chrome (authorized Playwright extension in running Chrome). For Chrome webpage controls use these DOM locators; native AX and AppleScript JavaScript are separate paths and are not required by this bridge. Inventory covers only extension-granted tabs, not every profile tab. An empty browser.user.openTabs() means this connection has no granted tabs; it does not mean Chrome has no tabs. Ask the user to grant the intended existing tab through the Playwright extension connection UI/tab group, or create a new tab when the task permits. browser.user.openTabs()/claimTab(id) explicitly select borrowed tabs; claiming records client intent, not a separate human approval. Borrowed tabs cannot be closed. Chrome pointer actions temporarily emulate page visibility/focus through an exact-tab lease, then restore it; they do not select the Chrome tab. domSnapshot returns a labelled ARIA representation of the main document. tab.frames() lists exact frame IDs; await tab.frame(id) observes that exact frame and returns its own playwright locators/domSnapshot. Main navigation invalidates all frame views; child navigation/detachment invalidates that frame and descendants. Frame IDs are scoped to the bound tab; URLs and names are metadata only. Old locators refuse after main-document navigation; observe and build a fresh locator. Selector engine/frame chains, RegExp matchers, arbitrary frame selectors, evaluate, clipboard, native browser AX and coordinate input are unavailable. Reset closes an isolated browser or detaches the Chrome connection, preserving physical Chrome tabs and invalidating handles; already-dispatched effects may be unknown. tab.getJsDialog()/handleJsDialog(id,{accept,promptText?}) expose exact pending JavaScript dialogs. Dialog-producing actions return and emit dialog_pending; resolve it before further input. Locator timeoutMs counts active input time, paused for the exact open dialog, with a finite 30000 ms absolute ceiling. Failed/uncertain input expires observation tokens; take a fresh exact-tab snapshot before more input. locator.setInputFiles([{name,mimeType,bytes}]) accepts explicit buffers only (16 files, 1 MiB aggregate), never host paths. Download monitoring is available only when the selected provider advertises it; other providers explicitly refuse tab.downloads(). Completion does not independently prove a page effect.';

export const pairedBrowserDocumentation='Paired Chrome browser API: const browser=await cua.getBrowser({id:"chrome"}); const tab=await browser.tabs.current() acquires the exact selected ordinary web tab and emits its fresh main-document ARIA state. Current is resolved when acquisition executes, using the focused or last-focused normal-profile Chrome window or web popup; selection metadata names that source. Returned targets remain pinned after later tab switches. browser.tabs.list() and browser.user.openTabs() discover ordinary tabs in the paired profile without attaching, regrouping or creating pages. browser.tabs.get(id), cua.getTab(id,{browser:"chrome"}) or browser.user.claimTab(id) acquire an exact inventory ID. IDs are scoped to this connection and browser epoch, never URLs/titles. Use tab.playwright.domSnapshot() and role/text/label/CSS locators for page content. Supported locator methods/actions and navigation/screenshot match the existing Playwright facade. Explicit cua.createBrowserTab("chrome",url) creates a background owned tab; reset/disconnect preserves physical tabs. Explicit close is currently limited to tabs created by this controller. Missing targets or unavailable authorization do not create replacement pages. Main-document navigation invalidates locators; take a new snapshot and rebuild them. tab.frames() lists exact frames; await tab.frame(id) emits that frame’s ARIA state and exposes frame.playwright locators/domSnapshot. Frame locators pin both main and frame document generations. tab.getJsDialog() inspects the exact pending JavaScript dialog; await tab.handleJsDialog(id,{accept,promptText?}) resolves it and waits for the original input or returns the next chained dialog. A dialog-producing action emits and returns {status:"dialog_pending",dialog}; unrelated input is fenced until the dialog and its original action settle. Locator timeoutMs is an active-time budget paused while the exact dialog is open; every action also has a finite 30000 ms absolute ceiling, reported in dialog_pending.action.deadline. A timeout/cancel cannot retract admitted input; failed/uncertain input invalidates old main/frame observation tokens and requires a fresh exact-tab snapshot before further input or tab creation. Normal execution never silently dismisses dialogs. Exact dialogclosed events clear dialogs handled outside this session; a still-running input stays fenced, and a failed original action is reported before new input. locator.setInputFiles([{name,mimeType,bytes}]) uploads explicit byte buffers only (16 files, 1 MiB aggregate); names must be basenames. Host paths and arbitrary file reads are unavailable. tab.downloads() returns exact-tab download records with opaque IDs and completeness flags. Monitoring covers observed protocol events only, not historical downloads; overflow, malformed events and progress without an observed start make completeness false. Locations stay browser-managed and pathUnavailable is true: saved-file access, download cancellation, URL matching and download-setting overrides are unavailable. Stop/reset invalidates monitoring records and handles; a browser download already started may continue. With optional popup tracking enabled, tab.popups() discovers eligible tabs opened from this exact source tab since popup tracking was enabled using Chrome navigation-target events; historical relationships before listener startup are unavailable. Each result reports its observation scope and provenance. Conditional CDP metadata discovery can be unavailable in Chrome’s extension transport; the returned opaque IDs can be acquired through browser.tabs.get(id). Chrome tab-strip opener IDs are not used as this relationship. This relationship does not prove the agent caused creation and never grants closure ownership. Explicit borrowed-tab closure remains unavailable. Stop fences protocol dispatch, disconnects this Playwright session and drains/restores/detaches only owned debugger targets; uncertain effects are not replayed. Pairing/native-host discovery may remain available between turns, but Playwright sessions and JS bindings currently retire at turn end.';

export const openclawBrowserDocumentation='OpenClaw ref API: browser.tabs.list()/get(id), browser.tabs.current(), cua.createBrowserTab("chrome",url). current() requires a managed release advertising currentTab; it observes the last-focused eligible window and pins its exact selected target. tab.getState({frame?,emit?}) returns a snapshot and refs. References belong to the latest explicit snapshot; old local snapshot inputs refuse. Main snapshots may include embedded-frame refs; getState({frame:"iframe selector"}) explicitly observes a selected frame. Frame input has exploratory live evidence; full release qualification remains pending. tab.screenshot({fullPage?,emit?}) returns an image data URL and emits it by default. tab.click(ref), type(ref,text), select(ref,values), press(key), hover(ref), scrollIntoView(ref), scroll({direction,pixels,ref?}), goto(url), back(), forward(), reload(), popups(), getDialogs(), handleDialog(id,{accept,promptText?}), upload(ref,{name,mimeType,bytes}), download(ref,filename), close(). popups() returns {tracking,popups}; tracking explicitly reports whether optional navigation-target observation is available, complete, and since which epoch. Relationships observed before tracking started are unavailable. This does not grant closure ownership or prove the agent caused creation. Navigation attempts invalidate refs, including a history-boundary no-op; call getState before further input. drag(startRef,endRef) is temporarily unavailable and refuses before input because interrupted pointer release cannot yet be confirmed. There is no tab.playwright facade. getDialogs returns browserState.dialogs.pending; use its exact dialog ID. Uploads accept one explicit buffer at most 1 MiB. download(ref,filename) refuses before clicking because saved artifact access is unavailable through the extension transport. An ordinary explicit click may still trigger a browser-managed download; this API does not claim its completion or saved bytes. Never replay uncertain input. The managed backend allows exact acquired-tab close when the user explicitly requests closure; direct lab mode protects borrowed tabs. Reset retires the exact controller session and clears bindings. Managed services retain uncertain cleanup fences and never allow an old idle client to stop a newer owner. Direct client-only mode cannot acknowledge interrupted remote mutations. Unsupported and unqualified capabilities refuse or report uncertainty; native CuaDriver is unchanged.';

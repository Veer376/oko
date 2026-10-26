(function(){
 "use strict";
 const el=id=>document.getElementById(id);
 const all=s=>Array.from(document.querySelectorAll(s));
 const sectionNames={map:"SYSTEM MAP",flow:"REQUEST LIFECYCLE",mcp:"MCP & SETUP",ax:"ACCESSIBILITY LAB",windows:"WINDOW GEOMETRY",coordinates:"COORDINATE LAB",browser:"BROWSER / PLAYWRIGHT",permissions:"PERMISSIONS & STOP",source:"SOURCES & TERMS"};
 function selectPage(name){
  if(!sectionNames[name])return;
  all(".page").forEach(x=>x.classList.toggle("active",x.id===name));
  all("[data-page]").forEach(x=>{x.classList.toggle("active",x.dataset.page===name);x.setAttribute("aria-current",x.dataset.page===name?"page":"false");});
  el("breadcrumb").textContent=sectionNames[name];
  if(location.hash!=="#"+name)history.replaceState(null,"","#"+name);
  window.scrollTo(0,0);
  if(name==="coordinates")requestAnimationFrame(()=>moveCoord(sampleX,sampleY));
 }
 all("[data-page]").forEach(b=>b.addEventListener("click",()=>selectPage(b.dataset.page)));
 all("[data-jump]").forEach(b=>b.addEventListener("click",()=>selectPage(b.dataset.jump)));
 if(sectionNames[location.hash.slice(1)])selectPage(location.hash.slice(1));
 window.addEventListener("hashchange",()=>{if(sectionNames[location.hash.slice(1)])selectPage(location.hash.slice(1));});
 
 const nodes={
  voice:["Mac Voice Companion","Swift UI + speech","The Swift AppCoordinator and CodexAgentCoordinator accept user content and own the conversation. Independent screen-context capture does not grant computer control.","Sources/Agent/CodexAppServer.swift","control"],
  codex:["Codex App Server","Model + tool choice","The private Codex App Server receives dynamicTools from the Swift host. The model chooses requests and returns tool calls; it does not possess an AX or Chrome session directly.","Sources/Agent/CodexClient.swift","control"],
  bridge:["ComputerUseBridge","Capability + Stop","A Swift actor registers companion_js and companion_js_reset, verifies captured run/thread/turn identity and injects a host-issued capability. It also owns retirement.","Sources/ComputerControl/ComputerUseBridge.swift","control"],
  transport:["ComputerUseTransport","MCP + FD 3","Starts installed bootstrap with Python. MCP requests/results use stdio. The independent inherited duplex FD 3 carries trusted host begin/retire authority.","Sources/ComputerControl/ComputerUseTransport.swift","control"],
  bootstrap:["Installed bootstrap","Signed policy preflight","Validates the installed immutable release, helper signature/hash, saved app policy, TCC state, expiry and ownership. Unlike the development checkout it is installed under Application Support.","../companion-computer-use/scripts/bootstrap.py","control"],
  server:["JavaScript MCP server","Persistent execution cell","Server identity companion-computer-use. Owns a persistent evaluator, bound RPC capabilities, structured results, cancellation and the shared desktop execution lease.","../companion-computer-use/src/server.ts and runtime.ts","control"],
  sky:["OpenSky CUA adapter","Native AX / screenshot","The pinned opensky-cua SDK routes JS app observations and indexed actions through the daemon native driver. The Sky layer is not the Playwright extension.","../companion-computer-use/src/provider.ts and vendor/opensky","native"],
  helper:["Signed native helper","macOS Accessibility","The separately signed Companion Computer Use.app holds Accessibility and Screen Recording permissions and operates selected native processes under a manifest.","~/Applications/Companion Computer Use.app","native"],
  chrome:["Extension provider","Running authorized Chrome","A dedicated extension connection process reuses an existing Chrome profile and local token reference. Only tabs authorized by the Playwright extension are exposed.","../companion-computer-use/src/extension-provider.ts","web"],
  webpage:["Playwright tab facade","DOM / ARIA locators","A granted/claimed Chrome tab exposes a DOM snapshot and limited semantic locators, filling, clicking and navigation; not raw native AX or arbitrary page evaluate.","../companion-computer-use/src/browser-facade.ts","web"],
  desktop:["Desktop Codex client","Registered external MCP","Desktop Codex registers mcp_servers.companion-computer-use in ~/.codex/config.toml and launches the same installed bootstrap, sharing desktop admission with Companion.","~/.codex/config.toml","control"]
 };
 const paths={native:["voice","codex","bridge","transport","bootstrap","server","sky","helper"],web:["voice","codex","bridge","transport","bootstrap","server","chrome","webpage"],desktop:["desktop","transport","bootstrap","server","sky","helper"]};
 let route="native",activeNode="bridge";
 function renderGraph(){
  all("[data-route]").forEach(b=>b.classList.toggle("selected",b.dataset.route===route));
  if(!paths[route].includes(activeNode))activeNode=paths[route][0];
  el("graph").replaceChildren();
  paths[route].forEach((id,i)=>{
   const n=nodes[id],b=document.createElement("button");
   b.type="button";b.className=(n[4]==="control"?"":n[4])+(activeNode===id?" selected":"");
   const pos=document.createElement("span");pos.textContent=String(i+1).padStart(2,"0")+" / "+n[4].toUpperCase();
   const head=document.createElement("b");head.textContent=n[0];
   const sub=document.createElement("small");sub.textContent=n[1];
   b.append(pos,head,sub);b.addEventListener("click",()=>{activeNode=id;renderGraph();});
   el("graph").append(b);
  });
  const n=nodes[activeNode];el("graphName").textContent=n[0];el("graphInfo").textContent=n[2];el("graphFile").textContent="SOURCE  "+n[3];
 }
 all("[data-route]").forEach(b=>b.addEventListener("click",()=>{route=b.dataset.route;activeNode=paths[route][0];renderGraph();}));renderGraph();
 
 const trace={
 native:[
  ["Accept a request","Companion accepts a typed or voice submission. The selected context, runtime policy and run identity are bound to that accepted work.","Changing which UI is visible does not silently change the accepted destination.","AppCoordinator / CodexAgentCoordinator\naccepted run + captured target policy","Sources/Agent/CodexAppServer.swift"],
  ["Model calls a tool","The Codex App Server presents companion_js as a dynamic tool. The model uses JavaScript to request native observation.","If computer use is disabled, the bridge refuses before starting an MCP helper.","companion_js({code: 'const app = await cua.getApp(\"fixture\");'})","Sources/ComputerControl/ComputerUseBridge.swift"],
  ["Host grants a run","The bridge checks exact run/thread/turn identity. Transport starts installed bootstrap lazily. FD 3 begins a time-limited host lease.","The model's JavaScript cannot create a valid host authority token by itself.","Host FD 3: begin(turnId, ttlMs=600000)\nMCP stdio: initialize -> tools/list","ComputerUseBridge.swift and ComputerUseTransport.swift"],
  ["Backend admits cell","The runtime validates host capability and reserves one shared desktop JS cell. Bootstrap checks signing, app policy, macOS TCC and current helper lifetime.","A concurrent or unresolved desktop owner refuses; expired authority is renewed only after cleanup and does not replay a cell.","MCP tools/call: js\n  lease: <host-issued token>\n  code: <persistent JS cell>","src/server.ts and scripts/bootstrap.py"],
  ["Observe AX and pixels","The CUA facade asks the OpenSky adapter, daemon driver and signed helper for scoped AX state and an optional screenshot.","Native index and window identity must be current; compositor geometry may not match AX geometry.","const app = await cua.getApp(\"fixture\");\nconst state = await app.getAXStateAndScreenshot();","src/facade.ts and src/provider.ts"],
  ["Perform an indexed action","A current AX element index identifies a target. OpenSky forwards an action through the helper after run/policy checks. Observe again to verify.","A completed driver receipt is not proof of document state change; read back the target and sibling.","await app.setValue(8, \"Replacement\");\nawait app.getAXState();","src/dispatch-driver.ts and src/daemon-driver.ts"],
  ["Return and retire","Tool output carries text, images and structured effect information back to Codex. Stop or terminal turn revokes and retires; native work must settle before desktop release.","Lost replies are unknown, not automatically retried. Cleanup uncertainty remains fenced.","MCP result: content + structuredContent\nFD 3: stop / retire -> settled receipt","ComputerUseBridge.swift and src/host-authority.ts"]
 ],
 web:[
  ["Accept the request","Companion accepts a user request and its computer-use policy. Codex sees the dynamic companion_js tool.","One accepted turn is not permanent browser authorization.","Codex App Server -> companion_js","Sources/Agent/CodexAppServer.swift"],
  ["Establish host authority","The bridge starts the same installed MCP runtime and binds a host-issued run capability over FD 3.","Shared desktop admission prevents overlapping executing JS cells.","FD 3 begin -> MCP tools/call js","ComputerUseTransport.swift and src/server.ts"],
  ["Connect running Chrome","The extension provider connects to existing Chrome with a private token file and the authorized extension tab group.","Configured browser != authorized tab; wrong Chrome profile remains a known operational gap.","const browser = await cua.getBrowser({id: \"chrome\"});\nconst tabs = await browser.user.openTabs();","src/extension-provider.ts"],
  ["Claim borrowed tab","Choose a tab present in the extension grant. Claim records this connection's mutation intent.","Borrowed physical tabs cannot be closed through this facade.","const tab = await browser.user.claimTab(tabs[0].id);","src/browser-facade.ts"],
  ["Inspect DOM snapshot","Playwright exposes main-document accessible roles/labels and locators, not the native macOS AX index list.","Expanded iframes and arbitrary evaluate are not part of this restricted facade.","nodeRepl.write(await tab.playwright.domSnapshot());","src/browser-contract.ts"],
  ["Fill the field","A getByLabel or getByRole locator dispatches via extension/CDP. Pointer actions briefly emulate page focus/visibility, then restore.","The document may navigate; stale locators are rejected. Foreground stability still needs acceptance.","await tab.playwright.getByLabel(\"Message\").fill(\"Hello\");","src/browser-provider.ts and src/extension-worker.ts"],
  ["Detach safely","Stop drains the extension connection, invalidates handles and releases admission. Existing physical Chrome tabs remain.","Already-dispatched changes may be unknown; no action replay after retirement.","Host Stop -> provider revoke -> detach CDP","src/runtime.ts and docs/HOST_CONTROL.md"]
 ]};
 let traceMode="native",traceStep=0;
 function renderTrace(){
  const rows=trace[traceMode];el("steps").replaceChildren();
  rows.forEach((s,i)=>{const b=document.createElement("button");b.className=i===traceStep?"selected":"";const num=document.createElement("b");num.textContent=String(i+1).padStart(2,"0");b.append(num,document.createTextNode(s[0]));b.addEventListener("click",()=>{traceStep=i;renderTrace();});el("steps").append(b);});
  const s=rows[traceStep];el("stepNumber").textContent="STEP "+(traceStep+1)+" OF "+rows.length;el("stepTitle").textContent=s[0];el("stepBody").textContent=s[1];el("stepGuard").textContent="GUARDRAIL  "+s[2];el("stepCode").textContent=s[3];el("stepSource").textContent="SOURCE  "+s[4];
  el("prev").disabled=traceStep===0;el("next").disabled=traceStep===rows.length-1;
 }
 all("[data-trace]").forEach(b=>b.addEventListener("click",()=>{traceMode=b.dataset.trace;traceStep=0;all("[data-trace]").forEach(x=>x.classList.toggle("selected",x===b));renderTrace();}));
 el("prev").addEventListener("click",()=>{traceStep=Math.max(0,traceStep-1);renderTrace();});
 el("next").addEventListener("click",()=>{traceStep=Math.min(trace[traceMode].length-1,traceStep+1);renderTrace();});renderTrace();
 
 const ax=[
  [0,0,"AXApplication","Computer Use Fixture",[["Role","AXApplication"],["Identity","Fixture process"],["Contains","Window"]],"const app = await cua.getApp(\"dev.macvoicecompanion.computeruse.fixture\");\nawait app.getAXState();"],
  [1,1,"AXWindow","Sample note",[["Role","AXWindow"],["Title","Sample note"],["Identity","Run-bound semantic window"]],"const state = await app.getAXStateAndScreenshot();\n// Inspect the current window/snapshot."],
  [2,2,"AXStaticText","Sample note",[["Role","AXStaticText"],["Value","Sample note"],["Editable","False"]],"// Static text can help identify the target.\n// It is not an editable field."],
  [7,2,"AXTextField","Field A — sibling",[["Role","AXTextField"],["Identifier","fixture.field.A"],["Value","Do not change"],["Index","7 (illustrative)"]],"// Inspect the sibling; leave it unchanged.\nawait app.getAXState();"],
  [8,2,"AXTextField","Field B — target",[["Role","AXTextField"],["Identifier","fixture.field.B"],["Value","Replace this text"],["Index","8 (illustrative)"]],"await app.setValue(8, \"Replacement\");\n// Re-observe B and verify A unchanged."],
  [9,2,"AXButton","Apply",[["Role","AXButton"],["Title","Apply"],["Actions","AXPress"],["Enabled","True"],["Index","9 (illustrative)"]],"await app.click(9);\n// Observe again to verify the effect."]
 ];let chosenAX=8;
 function renderAX(){
  el("axTree").replaceChildren();
  ax.forEach(n=>{const b=document.createElement("button");b.className="axnode"+(chosenAX===n[0]?" selected":"");b.style.paddingLeft=(12+n[1]*19)+"px";
   const title=document.createElement("b");title.textContent="["+n[0]+"] "+n[2];const name=document.createElement("small");name.textContent="  "+n[3];b.append(title,name);b.addEventListener("click",()=>{chosenAX=n[0];renderAX();});el("axTree").append(b);});
  const n=ax.find(x=>x[0]===chosenAX);
  el("axTitle").textContent="["+n[0]+"] "+n[2];el("axProperties").replaceChildren();
  n[4].forEach(v=>{const row=document.createElement("div");row.className="axproperty";const key=document.createElement("span");key.textContent=v[0];const value=document.createElement("b");value.textContent=v[1];row.append(key,value);el("axProperties").append(row);});
  el("axExample").textContent=n[5];
  el("fieldA").classList.toggle("selected",chosenAX===7);el("fieldB").classList.toggle("selected",chosenAX===8);el("mockApply").classList.toggle("selected",chosenAX===9);el("sampleTitle").style.color=chosenAX===2?"#c2f0ce":"";
 }renderAX();
 el("stage").addEventListener("change",e=>{el("winDemo").classList.toggle("transformed",e.target.checked);el("winVerdict").textContent=e.target.checked?"REFUSE unsafe mapping":"Must validate mapping";});
 let sampleX=155,sampleY=112;
 function moveCoord(x,y){
  const rect=el("coordPad").getBoundingClientRect();
  if(rect.width<1||rect.height<1)return;
  sampleX=Math.max(0,Math.min(rect.width,Math.round(x)));sampleY=Math.max(0,Math.min(rect.height,Math.round(y)));
  const a=100*sampleX/rect.width,b=100*sampleY/rect.height;
  el("cursor").style.left=a+"%";el("cursor").style.top=b+"%";
  el("xyReadout").textContent="x "+sampleX+" · y "+sampleY;
  el("relativeXY").textContent=a.toFixed(1)+"% from left · "+b.toFixed(1)+"% from top";
  el("rasterSize").textContent=Math.round(rect.width)+" × "+Math.round(rect.height)+" demo pixels";
  el("coordCode").textContent="// Proposed API syntax; never dispatched.\nconst app = await cua.getApp(\"fixture\");\nawait app.getAXStateAndScreenshot();\nawait app.click(["+sampleX+", "+sampleY+"]);";
 }
 el("coordPad").addEventListener("click",e=>{const r=e.currentTarget.getBoundingClientRect();moveCoord(e.clientX-r.left,e.clientY-r.top);});
 el("coordPad").addEventListener("keydown",e=>{if(e.key==="Enter"||e.key===" "){e.preventDefault();moveCoord(sampleX+13,sampleY+8);}});
 window.addEventListener("resize",()=>moveCoord(sampleX,sampleY));moveCoord(sampleX,sampleY);
 
 const browserOps=[
  ["Read granted tabs","The extension exposes only the tabs it has granted to this connection. A credential is not universal access.","const browser = await cua.getBrowser({id: \"chrome\"});\nconst tabs = await browser.user.openTabs();\nnodeRepl.write(tabs);"],
  ["Claim a tab","A borrowed granted tab is selected for mutation. This is client intent, not a new system-wide permission.","const tab = await browser.user.claimTab(tabs[0].id);"],
  ["DOM / ARIA snapshot","Read a main-document semantic representation. Example labels: textbox Message; button Submit.","nodeRepl.write(await tab.playwright.domSnapshot());\n// - textbox \"Message\"\n// - button \"Submit\""],
  ["Playwright locator","Use a semantic web locator; not native AX indices or raw screenshot coordinates.","await tab.playwright.getByLabel(\"Message\").fill(\"Hello\");\nnodeRepl.write(await tab.playwright.domSnapshot());"],
  ["Stop / detach","Draining and detaching the CDP connection preserves the real physical Chrome tab, but invalidates the JS handle.","// Host Stop or js_reset\n// Drain pending browser operations.\n// Detach: borrowed tab remains open."]
 ];let currentBrowserOp=0;
 function renderBrowser(){
  el("browserSteps").replaceChildren();
  browserOps.forEach((o,i)=>{const b=document.createElement("button");b.className=i===currentBrowserOp?"selected":"";b.textContent=(i+1)+" · "+o[0];b.addEventListener("click",()=>{currentBrowserOp=i;renderBrowser();});el("browserSteps").append(b);});
  const row=browserOps[currentBrowserOp];el("browserHeading").textContent=row[0];el("browserText").textContent=row[1];el("browserCode").textContent=row[2];el("browserInput").textContent=currentBrowserOp>=3?"Hello":"Message";el("browserSubmit").textContent=currentBrowserOp===4?"Detached":"Submit";
 }renderBrowser();
 
 const gates=[
  ["tcc","Signed helper TCC grants","Accessibility + Screen Recording","macOS System Settings","missing_tcc — no helper permission"],
  ["app","Approved application","Bundle ID selected in connection.json","Companion settings","scope_denied — app not approved"],
  ["run","Accepted host turn","Run, thread, capability valid","Swift bridge / FD 3","host_revoked — no accepted turn authority"],
  ["lease","Desktop available","No competitor or unresolved owner","Installed runtime","desktop_busy — lease unavailable"],
  ["target","Fresh native target","Process, window and element verified","Signed helper","receiver_unproven — no safe target"]
 ];
 function renderGates(){
  const failures=[];
  all(".gateRow input").forEach(c=>{if(!c.checked)failures.push(gates.find(x=>x[0]===c.dataset.gate)[4]);});
  el("gateVerdict").classList.toggle("error",failures.length>0);
  el("gateVerdict").textContent=failures.length?"REFUSED (SIMULATION) · "+failures.join(" · "):"ADMITTED (SIMULATION) · Indexed native action eligible. Application effect still requires independent read-back.";
 }
 gates.forEach(g=>{const row=document.createElement("div");row.className="gateRow";const a=document.createElement("div"),name=document.createElement("strong"),description=document.createElement("p");name.textContent=g[1];description.textContent=g[2];a.append(name,description);const owner=document.createElement("em");owner.textContent=g[3];const label=document.createElement("label"),box=document.createElement("input");box.type="checkbox";box.dataset.gate=g[0];box.checked=true;box.addEventListener("change",renderGates);label.append(box,document.createTextNode("Granted"));row.append(a,owner,label);el("gates").append(row);});renderGates();
 
 const swift=[
  ["Sources/Agent/CodexAppServer.swift","Turn ownership, run capture, dynamic tool injection and Stop"],
  ["Sources/Agent/CodexClient.swift","Codex App Server dynamicTools and tool dispatch"],
  ["Sources/ComputerControl/ComputerUseBridge.swift","companion_js, host-issued capability and retirement"],
  ["Sources/ComputerControl/ComputerUseTransport.swift","MCP stdio and private inherited FD 3"],
  ["Sources/ComputerControl/ComputerUseSettings.swift","Installed bootstrap and native application selection"],
  ["Sources/Context/SceneCapture.swift","Independent on-device screen context capture"]
 ];
 const backend=[
  ["src/server.ts","MCP registration, tool calls, desktop lease and admission"],
  ["src/runtime.ts","Persistent JavaScript evaluator, reset and settlement"],
  ["src/facade.ts","cua.getApp, AX state, screenshot and native actions"],
  ["src/provider.ts","OpenSky SDK bridge, daemon transport and coordinate checks"],
  ["src/extension-provider.ts","Chrome extension adapter and owned connection"],
  ["src/browser-facade.ts","Scoped tab selection and Playwright locator methods"],
  ["src/desktop-lease.ts","Exclusive shared desktop execution cell"],
  ["scripts/bootstrap.py","Installed helper release verification and policy preflight"],
  ["docs/LIFECYCLE_REPAIR.md","20 October installed acceptance and limitations"]
 ];
 async function copyPath(path,button){let good=false;try{await navigator.clipboard.writeText(path);good=true;}catch(err){const input=document.createElement("textarea");input.value=path;document.body.append(input);input.select();good=document.execCommand("copy");input.remove();}button.textContent=good?"Copied":"Copy failed";setTimeout(()=>{button.textContent="Copy full path";},1400);}
 function fillFiles(target,root,rows){
  rows.forEach(row=>{const item=document.createElement("div");item.className="file";const path=document.createElement("code");path.textContent=row[0];const desc=document.createElement("p");desc.textContent=row[1];const copy=document.createElement("button");copy.type="button";copy.textContent="Copy full path";copy.addEventListener("click",()=>copyPath(root+row[0],copy));item.append(path,desc,copy);el(target).append(item);});
 }
 fillFiles("swiftFiles","/Users/aryaveer/Projects/mac-voice-companion/",swift);
 fillFiles("backendFiles","/Users/aryaveer/Projects/companion-computer-use/",backend);
 const glossary=[
  ["MCP","Model Context Protocol. Standard tool discovery and invocation. Not an accessibility driver."],
  ["MCP server","The companion-computer-use TypeScript process with tools such as js and get_status."],
  ["Dynamic tool","Companion-hosted Codex tool companion_js, which forwards to the backend MCP runtime."],
  ["Sky / OpenSky","Pinned opensky-cua SDK and native adapter for macOS observations and input."],
  ["AX snapshot","Semantic macOS Accessibility roles, labels, values, actions, windows and transient indices."],
  ["Window snapshot","Native window-specific semantic, process, frame and capture metadata."],
  ["Screenshot","Pixels captured from a window or rendered surface. Not semantic target identity."],
  ["TCC","macOS Transparency, Consent and Control, granting capabilities to a specific signed app."],
  ["CDP","Chrome DevTools Protocol, used in the extension-powered browser executor."],
  ["Playwright","Browser automation targeting DOM and ARIA via locators, not macOS AX indices."],
  ["Tab claim","A client selection of an already extension-granted tab, enabling allowed mutation."],
  ["FD 3","Private inherited host-control lane beside ordinary MCP stdio messages."],
  ["Host capability","Accepted-run and turn-bound authority minted by the Swift host."],
  ["Desktop lease","Exclusive ownership of a full JS execution cell across installed backend clients."],
  ["Background action","Input intended not to activate the app; each actual effect still needs verification."],
  ["Coordinate click","Raw screenshot (x,y) native action; disabled in the current Companion policy."],
  ["Stage Manager","macOS window presentation system that can transform compositor surfaces relative to semantic AX geometry."],
  ["Stop fence","Revokes future actions; unfinished input must settle and unknown effects cannot be replayed."],
  ["native_context_reset","Helper authority renewal invalidated the JS cell before evaluation; rebind/observe instead of replay."]
 ];
 function renderTerms(search){
  const query=search.trim().toLowerCase();el("terms").replaceChildren();
  const rows=glossary.filter(g=>g.join(" ").toLowerCase().includes(query));
  if(!rows.length){el("terms").textContent="No matching concepts.";return;}
  rows.forEach(g=>{const article=document.createElement("div");article.className="termcard";const title=document.createElement("strong"),body=document.createElement("p");title.textContent=g[0];body.textContent=g[1];article.append(title,body);el("terms").append(article);});
 }
 el("termInput").addEventListener("input",e=>renderTerms(e.target.value));renderTerms("");
})();

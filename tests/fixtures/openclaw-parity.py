# Reused parity lab; original SHA256 0634d8f64c434b3ab37a63af24d2690161fcb58fd1a5b2081c21bbb4031f3ae6
# Variants: ephemeral port, cross-origin frame, host-released Stop button.
#!/usr/bin/env python3
"""Disposable deterministic browser compatibility fixture, localhost only."""
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from urllib.parse import urlparse, parse_qs
import json, os, time, threading, uuid

EVENTS=[]
RELEASED=set()
COMMANDS={}
MAIN_ENABLED=set()
FRAME_ENABLED=set()
PORT=0
LOCK=threading.Lock()

def html(run, variant):
    nonce=uuid.uuid4().hex
    scope='frame' if variant=='frame' else 'main'
    enabled=run in (FRAME_ENABLED if scope=='frame' else MAIN_ENABLED)
    witness=f'<script>const DOC_NONCE={json.dumps(nonce)};</script>'
    common='''<style>body{font:16px system-ui;margin:25px;max-width:870px}section{border:1px solid #ccc;padding:18px;margin:12px 0;border-radius:9px}button,input,select{margin:5px;padding:7px}iframe{width:98%;height:175px}#dropzone{height:45px;border:2px dashed gray;padding:10px}#dragme{display:inline-block;background:#e5e5e5;padding:7px}</style>'''
    # Reserve delayed-control space: core pointer trials must not share an unrelated layout-shift race.
    common+='<style>#late{min-height:54px}</style>'
    if variant=='frame':
        return f'''<!doctype html><html><head><title>Parity Child Frame</title>{common}</head><body><h2>Embedded checklist</h2><label>Frame comment <input id="frameText" aria-label="Frame comment"></label><button id="frameSave" onclick="parent.postMessage({{kind:'frame-save',text:document.querySelector('#frameText').value}},'*')">Save frame comment</button><button id="frameStop" {'' if enabled else 'disabled'} onclick="fetch('/event?run={run}',{{method:'POST',headers:{{'Content-Type':'application/json'}},body:JSON.stringify({{event:'pending-effect',scope:'frame',nonce:DOC_NONCE}})}})">Frame pending checkpoint</button>{witness}</body></html>'''
    if variant=='popup':
        return f'''<!doctype html><html><head><title>Parity Popup {run}</title>{common}</head><body><h2>Popup receipt {run}</h2><button onclick="fetch('/event?run={run}',{{method:'POST',headers:{{'Content-Type':'application/json'}},body:JSON.stringify({{event:'popup-click'}})}}).then(()=>document.querySelector('#status').textContent='Recorded')">Confirm popup</button><span id="status"></span></body></html>'''
    if variant=='second':
        return f'''<!doctype html><html><head><title>Parity Alternate {run}</title>{common}</head><body><h1>Alternative route {run}</h1><p data-testid="alternate">Navigated</p><a href="/?run={run}">Return home</a></body></html>'''
    return f'''<!doctype html><html><head><title>Parity Workflow {run}</title>{common}</head><body><h1>Parity Workflow {run}</h1>
<section><h2>Profile form</h2>
 <label>Full name <input id="name" aria-label="Full name"></label>
 <label>Priority <select id="priority" aria-label="Priority"><option value="low">Low</option><option value="high">High</option></select></label>
 <label><input id="terms" type="checkbox"> Accept terms</label>
 <button id="submit" onclick="submitProfile()">Save profile</button>
 <p role="status" id="profileStatus">Empty</p>
</section>
<button id="afterStop" {'' if enabled else 'disabled'} onclick="record('stop-late',{{nonce:DOC_NONCE}})">Stop checkpoint</button><section><h2>Asynchronous controls</h2><div id="late"></div></section>
<section><h2>Embedded iframe</h2><iframe title="Embedded checklist" src="http://localhost:{PORT}/frame?run={run}"></iframe><p role="status" id="frameStatus">Not submitted</p></section>
<section><h2>Dialog verification</h2><button id="confirm" onclick="confirmTask()">Confirm action</button><p id="dialogStatus">Not checked</p>
<button onclick="alert('Fixture alert');record('alert-closed')">Alert action</button>
<button onclick="const value=prompt('Fixture prompt','');record('prompt-result',{{value}})">Prompt action</button>
<button onclick="if(confirm('Fixture chain first')){{const value=prompt('Fixture chain second','');record('chain-result',{{value}})}}else record('chain-dismissed')">Chained action</button></section>
<section><h2>File transfer</h2><label>Upload evidence <input type="file" id="file" aria-label="Upload evidence"></label><p role="status" id="fileStatus">No file</p>
<a id="download" href="/download?run={run}" download="parity-{run}.txt">Download receipt</a></section>
<section><h2>Advanced interactions</h2><span draggable="true" role="button" aria-label="Drag ticket" id="dragme">Drag ticket</span><div id="dropzone" role="region" aria-label="Drop ticket here">Drop ticket here</div>
<button id="hover" onmouseenter="document.querySelector('#hoverStatus').textContent='Entered';record('hover')">Hover checkpoint</button><p id="hoverStatus">Not entered</p>
<button id="popup" onclick="const popup=window.open('/popup?run={run}', '_blank');record('popup-request',{{opened:popup!==null,trusted:event.isTrusted,focused:document.hasFocus(),visibility:document.visibilityState}})">Open popup</button></section>
<section><a href="/second?run={run}" id="goSecond">Open alternate route</a></section>
<script>
const RUN={json.dumps(run)};
const phase=stage=>record('lifecycle',{{stage,visibility:document.visibilityState,focused:document.hasFocus(),readyState:document.readyState,scrollY}});
phase('script');document.addEventListener('DOMContentLoaded',()=>phase('dom-content-loaded'));window.addEventListener('load',()=>phase('load'));requestAnimationFrame(()=>{{phase('raf-1');requestAnimationFrame(()=>phase('raf-2'))}});

window.addEventListener('scroll',()=>record('scroll',{{scrollY,popupTop:document.querySelector('#popup').getBoundingClientRect().top}}),{{once:true}});
const seenPointer=new Set();for(const type of ['pointermove','pointerover','mouseover','mouseenter'])document.addEventListener(type,e=>{{const target=e.target?.id;if(!target)return;const key=type+':'+target;if(seenPointer.has(key)||seenPointer.size>=40)return;seenPointer.add(key);record('pointer-event',{{type,target,visibility:document.visibilityState,focused:document.hasFocus()}})}},true);
window.addEventListener('error',e=>record('handler-error',{{message:e.message}}));
setInterval(async()=>{{const status=await(await fetch('/release?run='+RUN)).json();if(status.released)document.querySelector('#afterStop').disabled=false;if(status.command==='reload'){{await record('external-reload');location.reload()}}else if(status.command==='frame-reload'){{await record('external-frame-reload');const frame=document.querySelector('iframe');frame.src=frame.src}}}},100);
function record(event,extra={{}}) {{return fetch('/event?run='+encodeURIComponent(RUN),{{method:'POST',headers:{{'Content-Type':'application/json'}},body:JSON.stringify({{event,...extra}})}})}}
async function submitProfile(){{const name=document.querySelector('#name').value,priority=document.querySelector('#priority').value,terms=document.querySelector('#terms').checked;await record('profile',{{name,priority,terms}});document.querySelector('#profileStatus').textContent=`Saved ${{name}} ${{priority}} ${{terms}}`;}}
setTimeout(()=>{{const before=document.querySelector('#popup').getBoundingClientRect().top;const b=document.createElement('button');b.id='lateButton';b.textContent='Delayed task';b.addEventListener('click',async()=>{{await record('delayed-click');b.textContent='Delayed done';}});document.querySelector('#late').appendChild(b);record('late-layout',{{beforeTop:before,afterTop:document.querySelector('#popup').getBoundingClientRect().top,scrollY}});}},700);
window.addEventListener('message',async(e)=>{{if(e.data?.kind==='frame-save'){{await record('frame',{{text:e.data.text}});document.querySelector('#frameStatus').textContent='Frame saved: '+e.data.text}}}});
async function confirmTask(){{const accepted=confirm('Proceed with parity confirmation?');await record('dialog',{{accepted}});document.querySelector('#dialogStatus').textContent=accepted?'Accepted':'Dismissed'}}
document.querySelector('#file').addEventListener('change',async(e)=>{{const f=e.target.files[0];if(!f)return;const text=await f.text();await record('upload',{{name:f.name,size:f.size,content:text}});document.querySelector('#fileStatus').textContent='Loaded '+f.name;}});
document.querySelector('#dragme').addEventListener('dragstart',e=>e.dataTransfer.setData('text/plain','ticket'));
document.querySelector('#dropzone').addEventListener('dragover',e=>e.preventDefault());
document.querySelector('#dropzone').addEventListener('drop',async(e)=>{{e.preventDefault();await record('drag',{{payload:e.dataTransfer.getData('text/plain')}});document.querySelector('#dropzone').textContent='Ticket received'}});
</script>{witness}</body></html>'''

class Handler(BaseHTTPRequestHandler):
 def log_message(self,*a): pass
 def send(self,data,ctype='text/html; charset=utf-8',status=200):
  self.send_response(status);self.send_header('Content-Type',ctype);self.send_header('Content-Length',str(len(data)));self.send_header('Cache-Control','no-store');self.end_headers();self.wfile.write(data)
 def do_GET(self):
  u=urlparse(self.path);q=parse_qs(u.query);run=q.get('run',['missing'])[0]
  if u.path=='/release':
   if q.get('allow')==['1']: RELEASED.add(run)
   if q.get('command'):
    with LOCK:
     COMMANDS[run]=q['command'][0]
     if q['command'][0]=='reload-enabled': MAIN_ENABLED.add(run);COMMANDS[run]='reload'
     if q['command'][0]=='frame-reload-enabled': FRAME_ENABLED.add(run);COMMANDS[run]='frame-reload'
    self.send(b'{"queued":true}','application/json');return
   with LOCK: command=COMMANDS.pop(run,None)
   self.send(json.dumps({'released':run in RELEASED,'command':command}).encode(),'application/json');return
  if u.path=='/state':
   with LOCK: data=[e for e in EVENTS if e['run']==run]
   self.send(json.dumps(data).encode(),'application/json');return
  if u.path=='/download':
   with LOCK: EVENTS.append(dict(run=run,event='download-request',time=time.time()))
   data=('receipt-for-'+run+'\n').encode();self.send_response(200);self.send_header('Content-Type','text/plain');self.send_header('Content-Disposition',f'attachment; filename="parity-{run}.txt"');self.send_header('Content-Length',str(len(data)));self.end_headers();self.wfile.write(data);return
  v={'/':'main','/frame':'frame','/popup':'popup','/second':'second'}.get(u.path)
  if v:
   with LOCK: EVENTS.append(dict(run=run,event=v+'-load',time=time.time()))
   self.send(html(run,v).encode());return
  self.send(b'not-found','text/plain',404)
 def do_POST(self):
  u=urlparse(self.path);run=parse_qs(u.query).get('run',['missing'])[0]
  if u.path!='/event':self.send(b'bad','text/plain',404);return
  length=int(self.headers.get('Content-Length','0'))
  if length>8192:self.send(b'oversize','text/plain',413);return
  try: data=json.loads(self.rfile.read(length))
  except ValueError:self.send(b'bad-json','text/plain',400);return
  with LOCK:EVENTS.append(dict(run=run,time=time.time(),**data))
  self.send(b'{"ok":true}','application/json')

if __name__=='__main__':
 server=ThreadingHTTPServer(('127.0.0.1',0),Handler)
 PORT=server.server_port
 print('PARITY_FIXTURE_READY http://127.0.0.1:'+str(PORT),flush=True)
 server.serve_forever()

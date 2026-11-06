import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { mkdtemp, mkdir, writeFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { resolve, join } from 'node:path';

const interaction = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
const tool = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';
const capture = 'cccccccc-cccc-cccc-cccc-cccccccccccc';

test('opt-in endpoint joins only authenticated matching interaction/tool content', async t => {
  const directory = await mkdtemp(join(tmpdir(), 'companion-inspector-http-'));
  t.after(async () => { await rm(directory, { recursive:true, force:true }); });
  const sessions = join(directory, 'sessions', capture);
  await mkdir(sessions, { recursive:true, mode:0o700 });
  const stamp = new Date().toISOString();
  const context = { interactionID:interaction.toUpperCase(), toolCallID:tool.toUpperCase(),
    launchID:'dddddddd-dddd-dddd-dddd-dddddddddddd' };
  const events = [
    { sequence:1, timestamp:stamp, event:'interactionStarted', context:{...context, toolCallID:undefined} },
    { sequence:2, timestamp:stamp, event:'toolReceived', context },
    { sequence:3, timestamp:stamp, event:'toolCompleted', context, details:{ outcome:'completed', durationMS:120 } },
    { sequence:4, timestamp:stamp, event:'runCompleted', context:{...context,toolCallID:undefined} },
  ];
  await writeFile(join(directory, `events-${capture.toUpperCase()}-00000.jsonl`), events.map(item=>JSON.stringify(item)).join('\n')+'\n', { mode:0o600 });
  const captured = [
    { timestamp:stamp, kind:'toolCall', context,
      text:JSON.stringify({name:'cua_repl_js',namespace:'cua_repl',arguments:{code:'const app = await cua.getApp("Notes");'}}) },
    { timestamp:stamp, kind:'toolResult', context,
      text:JSON.stringify({success:true, contentItems:[{type:'text',text:'Observed state'}]}) },
    { timestamp:stamp, kind:'toolCall', context:{interactionID:interaction, toolCallID:'eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee'},
      text:JSON.stringify({arguments:{code:'MUST_NOT_LEAK_OTHER_CALL'}}) },
  ];
  await writeFile(join(sessions,'text.jsonl'),captured.map(item=>JSON.stringify(item)).join('\n')+'\n',{mode:0o600});

  const child = spawn(process.execPath, ['--experimental-strip-types', resolve(import.meta.dirname,'../server/index.ts')], {
    cwd:resolve(import.meta.dirname,'..'), stdio:['ignore','pipe','pipe'],
    env:{ ...process.env, P4_PORT:'0', P4_TOOL_CONTENT:'0', P4_APP_DIAGNOSTICS:directory,
      P4_EVIDENCE_ROOT:join(directory,'not-present-evidence'), P4_BACKEND_DIAGNOSTICS:join(directory,'not-present-backend') },
  });
  t.after(() => { if (!child.killed) child.kill('SIGTERM'); });
  let output = '';
  const login = await new Promise<string>((resolveLogin,reject) => {
    const timer=setTimeout(()=>reject(new Error('inspector not listening')),8000);
    child.stdout.on('data',(chunk:Buffer)=>{output+=chunk.toString();const found=output.match(/Open: (http:\/\/127\.0\.0\.1:\d+\/session\/[a-f0-9]{64})/);
      if(found){clearTimeout(timer);resolveLogin(found[1]);}});
    child.once('exit',code=>{clearTimeout(timer);reject(new Error(`inspector exited ${code}`));});
  });
  const response = await fetch(login,{redirect:'manual'}), cookie=response.headers.get('set-cookie')?.split(';')[0];
  assert.ok(cookie);
  const endpoint = `${new URL(login).origin}/api/traces/live-${interaction}/tool-content`;
  assert.equal((await fetch(endpoint)).status,401);
  assert.equal((await fetch(endpoint,{headers:{Cookie:cookie!,Origin:'https://wrong-origin.example'}})).status,403);
  const result = await fetch(endpoint,{headers:{Cookie:cookie!}});
  assert.equal(result.status,200);
  const payload = await result.json() as {calls: {toolCallID:string; arguments:{code:string};response:{contentItems:{text:string}[]}}[]};
  assert.equal(payload.calls.length,1);
  assert.equal(payload.calls[0].toolCallID,tool);
  assert.match(payload.calls[0].arguments.code,/getApp/);
  assert.equal(payload.calls[0].response.contentItems[0].text,'Observed state');
  assert.ok(!JSON.stringify(payload).includes('MUST_NOT_LEAK_OTHER_CALL'));
  child.kill('SIGTERM');await once(child,'exit');
});

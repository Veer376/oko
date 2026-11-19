import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, mkdir, writeFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { interactionMessages } from '../server/interaction-content.ts';

const id='aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
const another='bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';
const session='cccccccc-cccc-cccc-cccc-cccccccccccc';
const line=(interactionID:string,kind:string,text:string,at='2026-11-06T12:00:00Z')=>
  JSON.stringify({timestamp:at,kind,context:{interactionID},text});

test('message detail shows exact selected interaction, excludes tool/code and foreign message text',async t=>{
  const root=await mkdtemp(join(tmpdir(),'companion-interaction-messages-'));
  t.after(async()=>{await rm(root,{recursive:true,force:true});});
  const dir=join(root,'sessions',session);
  await mkdir(dir,{recursive:true,mode:0o700});
  await writeFile(join(dir,'text.jsonl'),[
    line(id,'prompt','The selected request'),
    line(another,'agentFinal','CROSS_INTERACTION_LEAK'),
    line(id,'toolCall','SECRET_CODE_NOT_A_MESSAGE'),
    line(id,'agentFinal','The selected answer','2026-11-06T12:00:20Z'),
  ].join('\n')+'\n',{mode:0o600});
  const paths={app:root,evidence:root,backend:root,timelineScript:'/none'};
  const selected=await interactionMessages(id,paths);
  assert.equal(selected.request,'The selected request');
  assert.equal(selected.response,'The selected answer');
  assert.ok(!JSON.stringify(selected).includes('SECRET_CODE_NOT_A_MESSAGE'));
  assert.ok(!JSON.stringify(selected).includes('CROSS_INTERACTION_LEAK'));
  const foreign=await interactionMessages(another,paths);
  assert.equal(foreign.request,null);
  assert.equal(foreign.response,'CROSS_INTERACTION_LEAK');
  await assert.rejects(interactionMessages('not-a-uuid',paths),/invalid_interaction_id/);
});

test('native content export respects manifest selection and interaction ownership',async t=>{
  const root=await mkdtemp(join(tmpdir(),'oko-export-messages-'));
  t.after(()=>rm(root,{recursive:true,force:true}));
  await mkdir(join(root,'content'));
  await writeFile(join(root,'content/text.jsonl'),[line(id,'agentFinal','Busy at three.'),
    line(another,'agentFinal','Different turn')].join('\n'));
  const paths={app:root,evidence:root,backend:root,timelineScript:'/none'};
  const manifest={contentIncluded:false, files:[{kind:'text',file:'content/text.jsonl'}]};
  await writeFile(join(root,'manifest.json'),JSON.stringify(manifest));
  assert.equal((await interactionMessages(id,paths)).response,null);
  manifest.contentIncluded=true;
  await writeFile(join(root,'manifest.json'),JSON.stringify(manifest));
  assert.equal((await interactionMessages(id,paths)).response,'Busy at three.');
});

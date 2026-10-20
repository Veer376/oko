#!/usr/bin/env node
import assert from 'node:assert/strict';
import {readFile,writeFile,readdir} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import {join,dirname} from 'node:path';
import {fileURLToPath} from 'node:url';
import {checkRefetchTrial,refetchOutcomes} from './lib/refetch-trial.mjs';

const root=dirname(dirname(fileURLToPath(import.meta.url)));
const read=async p=>JSON.parse(await readFile(p,'utf8'));
const arg=n=>process.argv.includes(n)?process.argv[process.argv.indexOf(n)+1]:undefined;
const count=Number(arg('--count'));assert.ok([10,30].includes(count),'Explicit ten/thirty repeat count required');
const session=arg('--session')??(await read(join(root,'build/native-milestone-current.json'))).directory;
const context=await read(join(session,'context.json'));
const manifest=await read(join(session,'repetition-inputs/manifest.json'));
const digest=b=>createHash('sha256').update(b).digest('hex');
for(const row of manifest.files){
 assert.equal(digest(await readFile(row.path)),row.sha256,'Input drift: '+row.path);
 assert.equal(digest(await readFile(row.snapshot)),row.sha256,'Retained input drift');
}
const trials=[];
for(const entry of await readdir(session,{withFileTypes:true})){
 if(!entry.isDirectory()||!entry.name.startsWith('refetch-candidate-'))continue;
 const out=join(session,entry.name),ctx=await read(join(out,'context.json'));
 assert.equal(ctx.runID,context.runID);assert.equal(ctx.helperSha256,context.helper_sha256);assert.equal(ctx.fixtureSha256,context.fixture_sha256);
 const receipt=await read(join(out,'receipt.json'));
 const blocks=receipt.content.filter(x=>x.type==='text').flatMap(x=>x.text.split('\n')).filter(x=>x.startsWith('CUA_REFETCH_PROBE '));assert.equal(blocks.length,1);
 const sample=JSON.parse(blocks[0].slice('CUA_REFETCH_PROBE '.length));
 const snapshots=Object.fromEntries(await Promise.all(['before','perturbed','after','late'].map(async k=>[k,await read(join(out,k+'.json'))])));
 const checked=checkRefetchTrial({variant:ctx.variant,sample,...snapshots});
 assert.equal(checked.matchesReference,true,'Behavior mismatch retained at '+out);
 const rpcs=(await readFile(join(out,'native-rpcs.jsonl'),'utf8')).trim().split('\n').map(JSON.parse);
 const clicks=rpcs.flatMap((r,i)=>r.tool==='click'?[i]:[]);
 assert.ok(clicks.length===1||clicks.length===2,'Unexpected native click count');
 const recovery=clicks.length===2?rpcs.slice(clicks[0],clicks[1]+1):undefined;
 if(recovery)assert.deepEqual(recovery.map(r=>r.tool),['click','list_windows','get_window_state','click']);
 trials.push({evidence:out,variant:ctx.variant,elapsedMs:sample.elapsedMs,...checked,
  nativeClickCalls:clicks.length,...(recovery?{recoveryRpcMs:recovery.map(r=>r.elapsedMs)}:{})});
}
const percentile=(values,q)=>[...values].sort((a,b)=>a-b)[Math.ceil(values.length*q)-1];
const statistics=values=>({count:values.length,medianMs:percentile(values,.5),p95Ms:percentile(values,.95)});
const variants={};
for(const variant of Object.keys(refetchOutcomes)){
 const rows=trials.filter(t=>t.variant===variant);assert.equal(rows.length,count,'Incomplete or excessive count: '+variant);
 const recovered=rows.filter(r=>r.recoveryRpcMs);
 variants[variant]={...statistics(rows.map(r=>r.elapsedMs)),effect:refetchOutcomes[variant],correct:rows.length,
  recoveredClicks:recovered.length,...(recovered.length?{recoveryRpcMs:['refusedClick','windowValidation','freshAX','reboundClick'].map((phase,i)=>({phase,...statistics(recovered.map(r=>r.recoveryRpcMs[i]))}))}:{})};
}
const summary={recordedAt:new Date().toISOString(),context,inputManifest:join(session,'repetition-inputs/manifest.json'),
 status:'candidate_repetition_complete_not_paired_acceptance',trials:trials.length,variants,results:trials,
 limits:['Candidate MCP only; reference has one discovery observation per variant, not a matched repeated distribution.',
 'Ten/thirty repeats here do not promote the paired acceptance ledger. One disposable AppKit fixture on one display.',
 'Observation follows input timing; no cold-reference restart or excluded warm-up. A one-second late window cannot rule out all future effects.',
 'Empty fixture clipboard fingerprints provide no clipboard-preservation evidence.']};
const path=join(session,'refetch-repetition-report.json');await writeFile(path,JSON.stringify(summary,null,2)+'\n');
await writeFile(join(root,'research/native-refetch-repetition.json'),JSON.stringify({evidence:path,status:summary.status,trials:summary.trials,variants},null,2)+'\n');
console.log(JSON.stringify({evidence:path,trials:summary.trials,variants},null,2));

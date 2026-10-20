#!/usr/bin/env node
import {readFile,writeFile,mkdir,chmod} from 'node:fs/promises';
import {execFileSync} from 'node:child_process';
import {createHash,randomUUID} from 'node:crypto';
import {join,dirname} from 'node:path';
import {fileURLToPath} from 'node:url';
import {cohortRows} from './lib/cohort-analysis.mjs';
const root=dirname(dirname(fileURLToPath(import.meta.url)));
const read=async p=>JSON.parse(await readFile(p,'utf8'));
const explicit=process.argv.indexOf('--cohort');
if(explicit>=0&&!process.argv[explicit+1])throw new Error('--cohort requires a retained cohort directory');
const out=explicit>=0?process.argv[explicit+1]:(await read(join(root,'build/native-cohort-current.json'))).out;
const context=await read(join(out,'context.json'));
// A legacy artifact remains historical. Reanalysis cannot give it missing
// execution-configuration or late-effect authority.
execFileSync('python3',['-c','import sys;sys.path.insert(0,sys.argv[1]);from cohort_authority import validate_cohort_identity;validate_cohort_identity(sys.argv[2])',join(root,'scripts'),out]);
const analysis=join(out,'analysis-'+randomUUID()),corpus=join(analysis,'paired-trials');await mkdir(analysis);
const reanalyze=process.argv.includes('--reanalyze');
await writeFile(join(analysis,'analysis-provenance.json'),JSON.stringify({reanalysis:reanalyze,source:join(root,'scripts/lib/native-cohort.mjs'),sourceSha256:createHash('sha256').update(await readFile(join(root,'scripts/lib/native-cohort.mjs'))).digest('hex'),preservesOriginalVerdicts:true,analysisSourceSha256:createHash('sha256').update(await readFile(fileURLToPath(import.meta.url))).digest('hex'),normalizationSourceSha256:createHash('sha256').update(await readFile(join(root,'scripts/lib/cohort-initial-state.mjs'))).digest('hex')},null,2)+'\n');
for(const side of ['reference','candidate']){
 const directory=join(out,side),report=await read(join(directory,'report.json'));
 if(!report.inputsUnchanged||report.capture.readErrors||report.capture.timedOut||report.returned!==context.count)throw new Error('Incomplete or changed cohort; preserve without acceptance');
 const receipt=await read(join(directory,'receipt.json')),trace=await read(join(directory,'trace.json'));
 const clipboard=await read(join(directory,'clipboard-before.json')).catch(()=>undefined);
 const clipboardCaptures=await read(join(directory,'clipboard-captures.json')).catch(()=>[]);
 for(const {index,trial,oracle,scenario,timings} of cohortRows(context,receipt,trace,clipboard,clipboardCaptures)){
  const record=report.trials.find(t=>t.index===index);
  // Existing producer reports predate clipboard evidence gating; the raw
  // report remains retained. Explicit reanalysis never replaces its verdict.
  if(!reanalyze&&JSON.stringify(trial)!==JSON.stringify(Object.fromEntries(Object.entries(record??{}).filter(([k])=>k!=='index'))))throw new Error('Retained verdict differs from independent reanalysis; explicit --reanalyze preserves both results');
  const target=join(analysis,side+'-trial-'+index);await mkdir(target);
  await writeFile(join(target,'oracle.json'),JSON.stringify(oracle));
  const input={reference_id:context.referenceBaseline,candidate_id:context.candidateId,side,phase:context.phase,trial_index:(context.batch??0)*10+index,capture_authority:'live-tool-receipt',
   timings,observations:{sample:join(target,'oracle.json')},tool_receipt:join(directory,'receipt.json')};
  await writeFile(join(target,'scenario.json'),JSON.stringify(scenario));await writeFile(join(target,'input.json'),JSON.stringify(input));
  execFileSync('python3',[join(root,'scripts/comparison.py'),'record','--scenario',join(target,'scenario.json'),'--input',join(target,'input.json'),'--corpus',corpus]);
 }
 for(const name of ['trace.json','receipt.json','report.json','capture.json']){
  const bytes=await readFile(join(directory,name));
  await writeFile(join(directory,name+'.sha256'),createHash('sha256').update(bytes).digest('hex')+'\n');await chmod(join(directory,name),0o400);
 }
}
const result=JSON.parse(execFileSync('python3',[join(root,'scripts/comparison.py'),'summarize','--corpus',corpus],{encoding:'utf8'}));
const authorityFiles=['context.json','candidate-identity.json','operation.js','setup.js'];
for(const side of ['reference','candidate'])for(const name of ['receipt.json','trace.json','report.json','capture.json','before.json','clipboard-before.json','clipboard-after.json','clipboard-captures.json','setup-receipt.json','setup-provenance/receipt.json']){
 const path=side+'/'+name;if(await readFile(join(out,path)).then(()=>true,()=>false))authorityFiles.push(path);
}
const files=await Promise.all(authorityFiles.map(async path=>({path,sha256:createHash('sha256').update(await readFile(join(out,path))).digest('hex')})));
await writeFile(join(analysis,'cohort-authority.json'),JSON.stringify({schemaVersion:2,cohort:out,candidateId:context.candidateId,files},null,2)+'\n');
await writeFile(join(analysis,'summary.json'),JSON.stringify(result,null,2)+'\n');
await writeFile(join(out,'current-analysis.json'),JSON.stringify({analysis,corpus},null,2)+'\n');console.log(JSON.stringify(result));

#!/usr/bin/env node
// Retain a reviewable local checkpoint; never commits, signs, starts or stops apps.
import assert from 'node:assert/strict';
import {readFile,writeFile,mkdir,chmod} from 'node:fs/promises';
import {execFileSync} from 'node:child_process';
import {createHash,randomUUID} from 'node:crypto';
import {join,dirname} from 'node:path';
import {fileURLToPath} from 'node:url';
import {freezeCohortIdentity} from './lib/cohort-identity.mjs';
const root=dirname(dirname(fileURLToPath(import.meta.url)));
const arg=n=>{const i=process.argv.indexOf(n);return i<0?undefined:process.argv[i+1];};
const transport=arg('--transport');assert.ok(['cli','daemon'].includes(transport),'Explicit --transport cli|daemon required');
const read=async p=>JSON.parse(await readFile(p,'utf8'));
const session=arg('--session')??(await read(join(root,'build/native-milestone-current.json'))).directory;
const c=await read(join(session,'context.json')),config=await read(join(root,'build/fixture-runtime.json'));
const hash=async p=>createHash('sha256').update(await readFile(p)).digest('hex');
assert.equal(await hash(config.binaryPath),c.helper_sha256);assert.equal(await hash(join(c.fixture,'Contents/MacOS/fixture')),c.fixture_sha256);
for(const app of [config.appPath,c.fixture])execFileSync('codesign',['--verify','--strict',app],{stdio:'pipe'});
const selection=join(session,'acceptance-candidate.json');
await assert.rejects(readFile(selection),'A selected frozen candidate already exists; establish a new session rather than overwrite');
const out=join(session,'checkpoint-'+randomUUID());await mkdir(out);
const frozen=await freezeCohortIdentity(root,out,{nativeTransport:transport,binaryPath:config.binaryPath,appPath:config.appPath,homeDir:config.homeDir,socket:config.socket,fixture:c.fixture});
await writeFile(selection,frozen.bytes,{flag:'wx'});await chmod(selection,0o400);
const git=args=>execFileSync('git',args,{cwd:root,encoding:'utf8'});
await writeFile(join(out,'review-context.json'),JSON.stringify({recordedAt:new Date().toISOString(),baseCommit:git(['rev-parse','HEAD']).trim(),workingTree:git(['status','--porcelain']),candidateId:frozen.candidateId,selection,nodeVersion:process.version,nodeExecutable:process.execPath,
 limits:['Local immutable source/config checkpoint, not a Git commit or completed acceptance stage.','Reference artifacts, secrets, generated traces and builds stay outside source control. Native binary and fixture snapshots are private reproducibility evidence.','The selected identity must match each new cohort; source/config drift requires a new checkpoint.']},null,2)+'\n');
console.log(JSON.stringify({out,selection,candidateId:frozen.candidateId,artifacts:frozen.artifacts.length}));

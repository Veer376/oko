import {createHash} from 'node:crypto';
import {readFile,writeFile,chmod} from 'node:fs/promises';
import {globSync} from 'node:fs';
import {join,isAbsolute} from 'node:path';

// Execution configuration is part of a build identity. In particular the CLI
// and daemon routes must never donate trials to each other's acceptance gate.
export function cohortIdentity(artifacts, configuration) {
 if(!['cli','daemon'].includes(configuration.nativeTransport))throw new Error('Explicit native transport required');
 for(const key of ['binaryPath','appPath','homeDir','socket','fixture'])
  if(typeof configuration[key]!=='string'||!isAbsolute(configuration[key]))throw new Error('Missing absolute candidate configuration: '+key);
 if(!Array.isArray(artifacts)||!artifacts.length||artifacts.some(a=>!isAbsolute(a.path)||!/^[a-f0-9]{64}$/.test(a.sha256))||new Set(artifacts.map(a=>a.path)).size!==artifacts.length)throw new Error('Candidate source artifacts require unique absolute paths and SHA256 digests');
 const manifest={schemaVersion:2,configuration,artifacts:artifacts.map(({path,sha256})=>({path,sha256})).sort((a,b)=>a.path.localeCompare(b.path,'en'))};
 const bytes=JSON.stringify(manifest,null,2)+'\n';
 return {manifest,bytes,candidateId:createHash('sha256').update(bytes).digest('hex')};
}

export async function freezeCohortIdentity(root,out,configuration,extraPaths=[]) {
 const paths=[...globSync('dist/**/*.js',{cwd:root}),...globSync('vendor/opensky/dist/**/*.js',{cwd:root}),
  ...globSync('src/**/*.ts',{cwd:root}),...globSync('patches/*',{cwd:root}),...globSync('tests/*.swift',{cwd:root}),
  ...globSync('scripts/**/*.{mjs,py,sh}',{cwd:root}),...globSync('resources/**/*.json',{cwd:root}),
  'sources.lock.json','package.json','package-lock.json','tsconfig.json','build/fixture-runtime.json','build/native-fixture-manifest.json',
  process.execPath,configuration.binaryPath,join(configuration.fixture,'Contents/MacOS/fixture'),...extraPaths];
 const artifacts=[];
 for(const path of [...new Set(paths.map(p=>p.startsWith('/')?p:join(root,p)))].sort()){
  const bytes=await readFile(path),snapshot=join(out,'artifact-'+artifacts.length);
  await writeFile(snapshot,bytes,{flag:'wx'});await chmod(snapshot,0o400);
  artifacts.push({path,sha256:createHash('sha256').update(bytes).digest('hex'),snapshot});
 }
 const identity=cohortIdentity(artifacts,configuration);
 const manifestPath=join(out,'candidate-identity.json');
 await writeFile(manifestPath,identity.bytes,{flag:'wx'});await chmod(manifestPath,0o400);
 return {...identity,artifacts,manifestPath};
}

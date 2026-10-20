import test from 'node:test';
import assert from 'node:assert/strict';
import {cohortIdentity} from '../scripts/lib/cohort-identity.mjs';
const configuration={nativeTransport:'cli',binaryPath:'/helper',appPath:'/Helper.app',homeDir:'/home',socket:'/socket',fixture:'/Fixture.app'};
const artifacts=[{path:'/b',sha256:'b'.repeat(64)},{path:'/a',sha256:'a'.repeat(64)}];
test('candidate identity hashes transport and complete execution configuration',()=>{
 const a=cohortIdentity(artifacts,configuration);
 assert.equal(a.manifest.schemaVersion,2);
 assert.equal(a.candidateId,cohortIdentity([...artifacts].reverse(),configuration).candidateId);
 for(const [key,value] of Object.entries({...configuration,nativeTransport:'daemon',binaryPath:'/other/helper',appPath:'/other.app',homeDir:'/other/home',socket:'/other/socket',fixture:'/other/Fixture.app'}))
  assert.notEqual(a.candidateId,cohortIdentity(artifacts,{...configuration,[key]:value}).candidateId,key);
 assert.notEqual(a.candidateId,cohortIdentity([{...artifacts[0],sha256:'c'.repeat(64)},artifacts[1]],configuration).candidateId);
});
test('candidate identity refuses ambiguous configuration or source artifacts',()=>{
 assert.throws(()=>cohortIdentity(artifacts,{...configuration,nativeTransport:undefined}),/Explicit native transport/);
 assert.throws(()=>cohortIdentity(artifacts,{...configuration,socket:'relative'}),/absolute/);
 assert.throws(()=>cohortIdentity([artifacts[0],artifacts[0]],configuration),/unique/);
 assert.throws(()=>cohortIdentity([{path:'/a',sha256:'bad'}],configuration),/SHA256/);
});

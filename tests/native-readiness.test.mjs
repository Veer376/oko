import test from 'node:test';
import assert from 'node:assert/strict';
import {createServer} from 'node:net';
import {mkdtemp,rm} from 'node:fs/promises';
import {join} from 'node:path';
import {tmpdir} from 'node:os';
import {NativeReadiness,lifetime} from '../dist/native-readiness.js';
const valid=()=>({companion_lifecycle_version:2,daemon_pid:100,permission_mode_valid:true,user_policy_valid:true,managed_policy_valid:true,capability_manifest_valid:true,capability_manifest_approved_at_startup:true,capability_manifest:{lifetime_state:'valid'},macos_permissions:{accessibility:true,screen_recording:true}});
test('readiness distinguishes incompatible, malformed and revoked policies from ordinary expiry',()=>{
 for(const state of ['valid','idle_expired','absolute_expired']){const s=valid();s.capability_manifest.lifetime_state=state;assert.equal(lifetime(s),state);}
 for(const [patch,code] of [[{companion_lifecycle_version:1},'helper_update_required'],[{capability_manifest_valid:false},'invalid_policy'],[{authorization_suspended:true},'authorization_revoked']])assert.throws(()=>lifetime({...valid(),...patch}),error=>error.issue.code===code&&error.issue.delivery==='not_dispatched');
});
test('permission loss and status inspection never dispatch actions or refresh policy authority',async t=>{
 const root=await mkdtemp(join(tmpdir(),'native-readiness-'));t.after(()=>rm(root,{recursive:true,force:true}));const path=join(root,'sock');let status=valid(),requests=[];
 const server=createServer(socket=>{socket.once('data',bytes=>{requests.push(JSON.parse(bytes.toString()));socket.end(JSON.stringify({ok:true,result:status})+'\n');});});await new Promise(r=>server.listen(path,r));t.after(()=>new Promise(r=>server.close(r)));
 const readiness=new NativeReadiness(path,'/unused/profile','/unused/bootstrap',{});
 assert.equal(await readiness.inspect(),'valid');status.macos_permissions.screen_recording=false;
 await assert.rejects(readiness.inspect(),e=>e.issue.code==='missing_macos_permission'&&e.issue.delivery==='not_dispatched');
 status.macos_permissions={};await assert.rejects(readiness.inspect(),e=>e.issue.code==='transport_failure');
 assert.deepEqual(requests,[{method:'authorization_status'},{method:'authorization_status'},{method:'authorization_status'}]);
});

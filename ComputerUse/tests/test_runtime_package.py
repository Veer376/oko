"""Exercise the frozen source package with synthetic input, never a desktop driver."""

import importlib.util
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location(
    "package_installer", ROOT / "scripts/install-upstream-runtime.py"
)
installer = importlib.util.module_from_spec(spec)
spec.loader.exec_module(installer)


class RuntimePackageTests(unittest.TestCase):
    def test_frozen_reference_worker_and_facade_agree(self):
        self.assertTrue((ROOT / "dist/runtime/runtime.js").is_file(), "Run npm run build first")
        with tempfile.TemporaryDirectory(prefix="oko-cua-package-") as temporary:
            stage = Path(temporary)
            installer.freeze(ROOT, stage)
            script = r'''
import assert from 'node:assert/strict';
import {Runtime} from './dist/runtime/runtime.js';
import {nativeDocumentation} from './dist/native/documentation.js';
const calls=[];
const runtime=new Runtime({async call(method,args,ctx) {
  calls.push(method);
  if(method==='get_app') return {handle:'fixture',pid:42,windowId:7,title:'Fixture',capabilities:{}};
  if(method==='get_app_state') return {state:{pid:42,window_id:7,elements:[{element_index:1,label:'Input'}]}};
  assert.equal(method,'type_text'); assert.equal(args.target,1);
  const result={effect:'suspected_noop',route:'accessibility',hint:'Inspect the field'};
  ctx.recordNativeCall({tool:'type_text',outcome:'completed',requestedDelivery:'background',result});
  return result;
}});
try {
  const first=await runtime.execute('await cua.rewriteDocumentation(); const app=await cua.getApp("fixture")');
  assert.equal(first.isError,undefined);
  assert.deepEqual(first.content,[{type:'text',text:nativeDocumentation}]);
  assert.deepEqual(calls,['get_app']);
  const next=await runtime.execute('const state=await app.getAXState({emit:false}); nodeRepl.write(state.elements[0].label); nodeRepl.write(await app.typeText("abc",1))');
  assert.equal(next.isError,undefined); assert.equal(next.content[0].text,'Input');
  assert.deepEqual(JSON.parse(next.content[1].text),next.structuredContent.nativeCalls[0].result);
  assert.deepEqual(calls,['get_app','get_app_state','type_text']);
  const cleared=await runtime.reset(); assert.equal(cleared.nativePending,0);
  const fresh=await runtime.execute('nodeRepl.write(typeof app)');
  assert.equal(fresh.content[0].text,'undefined');
} finally {await runtime.close();}
'''
            completed = subprocess.run(
                [shutil.which("node"), "--input-type=module", "-e", script],
                cwd=stage,
                capture_output=True,
                text=True,
                timeout=30,
            )
            self.assertEqual(completed.returncode, 0, completed.stderr)

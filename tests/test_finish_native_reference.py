import importlib.util,json,unittest
from pathlib import Path
p=Path(__file__).resolve().parents[1]/'scripts/finish-native-reference.py';s=importlib.util.spec_from_file_location('finish_reference',p);m=importlib.util.module_from_spec(s);s.loader.exec_module(m)
def call(code,id):return {'type':'response_item','timestamp':'2026-01-01T00:00:00Z','payload':{'namespace':'mcp__cua_repl','name':'js','type':'function_call','arguments':json.dumps({'code':code}),'call_id':id}}
def output(id):return {'type':'response_item','payload':{'type':'function_call_output','call_id':id}}
class ReceiptSelectionTests(unittest.TestCase):
 def test_waits_for_complete_exact_operation_and_setup(self):
  rows=[call('setup','s'),output('s'),call('operation','o')]
  self.assertIsNone(m.select_records(rows,'operation','setup',0))
  self.assertEqual(m.select_records(rows+[output('o')],'operation','setup',0),('o','s'))
  self.assertIsNone(m.select_records(rows+[output('other')],'operation','setup',0))
 def test_refuses_duplicate_attempts_and_prearm_calls(self):
  rows=[call('setup','s'),output('s'),call('operation','o'),output('o')]
  with self.assertRaisesRegex(ValueError,'Duplicate'):m.select_records(rows+[call('operation','again')],'operation','setup',0)
  self.assertIsNone(m.select_records(rows,'operation','setup',2000000000000))
 def test_setup_must_complete_before_operation_and_survive_explicit_reset(self):
  operation=[call('operation','o'),output('o')]
  self.assertIsNone(m.select_records(operation+[call('setup','s'),output('s')],'operation','setup',0))
  self.assertIsNone(m.select_records([call('setup','s'),*operation,output('s')],'operation','setup',0))
  reset={'type':'response_item','payload':{'namespace':'mcp__cua_repl','name':'js_reset','type':'function_call','call_id':'reset'}}
  rows=[call('setup','s'),output('s'),reset,*operation]
  self.assertIsNone(m.select_records(rows,'operation','setup',0))
  rows=[call('setup','s'),output('s'),reset,call('setup','fresh'),output('fresh'),*operation]
  self.assertEqual(m.select_records(rows,'operation','setup',0),('o','fresh'))

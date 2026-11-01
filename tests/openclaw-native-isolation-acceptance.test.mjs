import test from 'node:test';
import assert from 'node:assert/strict';
import {parseArguments,nativeCount,assertBrowserRefusal,assertNativeDispatchRecords} from '../scripts/openclaw-native-isolation-acceptance.mjs';
test('native isolation is opt-in and refuses duplicate/relative configuration',()=>{
 assert.throws(()=>parseArguments([]),e=>e.code==='explicit_run_required');
 assert.throws(()=>parseArguments(['--run','--driver','relative']),e=>e.code==='absolute_path_required');
 assert.throws(()=>parseArguments(['--run','--run']),e=>e.code==='duplicate_run');
 const args=parseArguments(['--run','--driver','/Applications/Driver.app/driver','--desktop-lease','/private/test/desktop']);assert.equal(args.driver,'/Applications/Driver.app/driver');assert.equal(args.desktopLease,'/private/test/desktop');
});
test('native output must be nonempty and correspond to its explicit probe marker',()=>{
 const result={content:[{type:'text',text:JSON.stringify({isolationProbe:'native-before',appCount:12})}],structuredContent:{nativeCalls:[{method:'list_apps',outcome:'completed'}]}};
 assert.equal(nativeCount(result,'native-before'),12);
 assert.throws(()=>nativeCount({...result,isError:true},'native-before'),e=>e.code==='native_inventory_failed');
 assert.throws(()=>nativeCount({...result,content:[{type:'text',text:JSON.stringify({isolationProbe:'native-before',appCount:0})}]},'native-before'),e=>e.code==='native_inventory_empty_or_unobserved');
 assert.throws(()=>nativeCount(result,'native-after'),e=>e.code==='native_inventory_empty_or_unobserved');
});
test('browser refusal must be observed and explicitly before dispatch',()=>{
 const result={isError:true,structuredContent:{error:{code:'execution_failed',phase:'readiness',delivery:'not_dispatched'},browserCalls:[{operation:'tabs',outcome:'refused'}]}};
 assert.deepEqual(assertBrowserRefusal(result),result.structuredContent.error);
 assert.throws(()=>assertBrowserRefusal({...result,isError:false}),e=>e.code==='browser_failure_not_no_dispatch');
 assert.throws(()=>assertBrowserRefusal({...result,structuredContent:{...result.structuredContent,error:{delivery:'unknown'}}}),e=>e.code==='browser_failure_not_no_dispatch');
 assert.throws(()=>assertBrowserRefusal({...result,structuredContent:{...result.structuredContent,browserCalls:[]}}),e=>e.code==='browser_operation_unobserved');
});

test('actual inventory proof requires two matching completed dispatch pairs on different cells',()=>{
 const records=[{event:'native_start',method:'list_apps',operationId:'before',execution:1},{event:'native_end',method:'list_apps',outcome:'completed',operationId:'before',execution:1},{event:'native_start',method:'list_apps',operationId:'after',execution:3},{event:'native_end',method:'list_apps',outcome:'completed',operationId:'after',execution:3}];
 assert.deepEqual(assertNativeDispatchRecords(records),{observedStarts:2,observedCompletedEnds:2,distinctExecutions:2});
 assert.throws(()=>assertNativeDispatchRecords([]),e=>e.code==='native_inventory_dispatch_unproven');
 assert.throws(()=>assertNativeDispatchRecords(records.slice(0,3)),e=>e.code==='native_inventory_dispatch_unproven');
 assert.throws(()=>assertNativeDispatchRecords(records.map(row=>({...row,execution:1}))),e=>e.code==='native_inventory_dispatch_unproven');
 assert.throws(()=>assertNativeDispatchRecords(records.map((row,i)=>i===3?{...row,operationId:'other'}:row)),e=>e.code==='native_inventory_dispatch_unproven');
});

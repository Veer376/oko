import test from 'node:test';
import assert from 'node:assert/strict';
import {DispatchDriver} from '../dist/dispatch-driver.js';
import {Runtime} from '../dist/runtime.js';
const context=records=>({operationId:'test',generation:1,signal:new AbortController().signal,recordNativeCall:record=>records.push(record)});
function fixture(){const calls=[];return {calls,driver:{async call(tool,args){calls.push({tool,args});return {text:'',raw:{},structured:{effect:'confirmed',route:'accessibility',delivery:{mode:'background'},text:'private contents',value:'secret'}};},async status(){return {running:true,text:''}},async ensureDaemon(){}}};}
test('immutable foreground denial blocks SDK activation/fallback before transport',async()=>{
 const {calls,driver}=fixture();const records=[];const fence=new DispatchDriver(driver,'deny');
 await assert.rejects(fence.run(context(records),()=>fence.call('click',{pid:1,window_id:2,delivery_mode:'foreground'})),/Foreground policy/);
 await assert.rejects(fence.run(context(records),()=>fence.call('bring_to_front',{pid:1,window_id:2})),/Foreground policy/);
 await assert.rejects(fence.run(context(records),()=>fence.call('select_text',{pid:1,window_id:2,text:'target'})),/Foreground policy/);
 assert.equal(calls.length,0);assert.deepEqual(records.map(r=>r.outcome),['refused','refused','refused']);
 const receipt=await fence.run(context(records),()=>fence.call('click',{pid:1,window_id:2,delivery_mode:'background'}));
 assert.equal(receipt.structured.effect,'confirmed');assert.equal(calls.length,1);
 assert.deepEqual(records[3],{tool:'click',outcome:'completed',requestedDelivery:'background',actualDelivery:'background',route:'accessibility',effect:'confirmed'});
});
test('route receipts survive MCP runtime completion without publishing native content',async t=>{
 const {driver}=fixture();const fence=new DispatchDriver(driver);
 const runtime=new Runtime({async call(method,args,dispatch){return fence.run(dispatch,()=>fence.call('click',{delivery_mode:'foreground',secret:'never publish'}));}});t.after(()=>runtime.close());
 const result=await runtime.execute('await cua.computer.click({app:"fixture",element_index:1})');
 assert.equal(result.isError,undefined);assert.equal(result.structuredContent.nativeCalls[0].requestedDelivery,'foreground');
 assert.equal(result.structuredContent.nativeCalls[0].actualDelivery,'background');
 assert.equal(JSON.stringify(result.structuredContent).includes('secret'),false);assert.equal(JSON.stringify(result.structuredContent).includes('private contents'),false);
});

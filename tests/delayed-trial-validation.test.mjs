import {test} from 'node:test';
import assert from 'node:assert/strict';
import {timingHealth,activationOutcome,backgroundFocusReady} from '../scripts/delayed-trial-validation.mjs';
function fixture(){return {sample:{elapsedMs:100,wallStart:1000500,wallEnd:1000600},trace:{id:'trial',reason:'requested',samplesDropped:0,eventsDropped:0,tickWorkDropped:0,heartbeatDropped:0,strictSamplingRequested:true,strictSamplingStopped:true,heartbeatStrict:true,heartbeatStopped:true,ownInputCounts:{},samples:Array.from({length:111},(_,i)=>({uptimeMs:i*20,wallMs:1000000+i*20,frontmostPid:123})),heartbeatUptimeMs:Array.from({length:221},(_,i)=>i*10)}};}
function health(f){return timingHealth(f.sample,f.trace,'trial',123);}
test('healthy monotonic trace brackets client action and 1500ms aftermath',()=>assert.equal(health(fixture()).valid,true));
for(const [name,change,reason] of [
 ['wall clock step',f=>{f.trace.samples[50].wallMs+=50;},'clock_discontinuity'],
 ['client clock disagreement',f=>{f.sample.elapsedMs=80;},'clock_discontinuity'],
 ['main sampling gap',f=>{f.trace.samples.splice(20,6);},'sampling_gaps'],
 ['heartbeat gap',f=>{f.trace.heartbeatUptimeMs.splice(20,15);},'sampling_gaps'],
 ['truncated aftermath',f=>{f.trace.samples=f.trace.samples.slice(0,60);},'observation_horizon'],
 ['wrong foreground',f=>{f.trace.samples[30].frontmostPid=456;},'foreground_precondition'],
 ['stale observation',f=>{f.trace.id='other';},'trace_integrity'],
 ['dropped record',f=>{f.trace.samplesDropped=1;},'trace_integrity'],
 ['unretired timer',f=>{f.trace.heartbeatStopped=false;},'timer_lifecycle'],
 ['sentinel input',f=>{f.trace.ownInputCounts.keyDown=1;},'sentinel_input'],
 ['nonfinite client timing',f=>{f.sample.elapsedMs=NaN;},'client_clock_schema'],
])test('rejects '+name,()=>{const f=fixture();change(f);const result=health(f);assert.equal(result.valid,false);assert.ok(result.failures.includes(reason));});

test('intended activation is an outcome when both fixture PIDs are explicitly permitted',()=>{
 const f=fixture();f.trace.samples[30].frontmostPid=456;
 assert.equal(timingHealth(f.sample,f.trace,'trial',123,{allowedForegroundPids:[123,456]}).valid,true);
 assert.equal(activationOutcome(f.trace,456).targetObservedForeground,true);
});
test('background measurement still rejects a third process',()=>{
 const f=fixture();f.trace.samples[30].frontmostPid=789;
 assert.equal(timingHealth(f.sample,f.trace,'trial',123,{allowedForegroundPids:[123,456]}).valid,false);
});

test('background freshness uses fixture milliseconds and sentinel seconds',()=>assert.equal(backgroundFocusReady({active:false,publishedAt:1000},{active:true,key:true,at:1},1100),true));
test('background readiness rejects stale or missing timestamps',()=>{
 assert.equal(backgroundFocusReady({active:false,publishedAt:1000},{active:true,key:true,at:1},1600),false);
 assert.equal(backgroundFocusReady({active:false},{active:true,key:true,at:1},1100),false);
});

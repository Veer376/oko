/** Validate measurements, independently of action success. Thresholds are fixed discovery preconditions. */
export function timingHealth(sample, trace, expectedID, expectedPid, options = {}) {
  const failures=[];
  const finite=x=>typeof x==='number'&&Number.isFinite(x);
  const samples=trace.samples??[], beats=trace.heartbeatUptimeMs??[];
  const gaps=values=>values.slice(1).map((v,i)=>v-values[i]);
  const times=samples.map(s=>s.uptimeMs), wall=samples.map(s=>s.wallMs);
  if(samples.length<20||beats.length<20||!times.every(finite)||!wall.every(finite)||!beats.every(finite)) failures.push('sample_schema');
  const mainGaps=gaps(times), beatGaps=gaps(beats);
  if(!mainGaps.every(g=>g>=0&&g<100)||!beatGaps.every(g=>g>=0&&g<100)) failures.push('sampling_gaps');
  if(trace.id!==expectedID||trace.reason!=='requested'||trace.samplesDropped!==0||trace.eventsDropped!==0||trace.tickWorkDropped!==0||trace.heartbeatDropped!==0) failures.push('trace_integrity');
  if(!trace.strictSamplingRequested||!trace.strictSamplingStopped||!trace.heartbeatStrict||!trace.heartbeatStopped) failures.push('timer_lifecycle');
  if(![sample.elapsedMs,sample.wallStart,sample.wallEnd].every(finite)||sample.elapsedMs<0) failures.push('client_clock_schema');
  const offsets=samples.map(s=>s.wallMs-s.uptimeMs),lo=Math.min(...offsets),hi=Math.max(...offsets);
  if(!finite(lo)||!finite(hi)||hi-lo>5||Math.abs(sample.wallEnd-sample.wallStart-sample.elapsedMs)>5) failures.push('clock_discontinuity');
  const start=[sample.wallStart-hi-1,sample.wallStart-lo+1],end=[sample.wallEnd-hi-1,sample.wallEnd-lo+1];
  if(!(times[0]<=start[0]&&times.at(-1)>=end[1]+1500&&beats[0]<=start[0]&&beats.at(-1)>=end[1]+1500)) failures.push('observation_horizon');
  const permitted=options.allowedForegroundPids??[expectedPid];
  if(samples.some(s=>!permitted.includes(s.frontmostPid))) failures.push('foreground_precondition');
  if(Object.values(trace.ownInputCounts??{}).some(n=>n!==0)) failures.push('sentinel_input');
  return {valid:failures.length===0,failures,clockOffsetSpreadMs:hi-lo,returnUptimeInterval:end,clientStartUptimeInterval:start,maxSampleGapMs:Math.max(...mainGaps),maxHeartbeatGapMs:Math.max(...beatGaps)};
}

/** Activation is an observed outcome; suppressed/delayed causality requires a positive control. */
export function activationOutcome(trace, targetPid) {
  const transitions=[];
  for(const s of trace.samples??[]) {
    if(!transitions.length||transitions.at(-1).pid!==s.frontmostPid) transitions.push({pid:s.frontmostPid,uptimeMs:s.uptimeMs});
  }
  return {targetObservedForeground:transitions.some(t=>t.pid===targetPid),transitions,
    targetActivationNotifications:(trace.events??[]).filter(e=>e.kind==='workspace:NSWorkspaceDidActivateApplicationNotification:pid:'+targetPid),
    causalAttribution:'unestablished; compare valid yielded/unyielded controls'};
}

/** The fixture publishes milliseconds; the sentinel publishes seconds. */
export function backgroundFocusReady(target, sentinel, nowMs) {
  const ages=[nowMs-target.publishedAt,nowMs-sentinel.at*1000];
  return target.active===false&&sentinel.active===true&&sentinel.key===true&&ages.every(age=>Number.isFinite(age)&&age>=0&&age<500);
}

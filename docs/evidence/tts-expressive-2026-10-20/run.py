import subprocess,time,json,threading,re,sys,datetime
from pathlib import Path
root=Path(__file__).parent;base=Path('/private/tmp/companion-tts-audition')
def snapshot(start,stage):
 result={'elapsedSeconds':time.monotonic()-start,'utc':datetime.datetime.now(datetime.timezone.utc).isoformat(),'stage':stage}
 try:
  raw=subprocess.check_output(['sysctl','kern.memorystatus_vm_pressure_level','vm.swapusage'],text=True,timeout=3)
  result['pressureLevel']=int(re.search(r'pressure_level:\s*(\d+)',raw)[1])
  result['swapUsedMiB']=float(re.search(r'used\s*=\s*([\d.]+)M',raw)[1])
  raw=subprocess.check_output(['vm_stat'],text=True,timeout=3)
  result['pageSize']=int(re.search(r'page size of (\d+)',raw)[1])
  for label,key in [('Pages occupied by compressor','compressorPages'),('Compressions','compressions'),('Decompressions','decompressions'),('Swapins','swapins'),('Swapouts','swapouts'),('Pageouts','pageouts')]:
   match=re.search(re.escape(label)+r':\s*(\d+)',raw)
   if match:result[key]=int(match[1])
 except Exception as exc:result['error']=type(exc).__name__
 return result
for model in ['pocket','kokoro','nano']:
 start=time.monotonic();stop=threading.Event();readings=[snapshot(start,'before')]
 def monitor():
  while not stop.wait(1):readings.append(snapshot(start,'running'))
 thread=threading.Thread(target=monitor);thread.start()
 python=base/('nano-env' if model=='nano' else 'pocket-env')/'bin/python'
 try:
  with (root/f'{model}-stdout.log').open('w') as out,(root/f'{model}-stderr.log').open('w') as err:
   result=subprocess.run([str(python),str(root/'measure.py'),model],stdout=out,stderr=err,timeout=180)
 finally:stop.set();thread.join()
 readings.append(snapshot(start,'exited'));time.sleep(3);readings.append(snapshot(start,'after3s'))
 data={'model':model,'returncode':result.returncode,'intervalSeconds':1,'samples':readings}
 (root/f'{model}-pressure.json').write_text(json.dumps(data,indent=2))
 print(model,'exit',result.returncode,'pressure',sorted(set(x.get('pressureLevel') for x in readings)),flush=True)
 if result.returncode:raise SystemExit(result.returncode)

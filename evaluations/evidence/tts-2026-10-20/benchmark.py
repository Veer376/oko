import os,sys,time,json,threading,ctypes,resource
os.environ['HF_HUB_OFFLINE']='1';os.environ['TRANSFORMERS_OFFLINE']='1';os.environ['TOKENIZERS_PARALLELISM']='false'
wire=sys.stdout;sys.stdout=sys.stderr
class Usage(ctypes.Structure):
 _fields_=[('uuid',ctypes.c_uint8*16)]+[(n,ctypes.c_uint64) for n in ['user','system','idle','interrupt','pageins','wired','resident','footprint','start','exit']]
lib=ctypes.CDLL('/usr/lib/libproc.dylib')
peak={'resident':0,'footprint':0};done=threading.Event()
def mem():
 u=Usage()
 if lib.proc_pid_rusage(os.getpid(),0,ctypes.byref(u))==0:return {'resident':u.resident,'footprint':u.footprint}
 return {}
def sample():
 while not done.wait(.02):
  for k,v in mem().items():peak[k]=max(peak[k],v)
threading.Thread(target=sample,daemon=True).start()
t0=time.monotonic()
import mlx.core as mx
import numpy as np
from mlx_audio.tts.utils import load_model
from importlib.metadata import version
model=load_model('/Users/aryaveer/.cache/huggingface/hub/models--mlx-community--chatterbox-turbo-4bit/snapshots/c63817725071d7b5269c7b558772d6e8cbf59cec',lazy=False)
mx.synchronize();load=time.monotonic()-t0;loaded=mem();mode=sys.argv[1]
texts=['I can help you compare these options and choose a reliable approach that keeps speech clear and memory use bounded.']
if mode=='fragments':texts=['I can help you compare these options and choose a reliable approach','to','keep speech clear and memory use bounded.']
results=[]
for trial in range(2):
 mx.random.seed(42+trial);mx.reset_peak_memory();started=time.monotonic();chunks=[];samples=0
 for phrase in texts:
  for result in model.generate(text=phrase,stream=mode!='batch',streaming_interval=(1.0 if mode=="stream1s" else .5),split_pattern=None):
   mx.eval(result.audio);audio=np.asarray(result.audio,dtype=np.float32).reshape(-1)
   chunks.append({'at':time.monotonic()-started,'samples':len(audio)});samples+=len(audio)
   del audio,result
 mx.synchronize();elapsed=time.monotonic()-started
 def simulated_stall(buffer):
  # Ideal PCM consumer; excludes native transport, devices and natural silence.
  play=None;end=0;gaps=0;worst=0;acc=0
  for chunk in chunks:
   dur=chunk['samples']/24000;at=chunk['at']
   if play is None:
    acc+=dur
    if acc>=buffer:play=at;end=at+acc
   else:
    if at>end:gap=at-end;gaps+=gap;worst=max(worst,gap)
    end=max(at,end)+dur
  return {'seconds':gaps,'worst':worst}
 results.append(dict(trial=trial,seconds=elapsed,audioSeconds=samples/24000,rtf=elapsed/(samples/24000),firstChunkSeconds=chunks[0]['at'],chunks=chunks,simulatedStall100ms=simulated_stall(.1),simulatedStall1s=simulated_stall(1),mlxPeakBytes=mx.get_peak_memory(),memory=mem()))
 mx.clear_cache()
done.set();wire.write(json.dumps(dict(mode=mode,mlxAudio=version('mlx-audio'),loadSeconds=load,loadedMemory=loaded,peakSampledBytes=peak,runs=results))+'\n');wire.flush()

import os,sys,time,json,threading,ctypes,wave,re,copy,contextlib
from pathlib import Path
root=Path('/private/tmp/companion-tts-audition');output=Path(__file__).parent;kind=sys.argv[1];wire=sys.stdout;sys.stdout=sys.stderr
os.environ['TOKENIZERS_PARALLELISM']='false';os.environ['OMP_NUM_THREADS']='4';os.environ['MKL_NUM_THREADS']='4';os.environ['PYTHONDONTWRITEBYTECODE']='1'
class Usage(ctypes.Structure):
 _fields_=[('uuid',ctypes.c_uint8*16)]+[(n,ctypes.c_uint64) for n in ['user','system','idle','interrupt','pageins','wired','resident','footprint','start','exit']]
lib=ctypes.CDLL('/usr/lib/libproc.dylib');peak={'resident':0,'footprint':0};stop=threading.Event();samples=[]
def memory():
 u=Usage()
 if lib.proc_pid_rusage(os.getpid(),0,ctypes.byref(u))!=0:raise RuntimeError('memory unavailable')
 return dict(resident=u.resident,footprint=u.footprint)
def sampler():
 while not stop.wait(.01):
  m=memory()
  for k,v in m.items():peak[k]=max(peak[k],v)
threading.Thread(target=sampler,daemon=True).start()
t0=time.monotonic()
import torch,numpy as np
from importlib.metadata import version
torch.set_num_threads(4);torch.set_num_interop_threads(1)
text=(output/'paragraph.txt').read_text().strip();phrases=re.split(r'(?<=[.!?])\s+',text)
if kind=='kokoro':
 from kokoro import KModel,KPipeline
 model=KModel(config=str(root/'kokoro-model/config.json'),model=str(root/'kokoro-model/kokoro-v1_0.pth')).eval().to('cpu')
 pipeline=KPipeline(lang_code='a',model=model,device='cpu')
 voice=str(root/'kokoro-model/voices/af_heart.pt');rate=24000
 def generate(phrase):
  for result in pipeline(phrase,voice=voice):yield result.audio
 package=version('kokoro');checkpoint='hexgrad/Kokoro-82M';voiceName='af_heart'
elif kind=='pocket':
 from pocket_tts import TTSModel
 model=TTSModel.load_model(language='english_2026-09_2')
 state=model.get_state_for_audio_prompt('alba');rate=model.sample_rate
 def generate(phrase):yield from model.generate_audio_stream(state,phrase)
 package=version('pocket-tts');checkpoint='english_2026-09_2';voiceName='alba preset'
elif kind=='nano':
 from chatterbox.tts_turbo import ChatterboxTurboTTS
 model=ChatterboxTurboTTS.from_local(root/'nano-model',device='cpu',nano=True);rate=model.sr
 def generate(phrase):yield model.generate(phrase)
 package=version('chatterbox-tts');checkpoint='ResembleAI/chatterbox-nano';voiceName='bundled conds.pt'
else:raise ValueError(kind)
load=time.monotonic()-t0;loaded=memory();runs=[]
for run in range(2):
 torch.manual_seed(123+run);np.random.seed(123+run);start=time.monotonic();frames=0;first=None;chunks=0
 filename=f'{kind}-{run+1}.wav'
 with wave.open(str(output/filename),'wb') as out:
  out.setnchannels(1);out.setsampwidth(2);out.setframerate(rate)
  with (contextlib.nullcontext() if kind == "pocket" else torch.inference_mode()):
   for phrase in phrases:
    for chunk in generate(phrase):
     audio=chunk.detach().cpu().float().numpy().reshape(-1)
     if not len(audio) or not np.isfinite(audio).all():raise ValueError('invalid audio')
     if first is None:first=time.monotonic()-start
     out.writeframes((np.clip(audio,-1,1)*32767).astype('<i2').tobytes());frames+=len(audio);chunks+=1
     del audio,chunk
 elapsed=time.monotonic()-start
 runs.append(dict(file=filename,firstAudioSeconds=first,generationSeconds=elapsed,audioSeconds=frames/rate,rtf=elapsed/(frames/rate),chunks=chunks,postRunMemoryBytes=memory()))
stop.set();result=dict(model=kind,checkpoint=checkpoint,packageVersion=package,torchVersion=torch.__version__,voice=voiceName,device='cpu',threads=4,loadSeconds=load,loadedMemoryBytes=loaded,peakSampledBytes=peak,runs=runs,paragraph=text)
(output/f'{kind}-metrics.json').write_text(json.dumps(result,indent=2));wire.write(json.dumps(result)+'\n');wire.flush()

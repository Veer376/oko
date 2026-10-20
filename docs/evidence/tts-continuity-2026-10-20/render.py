"""Opt-in offline fixed-text audition generator. Writes WAVs; does not play them.
Requires the documented cached development model/runtime; no downloads.
"""
import os,sys,time,json,wave
from pathlib import Path
os.environ['HF_HUB_OFFLINE']='1';os.environ['TRANSFORMERS_OFFLINE']='1';os.environ['TOKENIZERS_PARALLELISM']='false'
wire=sys.stdout;sys.stdout=sys.stderr
import mlx.core as mx
import numpy as np
from mlx_audio.tts.utils import load_model
root=Path('/private/tmp/companion-continuity-samples');root.mkdir(exist_ok=True)
plans=json.loads(Path(__file__).with_name('plans.json').read_text())
model=load_model('/Users/aryaveer/.cache/huggingface/hub/models--mlx-community--chatterbox-turbo-4bit/snapshots/c63817725071d7b5269c7b558772d6e8cbf59cec',lazy=False)
mx.synchronize();results=[]
batch = '--batch' in sys.argv
for sample in plans:
 for mode in (['batch'] if batch else ['before','after']):
  phrases = sample['after'] if batch else sample[mode]
  mx.random.seed(123);started=time.monotonic();samples=0
  path=root/(sample['name']+'-'+mode+'.wav')
  assert all(len(text)<=120 for text in phrases)
  with wave.open(str(path),'wb') as output:
   output.setnchannels(1);output.setsampwidth(2);output.setframerate(24000)
   for text in phrases:
    for result in model.generate(text=text,stream=not batch,streaming_interval=.5,split_pattern=None):
     mx.eval(result.audio);audio=np.asarray(result.audio,dtype=np.float32).reshape(-1)
     if not np.isfinite(audio).all():raise ValueError('invalid audio')
     output.writeframes((np.clip(audio,-1,1)*32767).astype('<i2').tobytes());samples+=len(audio)
     del audio,result
    mx.synchronize();mx.clear_cache()
  results.append(dict(sample=sample['name'],mode=mode,phrases=len(phrases),audioSeconds=samples/24000,generationSeconds=time.monotonic()-started,path=str(path)))
(root/'plans.json').write_text(json.dumps(plans,indent=2));(root/('batch-results.json' if batch else 'results.json')).write_text(json.dumps(results,indent=2));wire.write(json.dumps(results)+'\n');wire.flush()

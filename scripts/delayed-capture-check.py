#!/usr/bin/env python3
"""Decode original capture bytes and validate the lab marker against its target oracle."""
import argparse,base64,hashlib,json
from pathlib import Path
from PIL import Image
from observation_artifacts import image_identity
p=argparse.ArgumentParser(description=__doc__)
p.add_argument('receipt');p.add_argument('oracle');p.add_argument('destination')
a=p.parse_args();receipt=json.loads(Path(a.receipt).read_text());oracle=json.loads(Path(a.oracle).read_text())['delayedEffect']
images=[b for b in receipt.get('content',[]) if b['type']=='image']
assert not receipt.get('isError') and len(images)==1,'Need exactly one original capture'
raw=base64.b64decode(images[0]['data'],validate=True);assert 0<len(raw)<=20*1024*1024
out=Path(a.destination);out.mkdir(exist_ok=False)
path=out/'capture.bin';path.write_bytes(raw)
identity=image_identity(path,{'windows':[oracle]})
with Image.open(path) as image:
    assert image.format in ['PNG','JPEG'] and abs(image.width-oracle['frame']['width']*oracle['backingScale'])<=1 and abs(image.height-oracle['frame']['height']*oracle['backingScale'])<=1,'Thumbnail or mismatched window geometry'
assert identity['bits']==oracle['visualMarker']['bits'],'Wrong window or unreadable marker'
result={'valid':True,'dimensions':[identity['width'],identity['height']],'bits':identity['bits'],'sha256':hashlib.sha256(raw).hexdigest()}
(out/'validation.json').write_text(json.dumps(result,indent=2)+'\n')
print(json.dumps(result))

import base64,json,subprocess,tempfile,unittest
from pathlib import Path
from PIL import Image,ImageDraw
ROOT=Path(__file__).resolve().parents[1]
class CaptureCheck(unittest.TestCase):
    def run_case(self,fmt='PNG',small=False,wrong=False):
        with tempfile.TemporaryDirectory() as tmp:
            d=Path(tmp);bits=[1,1,0,1,0,0,0,1]
            oracle={'delayedEffect':{'frame':{'width':520,'height':312},'backingScale':2,'visualMarker':{'bits':bits,'frame':{'x':368,'y':254,'width':128,'height':12}}}}
            im=Image.new('RGB',(1040,624),'black');draw=ImageDraw.Draw(im)
            for i,b in enumerate(bits):
                draw.rectangle((736+i*32,92,736+(i+1)*32-1,115),fill=(255,25,38) if (b and not wrong) else (25,51,255))
            if small:im=im.resize((520,312))
            im.save(d/'image',format=fmt)
            (d/'receipt.json').write_text(json.dumps({'content':[{'type':'image','data':base64.b64encode((d/'image').read_bytes()).decode()}]}))
            (d/'oracle.json').write_text(json.dumps(oracle))
            p=subprocess.run(['python3',str(ROOT/'scripts/delayed-capture-check.py'),str(d/'receipt.json'),str(d/'oracle.json'),str(d/'capture')],capture_output=True,text=True)
            return p.returncode,p.stdout,p.stderr
    def test_png(self):self.assertEqual(self.run_case()[0],0)
    def test_jpeg(self):self.assertEqual(self.run_case('JPEG')[0],0)
    def test_thumbnail(self):self.assertNotEqual(self.run_case(small=True)[0],0)
    def test_wrong_window_marker(self):self.assertNotEqual(self.run_case(wrong=True)[0],0)
if __name__=='__main__':unittest.main()

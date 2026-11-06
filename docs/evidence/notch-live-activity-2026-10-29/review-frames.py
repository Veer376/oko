from pathlib import Path
from PIL import Image,ImageDraw,ImageFont
import json,collections
import sys
root=Path(sys.argv[1]);out=Path(sys.argv[2]);out.mkdir(parents=True,exist_ok=True)
g=json.loads((root/'frames.json').read_text())['samples'];s=json.loads((root/'compositor/frames.json').read_text())
rows=[];groups=collections.defaultdict(list)
for r in s['samples']:
 if 'file' not in r:continue
 before=[x for x in g if x['wallTime']<=r['wallTime']]
 q=before[-1] if before else g[0]
 im=Image.open(root/'compositor'/r['file']).convert('RGB')
 dark=[x for x in range(im.width) if max(im.getpixel((x,20)))<200]
 row=dict(r,phase=q['phase'],relativeTime=r['wallTime']-q['wallTime'])
 if dark:row.update(left=dark[0]/2,right=(dark[-1]+1)/2,width=(dark[-1]+1-dark[0])/2,center=(dark[-1]+1+dark[0])/4)
 # Foreground in the shoulders, excluding white capture backing and edge antialias.
 def count(area,amber=False):
  n=0
  for x in range(area[0],area[2]):
   for y in range(area[1],area[3]):
    a,b,c=im.getpixel((x,y))
    if amber:
     n+=a>150 and b>70 and a>b*1.10 and b>c*1.30
    else:n+=max(a,b,c)>80 and min(a,b,c)<245 and max(a,b,c)-min(a,b,c)>10 or 90<a<245 and abs(a-b)<12 and abs(b-c)<12
  return n
 row['leftForeground']=count((430,4,510,50));row['rightForeground']=count((780,4,860,50));row['rightAmber']=count((780,4,860,50),True)
 rows.append(row);groups[row['phase']].append(row)
(root/'pixel-geometry.json').write_text(json.dumps(rows,indent=2))
phases=[]
for r in g:
 if not phases or phases[-1][0]!=r['phase']:phases.append((r['phase'],r['wallTime']))
def at(phase,offset=.58):
 start=next(t for p,t in phases if p==phase); end=next((t for p,t in phases if t>start),g[-1]['wallTime']); target=min(start+offset,end-.025)
 rr=[r for r in rows if r['wallTime']<=target][-1]
 return rr,Image.open(root/'compositor'/rr['file']).convert('RGB')
font=ImageFont.truetype('/System/Library/Fonts/Menlo.ttc',14)
show=['working-enter','tool-terminal','tool-search','tool-image','rapid-tools-settled','access-burst','access-persistent','access-resolved','error-enter','error-exit','listening-enter','speaking-enter','speaking-exit','speaking-repeat-1','working-repeat-1','speaking-repeat-2','working-repeat-2','speaking-repeat-3','working-repeat-3']
contact=Image.new('RGB',(1340,112*len(show)),(238,241,245));draw=ImageDraw.Draw(contact)
for i,p in enumerate(show):
 rr,im=at(p)
 draw.text((16,i*112+5),p+' · '+rr['file'],font=font,fill=(30,33,40))
 contact.paste(im.crop((0,0,1280,80)),(30,i*112+28))
contact.save(out/'live-states-contact.png')
rapid=[]
start=next(t for p,t in phases if p=='rapid-tool-0')
for r in rows:
 if start<=r['wallTime']<start+.9:rapid.append(r)
rapid=rapid[::2]
contact=Image.new('RGB',(760,110*((len(rapid)+2)//3)),(238,241,245));draw=ImageDraw.Draw(contact)
for i,r in enumerate(rapid):
 im=Image.open(root/'compositor'/r['file']).convert('RGB').crop((776,0,872,64)).resize((192,128))
 # Keep original doubled crop explicitly labelled for review only.
 x=(i%3)*250;y=(i//3)*110
 draw.text((x+8,y+4),f"+{(r['wallTime']-start)*1000:.0f} ms",font=font,fill=(30,33,40))
 contact.paste(im.resize((144,96)),(x+50,y+23))
contact.save(out/'rapid-tool-glyphs-contact.png')
summary={}
for phase,a in groups.items():
 summary[phase]={'frames':len(a),'widthRange':[min(x['width'] for x in a),max(x['width'] for x in a)],'leftForegroundRange':[min(x['leftForeground'] for x in a),max(x['leftForeground'] for x in a)],'rightForegroundRange':[min(x['rightForeground'] for x in a),max(x['rightForeground'] for x in a)],'rightAmberRange':[min(x['rightAmber'] for x in a),max(x['rightAmber'] for x in a)]}
(out/'frame-summary.json').write_text(json.dumps({'statuses':len(s['samples']),'complete':len(rows),'errors':s['errors'],'phases':summary},indent=2))
for phase in show:
 r,_=at(phase)
 print(phase,r['file'],r['width'],r['leftForeground'],r['rightForeground'],r['rightAmber'])

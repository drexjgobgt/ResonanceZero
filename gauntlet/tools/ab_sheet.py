# usage: py -3 ab_sheet.py <set> <out.jpg> "<name@ms ...>" "<name@ms ...>"  -> picks ~1.9 s into each shot, stacks arms as rows
import sys,glob,os,re
from PIL import Image
s,out,*arms=sys.argv[1:]
root=r"D:\Resonanze Zero\gauntlet\captures\%s\_raw"%s
fr=sorted((int(re.search(r't_(\d+)',f).group(1)),f) for f in glob.glob(root+r'\t_*.png'))
rows=[]
for ai,arm in enumerate(arms):
    row=[]
    for i,t in enumerate(arm.split()):
        n,ms=t.split('@'); want=int(ms)+1900
        f=min(fr,key=lambda x:abs(x[0]-want))
        d=os.path.join(os.path.dirname(root),'arm%d'%ai); os.makedirs(d,exist_ok=True)
        im=Image.open(f[1]).convert('RGB'); im.save(os.path.join(d,'%02d_%s.png'%(i,n))); row.append(im)
    rows.append(row)
W=760; H=int(W*rows[0][0].height/rows[0][0].width)
c=Image.new('RGB',(W*len(rows),H*max(map(len,rows))))
for a,row in enumerate(rows):
    for i,im in enumerate(row): c.paste(im.resize((W,H)),(a*W,i*H))
c.save(out,quality=88); print(c.size,rows[0][0].size)

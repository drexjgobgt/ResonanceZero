# usage: py -3 burst_pick.py <burst_dir>  -> prints per-frame mean luma and diff vs first frame, to find event frames
import os, sys
from PIL import Image, ImageChops, ImageStat
d = sys.argv[1]
fs = sorted(f for f in os.listdir(d) if f.startswith("burst_"))
base = Image.open(os.path.join(d, fs[0])).convert("L").resize((192, 80))
for f in fs:
    im = Image.open(os.path.join(d, f)).convert("L").resize((192, 80))
    diff = ImageStat.Stat(ImageChops.difference(im, base)).mean[0]
    print(f, round(ImageStat.Stat(im).mean[0], 1), round(diff, 1))

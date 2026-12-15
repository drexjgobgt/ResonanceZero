# usage: py -3 pick_scare.py <set> <scare_unixms> [offsets_ms...]
# Copies the raw frame nearest each offset after the scare trigger to captures/<set>/NN_t<offset>.png.
import os, shutil, sys
root = os.path.join(os.path.dirname(__file__), "..", "captures", sys.argv[1])
raw = os.path.join(root, "_raw")
t0 = int(sys.argv[2])
offs = [int(x) for x in sys.argv[3:]] or [150, 300, 550, 800, 1100, 1450]
frames = sorted((int(f[2:-4]), f) for f in os.listdir(raw) if f.startswith("t_"))
for i, o in enumerate(offs):
    t, f = min(frames, key=lambda x: abs(x[0] - (t0 + o)))
    shutil.copy(os.path.join(raw, f), os.path.join(root, "%02d_t%04d.png" % (i, o)))
    print("%02d_t%04d off=%+dms" % (i, o, t - t0 - o))
shutil.rmtree(raw)

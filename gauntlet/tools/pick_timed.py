# usage: py -3 pick_timed.py <set> "<server log>"
# The server log lines look like "spawn_corridor@1765800000123 cam=(...)". For each shot it copies the raw
# frame closest to (shot start + 1800 ms) to captures/<set>/NN_<name>.png, then deletes captures/<set>/_raw.
import os, re, shutil, sys

root = os.path.join(os.path.dirname(__file__), "..", "captures", sys.argv[1])
raw = os.path.join(root, "_raw")
frames = sorted((int(f[2:-4]), f) for f in os.listdir(raw) if f.startswith("t_"))
shots = re.findall(r"(\w+)@(\d+)", sys.argv[2])
for i, (name, ms) in enumerate(shots):
    want = int(ms) + 1800
    t, f = min(frames, key=lambda x: abs(x[0] - want))
    shutil.copy(os.path.join(raw, f), os.path.join(root, "%02d_%s.png" % (i, name)))
    print("%02d_%s  off=%+dms" % (i, name, t - want))
shutil.rmtree(raw)

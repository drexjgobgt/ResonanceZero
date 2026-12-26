# Builds a blind judge packet.
# usage: py -3 make_packet.py <packet_name> <best_dir> <cand_dir> <keys_dir> <ref1.jpg> [ref2.jpg ...]
# Writes gauntlet/judge/<packet_name>/:
#   A.jpg, B.jpg      -> contact sheets of best and candidate, order randomised (ratchet gate)
#   X.jpg, Y.jpg      -> one of our candidate frames and one reference frame, order randomised (bar gate)
#   pairs/NN_A.png, pairs/NN_B.png -> per-shot full frames in the same A/B order
# The key (which letter is which) goes to <keys_dir>/<packet_name>.json, outside the judge's folder.
import json, os, random, shutil, subprocess, sys

MAX = int(os.environ.get("RZ_FRAMES", 6))  # up to 8 frames per sheet
name, best, cand, keys = sys.argv[1:5]
refs = sys.argv[5:]
root = os.path.join(r"D:\Resonanze Zero\gauntlet\judge", name)
shutil.rmtree(root, ignore_errors=True)
os.makedirs(os.path.join(root, "pairs"))


def sheet(d, out):
    files = sorted(f for f in os.listdir(d) if f.endswith(".png"))[:MAX]
    args = ["ffmpeg", "-loglevel", "error", "-y"]
    for f in files:
        args += ["-i", os.path.join(d, f)]
    n = len(files)
    chains = "".join(f"[{i}]scale=640:360:force_original_aspect_ratio=decrease,pad=640:360:-1:-1[s{i}];" for i in range(n))
    if n == 8:
        fc = chains + "[s0][s1][s2][s3]hstack=4[t];[s4][s5][s6][s7]hstack=4[u];[t][u]vstack"
    elif n == 6:
        fc = chains + "[s0][s1][s2]hstack=3[t];[s3][s4][s5]hstack=3[u];[t][u]vstack"
    else:
        fc = chains + "".join(f"[s{i}]" for i in range(n)) + f"hstack={n}"
    subprocess.run(args + ["-filter_complex", fc, out], check=True)
    return files


ab = [("best", best), ("cand", cand)]
random.shuffle(ab)
key = {"A": ab[0][0], "B": ab[1][0]}
for letter, (_, d) in zip("AB", ab):
    sheet(d, os.path.join(root, f"{letter}.jpg"))
    for f in sorted(x for x in os.listdir(d) if x.endswith(".png"))[:MAX]:
        idx = f.split("_")[0]
        shutil.copy(os.path.join(d, f), os.path.join(root, "pairs", f"{idx}_{letter}.png"))

if refs:
    ref = random.choice(refs)
    cand_frames = sorted(x for x in os.listdir(cand) if x.endswith(".png"))
    ours = os.path.join(cand, random.choice(cand_frames))
    xy = [("ours", ours), ("ref", ref)]
    random.shuffle(xy)
    for letter, (_, p) in zip("XY", xy):
        subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", p, "-vf", "scale=1280:-2",
                        os.path.join(root, f"{letter}.jpg")], check=True)
    key.update({"X": xy[0][0], "Y": xy[1][0], "ours_file": ours, "ref_file": ref})

os.makedirs(keys, exist_ok=True)
json.dump(key, open(os.path.join(keys, name + ".json"), "w"), indent=1)
print("packet", root)

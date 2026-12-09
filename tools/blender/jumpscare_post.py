# Post-process Blender jumpscare frames: chromatic aberration, film grain, vignette, scanlines.
# Usage: py -I jumpscare_post.py <in_dir> <out_dir>
import sys, os, numpy as np
from PIL import Image
src, dst = sys.argv[1], sys.argv[2]; os.makedirs(dst, exist_ok=True)
rng = np.random.default_rng(13)
for i, name in enumerate(sorted(f for f in os.listdir(src) if f.endswith(".png"))):
    a = np.asarray(Image.open(os.path.join(src, name)).convert("RGB"), float) / 255
    h, w, _ = a.shape
    k = 2 + (i % 3) * 2  # chromatic offset grows/jitters per frame
    out = a.copy()
    out[..., 0] = np.roll(a[..., 0], k, axis=1)
    out[..., 2] = np.roll(a[..., 2], -k, axis=1)
    yy, xx = np.mgrid[0:h, 0:w]
    r = np.sqrt(((xx - w/2) / (w/2))**2 + ((yy - h/2) / (h/2))**2)
    vig = 1 - np.clip((r - 0.55) / 0.75, 0, 1)**1.5 * 0.85
    out *= vig[..., None]
    out[..., 0] *= 1.06; out[..., 2] *= 0.96            # faint warm/blood cast
    out += rng.normal(0, 0.035, (h, w, 1))               # film grain
    out[::3] *= 0.93                                      # scanlines
    Image.fromarray((np.clip(out, 0, 1) * 255).astype(np.uint8)).save(os.path.join(dst, name), optimize=True)
    print("post", name)

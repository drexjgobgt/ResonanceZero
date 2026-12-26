"""Stage 3 (plain python + numpy): bake maps straight from the sculpt field, one worker per part. args: cache_dir size"""
import sys, os, time, numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import echo_field as ef
from echo_field import ss, noise, fbm, vein, J
from multiprocessing import Pool
C, SZ = sys.argv[1], int(sys.argv[2])
c3 = lambda *a: np.array(a, np.float32)


def raster(uv, pad=.75):
    """texel -> triangle, barycentrics. Triangles are grown a little so island borders are covered."""
    tri = np.full((SZ, SZ), -1, np.int32); bc = np.zeros((SZ, SZ, 3), np.float32); best = np.full((SZ, SZ), -9., np.float32)
    U = uv.reshape(-1, 3, 2) * [SZ, SZ] - .5
    for i, (a, b, c) in enumerate(U):
        x0, y0 = np.floor(np.minimum(np.minimum(a, b), c) - 1).astype(int); x1, y1 = np.ceil(np.maximum(np.maximum(a, b), c) + 1).astype(int)
        x0, y0 = max(x0, 0), max(y0, 0); x1, y1 = min(x1, SZ - 1), min(y1, SZ - 1)
        X, Y = np.meshgrid(np.arange(x0, x1 + 1), np.arange(y0, y1 + 1)); D = (b[1] - c[1]) * (a[0] - c[0]) + (c[0] - b[0]) * (a[1] - c[1])
        if abs(D) < 1e-9: continue
        l0 = ((b[1] - c[1]) * (X - c[0]) + (c[0] - b[0]) * (Y - c[1])) / D; l1 = ((c[1] - a[1]) * (X - c[0]) + (a[0] - c[0]) * (Y - c[1])) / D; l2 = 1 - l0 - l1
        e = np.array([np.hypot(*(b - c)), np.hypot(*(a - c)), np.hypot(*(a - b))]) / abs(D)            # px -> barycentric
        m = np.minimum(np.minimum(l0 / e[0], l1 / e[1]), l2 / e[2]); s = (slice(y0, y1 + 1), slice(x0, x1 + 1))
        ok = (m > -pad) & (np.minimum(m, 0) > np.minimum(best[s], 0) - (tri[s] < 0) * 9) & ((tri[s] < 0) | (best[s] < 0))
        best[s] = np.where(ok, m, best[s]); tri[s] = np.where(ok, i, tri[s]); bc[s] = np.where(ok[..., None], np.stack([l0, l1, l2], -1), bc[s])
    return tri, bc


def shade(part, f, p, n, ao, td):
    N = J["Neck"]; m = lambda a, b, t: a * (1 - t[:, None]) + b * t[:, None]
    x, y, z = p.T; ax = np.abs(x)
    big = fbm(p, .9, 3, 50); mid = fbm(p, 3.2, 3, 60); fine = fbm(p, 14, 2, 70)
    col = np.broadcast_to(c3(.500, .475, .445), p.shape).copy()                                           # cold candle-wax skin
    col = m(col, c3(.255, .265, .290), ss(big + .35 * mid, -.10, .32) * .88)                              # bloodless blue-grey
    col = m(col, c3(.40, .285, .275), ss(fbm(p, 1.6, 3, 90), .10, .5) * .55)                             # raw blotches
    col = m(col, c3(.215, .19, .18), ss(mid + .5 * fine, .08, .5) * .60)                                 # liver spots, grime
    v = vein(p) ; col = m(col, c3(.165, .135, .185), v * .55); col = m(col, c3(.23, .185, .225), ss(vein(p, 1.5, 0., .20), 0, 1) * .22)
    # blood settles into the extremities: hands and feet go dark
    arm = (ax > .95) & (y < 5.2) | part.startswith(("farm", "claws")); hand = np.where(arm, 1 - ss(y + .25 * mid, 2.1, 4.1), 0)
    legd = np.where(~arm, 1 - ss(y + .2 * mid, .15, 1.9), 0) if part[:-1] in ("shin", "foot", "thigh") else 0 * y
    col = m(col, c3(.150, .112, .118), np.maximum(hand * .60, legd * .55))
    rough = .46 + .10 * fine + .05 * mid; wet = ss(fbm(p, (2.2, .7, 2.2), 3, 120), -.05, .4); rough -= .20 * wet
    st = ss(noise(p, (8, .9, 8), 33), .25, .6) * ss(noise(p, .8, 77), -.2, .4)                          # damp runs down the body
    col = m(col, c3(.17, .125, .12), st * .42); rough -= .12 * st
    if part in ("head", "jaw"):
        q = p - N.astype(np.float32); front = q[:, 2] < -.2
        for so in ef.SOCK:
            r = np.hypot((q[:, 0] - so[0] * .97) / .95, (q[:, 1] - so[1]) / 1.12); k = (1 - ss(r + .10 * mid, .03, .24)) * front
            col = m(col, c3(.20, .155, .165), k * .62); rough = rough * (1 - k) + .42 * k
            run = (1 - ss(np.abs(q[:, 0] - so[0] * (1.02 + .4 * (so[1] - q[:, 1])) + .02 * noise(p, 5, 9)), .005, .05)) * (q[:, 1] < so[1]) * (q[:, 1] > -.02) * front   # old damp tracks
            col = m(col, c3(.13, .09, .095), run * .34); rough -= .10 * run
        lip = 1 - ss(np.abs(q[:, 1] + .06 + .5 * np.maximum(np.abs(q[:, 0]) - .1, 0)), .03, .16); lip = lip * (q[:, 2] < -.15)
        col = m(col, c3(.185, .135, .14), lip * .60)
        if "lip" in td: k = 1 - ss(td["lip"], .0, .022); col = m(col, c3(.150, .100, .105), k * .72); rough -= .14 * k
        if "ear" in td:
            k = (1 - ss(td["ear"], .02, .05)); inn = 1 - ss(td["earin"], -.005, .05)
            col = m(col, c3(.40, .325, .305), k * .30); col = m(col, c3(.19, .125, .125), inn * (.30 + .3 * ss(-mid, -.3, .3))); rough = rough - .04 * inn
            col = m(col, c3(.50, .43, .40), k * ss(ao, .55, .95) * (1 - inn) * .45)
            ev = ss(vein(p * 1.7, 2.2, 5., .10), 0, 1) * np.maximum(k, inn); col = m(col, c3(.17, .10, .115), ev * .55)
        k = (1 - ss(td["mouth"], .0, .035)); col = m(col, c3(.060, .020, .024), k * .96); rough = rough * (1 - k) + .16 * k
        if "tongue" in td: k = (1 - ss(td["tongue"], .0, .02)); col = m(col, c3(.17, .070, .078), k * .9); rough = rough * (1 - k) + .13 * k
        k = 1 - ss(td["teeth"], .002, .010); tip = ss(np.abs(q[:, 1] + .09), .0, .16)
        th = m(np.broadcast_to(c3(.44, .42, .375), p.shape), c3(.105, .085, .075), np.clip(tip * .75 + .35 * ss(fine, 0, .5), 0, 1)); col = col * (1 - k[:, None]) + th * k[:, None]; rough = rough * (1 - k) + .42 * k
    if part.startswith("foot"): col = np.maximum(col, c3(.20, .160, .158) * (1 + .5 * mid)[:, None])
    if "nail" in td: k = 1 - ss(td["nail"], .001, .007); col = m(col, c3(.075, .058, .052), k); rough = rough * (1 - k) + .24 * k
    dark = np.clip(ao, 0, 1); col = m(col * c3(.40, .27, .285), col, ss(dark, .05, .85)); col *= (.42 + .58 * ss(dark, 0, .6))[:, None]
    rough -= .08 * (1 - dark)
    return np.clip(col * (1 + .10 * fine)[:, None], .012, .95), np.clip(rough, .10, .85)


def bake(job):
    part, k0, K = job; t0 = time.time(); d = np.load(os.path.join(C, f"uv_{part}.npz")); f = ef.build(part); tri, bc = raster(d["uv"]); ys, xs = np.nonzero(tri >= 0); T = tri[ys, xs]; w = bc[ys, xs]; sel = slice(k0, None, K); ys, xs, T, w = ys[sel], xs[sel], T[sel], w[sel]
    it = lambda a: (a.reshape(-1, 3, 3)[T] * w[..., None]).sum(1).astype(np.float32); nz = lambda a: a / np.maximum(np.linalg.norm(a, axis=1), 1e-9)[:, None]
    p = it(d["p"]); n = nz(it(d["n"])); t = it(d["t"]); t = nz(t - n * (t * n).sum(1)[:, None]); b = np.cross(n, t) * d["s"].reshape(-1, 3)[T][:, :1]; cap = d["cap"][T]
    N = len(p); tags = ("teeth", "nail", "mouth", "membrane", "ear", "earin", "lip", "tongue"); have = [x for x in tags if any(q[5] == x for q in f.prims)]
    col = np.zeros((N, 3), np.float32); ro = np.zeros(N, np.float32); nt = np.zeros((N, 3), np.float32); aoo = np.zeros(N, np.float32)
    for s in np.array_split(np.arange(N), N // 60000 + 1):
        P, M, cp = p[s], n[s], cap[s]
        for _ in range(3):                        # slide along the low-poly normal onto the sculpt
            P = P - M * np.clip(f(P, 1, cut=False), -.02, .02)[:, None] * (~cp)[:, None]
        g = np.where(cp[:, None], M, f.grad(P, .0035, 2, cut=False)); bad = (g * M).sum(1) < .15; g[bad] = M[bad]
        a = 0
        for h, k in ((.03, .30), (.08, .30), (.18, .25), (.34, .15)): a = a + k * np.clip(f(P + M * np.float32(h), 1, cut=False, margin=.4) / h, 0, 1)
        a = np.where(cp, .7, a); dd, td = f(P, 1, tags=have or ("none",), cut=False); td = {k: td[k] for k in have}
        for k in ("mouth", "teeth"): td.setdefault(k, np.full(len(P), .3, np.float32))
        col[s], ro[s] = shade(part, f, P, M, a, td); aoo[s] = a
        nt[s] = np.stack([(g * t[s]).sum(1), (g * b[s]).sum(1), (g * M).sum(1)], 1)
    if (nt[:, 2] < .15).mean() > .01: print(f"S3 WARN {part} texels {N} flipped {int(((nt[:,2])<.15).sum())} {time.time()-t0:.1f}s", flush=True)
    return ys, xs, col, ro, nz(nt), aoo


if __name__ == "__main__":
    from PIL import Image
    SPL = dict(torso=9, head=8, jaw=2, clawsL=2, clawsR=2); jobs = [(p, k, SPL.get(p, 1)) for p in ("torso", "head", "jaw") + tuple(x for x in ef.PARTS if x not in ("torso", "head", "jaw")) for k in range(SPL.get(p, 1))]
    with Pool(9) as pool: res = pool.map(bake, jobs, chunksize=1)
    img = np.zeros((SZ, SZ, 8), np.float32); hit = np.zeros((SZ, SZ), bool)
    for ys, xs, col, ro, nt, ao in res: img[ys, xs] = np.concatenate([col, ro[:, None], nt, ao[:, None]], 1); hit[ys, xs] = True
    cov = hit.mean()
    for _ in range(10):                           # bleed outwards so mips do not pull in black
        s = np.zeros_like(img); c = np.zeros((SZ, SZ), np.float32)
        for dy, dx in ((0, 1), (1, 0), (0, -1), (-1, 0), (1, 1), (-1, -1), (1, -1), (-1, 1)):
            h = np.roll(hit, (dy, dx), (0, 1)); s += np.roll(img, (dy, dx), (0, 1)) * h[..., None]; c += h
        m = ~hit & (c > 0); img[m] = s[m] / c[m][:, None]; hit |= m
    img[~hit] = [.3, .26, .25, .4, 0, 0, 1, 1]; img = img[::-1]
    out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "textures"); u8 = lambda a: (np.clip(a, 0, 1) * 255 + .5).astype(np.uint8)
    n = img[..., 4:7]; n = n / np.maximum(np.linalg.norm(n, axis=-1, keepdims=True), 1e-6)
    Image.fromarray(u8(img[..., :3])).save(os.path.join(out, "echo_color.png")); Image.fromarray(u8(img[..., 3])).save(os.path.join(out, "echo_roughness.png")); Image.fromarray(u8(n * .5 + .5)).save(os.path.join(out, "echo_normal.png"))
    print(f"S3 done coverage {cov:.3f} mean colour {img[..., :3].mean((0, 1)).round(3)}")

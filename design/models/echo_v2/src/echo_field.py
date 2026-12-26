"""Echo v2 sculpt: implicit-surface anatomy (pure numpy, no bpy).

Coordinates: Roblox axes in studs, sole at y = 0, front = -Z, "L" suffix = +X (same quirk as rig v3).
HRP space = (x, y - GROUND, z) with GROUND = 4.64 (rig v3 sole is at HRP y -4.64).
"""
import numpy as np

GROUND = 4.64
F = np.float32
V = lambda *a: np.array(a, float)

# joints: sole at y = 0
J = {
    "Neck": V(0, 7.82, -.68), "Pelvis": V(0, 5.00, .06),
    "ShoulderL": V(.98, 7.12, -.12), "ShoulderR": V(-.98, 7.02, -.14),
    "ElbowL": V(1.27, 5.36, .08), "ElbowR": V(-1.26, 5.26, .06),
    "WristL": V(1.36, 3.05, -.04), "WristR": V(-1.38, 2.74, -.06),
    "HipL": V(.36, 4.19, .02), "HipR": V(-.36, 4.19, .02),
    "KneeL": V(.42, 2.28, .02), "KneeR": V(-.42, 2.28, .02),
    "AnkleL": V(.42, .36, .02), "AnkleR": V(-.42, .36, .02),
}
J["Jaw"] = J["Neck"] + V(0, .10, -.16)

PARTS = ["head", "jaw", "torso", "pelvis"] + [p + s for p in ("uarm", "farm", "claws", "thigh", "shin", "foot") for s in "LR"]

# ---------------------------------------------------------------- noise
_r = np.random.RandomState(7)
_perm = np.concatenate([_r.permutation(256)] * 3).astype(np.int32)
_g = _r.normal(size=(256, 3)); _g = (_g / np.linalg.norm(_g, axis=1)[:, None]).astype(F)


def noise(P, f=1.0, off=0.0):
    """gradient noise, about -1..1"""
    q = P.astype(F) * np.asarray(f, F) + F(off + 100.0)
    i = np.floor(q).astype(np.int32); t = q - i; i &= 255
    u = t * t * t * (t * (t * 6 - 15) + 10)
    out = 0
    for a in (0, 1):
        for b in (0, 1):
            for c in (0, 1):
                h = _perm[_perm[_perm[i[:, 0] + a] + i[:, 1] + b] + i[:, 2] + c]
                g = _g[h]
                d = g[:, 0] * (t[:, 0] - a) + g[:, 1] * (t[:, 1] - b) + g[:, 2] * (t[:, 2] - c)
                w = (u[:, 0] if a else 1 - u[:, 0]) * (u[:, 1] if b else 1 - u[:, 1]) * (u[:, 2] if c else 1 - u[:, 2])
                out = out + d * w
    return out * 1.5


def fbm(P, f, n=3, off=0.0):
    s = 0; a = 1.0; t = 0
    for k in range(n):
        s = s + a * noise(P, np.asarray(f) * 2.03 ** k, off + 17.3 * k); t += a; a *= .5
    return s / t


def ss(x, a, b):
    t = np.clip((x - a) / (b - a), 0, 1); return t * t * (3 - 2 * t)


# ---------------------------------------------------------------- primitives
def smin(a, b, k):
    h = np.maximum(k - np.abs(a - b), 0) / k
    return np.minimum(a, b) - h * h * k * .25


def smax(a, b, k):
    return -smin(-a, -b, k)


def resample(pts, rad, n):
    pts = np.asarray(pts, float); rad = np.asarray(rad, float)
    if len(pts) < 3 or n <= 1:
        return pts, rad
    e = np.vstack([2 * pts[0] - pts[1], pts, 2 * pts[-1] - pts[-2]])
    P, R = [], []
    for i in range(len(pts) - 1):
        p0, p1, p2, p3 = e[i:i + 4]
        for t in np.arange(n) / n:
            P.append(.5 * (2 * p1 + (p2 - p0) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t * t + (3 * p1 - p0 - 3 * p2 + p3) * t ** 3))
            s = t * t * (3 - 2 * t); R.append(rad[i] * (1 - s) + rad[i + 1] * s)
    P.append(pts[-1]); R.append(rad[-1])
    return np.array(P), np.array(R)


class Field:
    def __init__(self):
        self.prims = []; self.cuts = []; self.detail = None; self.floor = False

    def _add(self, fn, lo, hi, k, op, tag):
        self.prims.append((fn, np.asarray(lo, F), np.asarray(hi, F), k, op, tag))

    def chain(self, pts, rad, k=.05, op=1, tag=None, n=4, flat=None):
        """tapered tube through pts. flat = (axis, factor > 1 squashes along that axis)"""
        P, R = resample(pts, np.broadcast_to(rad, len(pts)), n); P = P.astype(F); R = R.astype(F)

        def fn(Q):
            d = None
            for a, b, r1, r2 in zip(P[:-1], P[1:], R[:-1], R[1:]):
                ba = b - a; pa = Q - a
                t = np.clip((pa @ ba) / max(ba @ ba, 1e-9), 0, 1)
                w = pa - t[:, None] * ba
                if flat is not None:
                    ax = np.asarray(flat[0], F); w = w + (flat[1] - 1) * (w @ ax)[:, None] * ax
                e = np.sqrt(np.einsum("ij,ij->i", w, w)) - (r1 + (r2 - r1) * t)
                d = e if d is None else np.minimum(d, e)
            return d
        m = R.max(); self._add(fn, P.min(0) - m, P.max(0) + m, k, op, tag)

    def ell(self, c, r, k=.05, op=1, tag=None, ax=None):
        c = np.asarray(c, F); r = np.asarray(np.broadcast_to(r, 3), F)
        A = None if ax is None else np.asarray(ax, F)      # rows = local axes

        def fn(Q):
            q = Q - c
            if A is not None: q = q @ A.T
            k0 = np.sqrt(((q / r) ** 2).sum(1)); k1 = np.sqrt(((q / (r * r)) ** 2).sum(1))
            return np.where(k0 < 1e-4, -r.min(), k0 * (k0 - 1) / np.maximum(k1, 1e-6))
        m = r if A is None else np.sqrt(((A * r[:, None]) ** 2).sum(0))
        self._add(fn, c - m, c + m, k, op, tag)

    def cut(self, o, dirn, r, rx=None):
        """keep the side opposite dirn plus a rounded cap (ellipsoid, long in x) around the joint o"""
        d = np.asarray(dirn, float); self.cuts.append((np.asarray(o, F), (d / np.linalg.norm(d)).astype(F), F(r), F(rx or r)))

    def __call__(self, P, detail=2, tags=None, margin=.3, cut=True):
        P = np.asarray(P, F); n = len(P)
        d = np.full(n, F(margin)); td = {t: np.full(n, F(margin)) for t in (tags or ())}
        for fn, lo, hi, k, op, tag in self.prims:
            m = margin if op > 0 else max(k, .02) * 1.05
            idx = np.nonzero(np.all((P > lo - m) & (P < hi + m), 1))[0]
            if not len(idx): continue
            e = fn(P[idx]).astype(F)
            d[idx] = smin(d[idx], e, k) if op > 0 else smax(d[idx], -e, k)
            if tag in td: td[tag][idx] = np.minimum(td[tag][idx], e)
        if detail and self.detail is not None:
            near = np.nonzero(np.abs(d) < .12)[0]
            if len(near): d[near] -= self.detail(P[near], detail).astype(F)
        for o, dr, r, rx in (self.cuts if cut else ()):
            q = P - o; h = q @ dr - F(.016)
            q = q / np.array([rx / r, 1, 1], F)
            d = smax(d, np.minimum(h, np.sqrt((q * q).sum(1)) - r), .006)
        if self.floor: d = smax(d, .0 - P[:, 1], .03)
        return (d, td) if tags else d

    def grad(self, P, e=.004, detail=2, cut=True):
        g = 0
        for s in ((1, 1, 1), (1, -1, -1), (-1, 1, -1), (-1, -1, 1)):
            s = np.asarray(s, F); g = g + s * self(P + s * F(e), detail, cut=cut)[:, None]
        return g / np.maximum(np.linalg.norm(g, axis=1), 1e-9)[:, None]

    def bounds(self):
        a = [p for p in self.prims if p[4] > 0]; L, U = [], []
        for p in a:                                   # drop / clip boxes that lie wholly beyond a cut
            c = np.array([[x, y, z] for x in (p[1][0], p[2][0]) for y in (p[1][1], p[2][1]) for z in (p[1][2], p[2][2])])
            if any(((c - o) @ d).min() > r for o, d, r, _ in self.cuts): continue
            lo, hi = p[1].copy(), p[2].copy()
            for o, d, r, rx in self.cuts:
                i = int(np.argmax(np.abs(d)))
                if abs(d[i]) > .97:
                    m = rx + .12
                    if d[i] > 0: hi[i] = min(hi[i], o[i] + m)
                    else: lo[i] = max(lo[i], o[i] - m)
            L.append(lo); U.append(hi)
        return np.min(L, 0) - .06, np.max(U, 0) + .06


# ---------------------------------------------------------------- skin detail
def vein(P, f=1.5, off=0., w=.07):
    """thin branching ridge network, 0..1"""
    q = P + .16 * np.stack([noise(P, 2.7, off + 3), noise(P, 2.7, off + 9), noise(P, 2.7, off + 21)], 1)
    a = 1 - ss(np.abs(noise(q, f, off)), 0, w)
    b = 1 - ss(np.abs(noise(q, f * 2.1, off + 40)), 0, w * 1.1)
    m = ss(noise(P, .9, off + 70), -.25, .3)
    return np.maximum(a, b * .6) * m


def body_amp(P):
    a = 1 - .18 * ss(P[:, 1], 7.55, 7.9) * (P[:, 2] < -.2)
    a = a * (1 - .5 * ss(np.abs(P[:, 0]), .95, 1.1) * (1 - ss(P[:, 1], 2.9, 3.6)))
    return a * (1 - .4 * (1 - ss(P[:, 1], .3, .9)))


def skin():
    """level 1 = goes into geometry (lumps), level 2 = adds what only the baked maps carry"""
    wr = (3, 10, 3); veins = 1.; joints = [(J[k + s], r) for k, r in (("Elbow", .18), ("Knee", .2), ("Wrist", .12)) for s in "LR"]

    def fn(P, lvl):
        amp = body_amp(P)
        h = amp * (.016 * fbm(P, 2.6, 2) + .009 * fbm(P, 7.0, 2, 5))
        if lvl > 1:
            wrk = 1 - np.abs(noise(P + .05 * noise(P, 6)[:, None], np.array(wr) * 1.6, 11))
            h = h + amp * .0065 * (wrk ** 3 - .4) * (.45 + .55 * ss(noise(P, 1.7, 31), -.3, .4))
            for c, rad in joints:       # skin creases bunch up at the joints
                q = P - np.asarray(c, F); m = np.exp(-(q * q).sum(1) / rad ** 2)
                h = h - m * .009 * (1 - np.abs(np.sin(q[:, 1] * 62 + 3 * noise(P, 5, 2)))) ** 2
            h = h + .0085 * (.4 + .6 * amp) * vein(P)
            h = h + amp * .0022 * fbm(P, 38, 2, 8)
        return h
    return fn


# ---------------------------------------------------------------- anatomy
def rotx(a):
    c, s = np.cos(a), np.sin(a); return np.array([[1, 0, 0], [0, c, -s], [0, s, c]])


def rodr(v, ax, a):
    ax = ax / np.linalg.norm(ax); return v * np.cos(a) + np.cross(ax, v) * np.sin(a) + ax * (ax @ v) * (1 - np.cos(a))


SOCK = [V(.138, .375, -.680), V(-.130, .335, -.680)]


def tooth_arc(a, w=.165, z0=-.42, d=.285):
    return w * np.sin(a), z0 - d * np.cos(a)


def ear_frame(s):
    n = V(s * .78, .02, -.62); n /= np.linalg.norm(n)
    u = V(s * .20, .95, .22); u -= n * (u @ n); u /= np.linalg.norm(u)
    return n, u, np.cross(u, n)


def head():
    f = Field(); N = J["Neck"]; H = lambda x, y, z: N + V(x, y, z)
    f.ell(H(0, .55, -.16), (.305, .37, .46), .1)
    f.ell(H(.03, .62, .10), (.27, .29, .33), .20)
    f.ell(H(0, .48, -.44), (.250, .26, .21), .12)
    f.ell(H(0, .13, -.43), (.190, .28, .26), .14)
    f.ell(H(0, .06, -.02), (.215, .24, .26), .12)
    f.ell(H(-.10, .74, -.22), (.17, .17, .28), .16); f.ell(H(.11, .70, -.02), (.18, .20, .26), .16)
    rs = np.random.RandomState(3)
    for s, so in zip((1, -1), SOCK):
        f.chain([H(s * .10, .165, -.60), H(s * .205, .215, -.47), H(s * .275, .32, -.17)], [.022, .038, .04], .12)
        f.ell(H(s * .315, .50, -.40), (.055, .17, .14), .10, -1)
        f.ell(H(s * .245, .02, -.42), (.060, .10, .17), .09, -1)
        f.ell(H(*so), (.118, .140, .135), .10, -1)
        f.ell(H(so[0] * .97, so[1], -.548), (.125, .14, .035), .06, tag="membrane")                  # skin drum over the socket
    f.chain([H(0, .46, -.625), H(.004, .30, -.655), H(.0, .20, -.675)], [.020, .022, .034], .07)      # nose all but gone
    for s in (1, -1):
        f.chain([H(s * .024, .135, -.75), H(s * .036, .235, -.665)], [.014, .008], .02, -1, "mouth")
    f.ell(H(0, -.19, -.41), (.150, .215, .26), .03, -1, "mouth")
    f.ell(H(0, .13, -.27), (.10, .10, .16), .04, -1, "mouth")
    for s in (1, -1): f.ell(H(s * .186, .03, -.33), (.028, .15, .19), .06)                        # cheek skin, the strands hide behind it
    A = np.linspace(-1.5, 1.5, 11)
    lip = [H(tooth_arc(a, .180, -.38, .305)[0], -.085 + .085 * np.cos(a) + .010 * np.sin(5 * a), tooth_arc(a, .180, -.38, .288)[1]) for a in A]
    f.chain([H(-.222, -.06, -.20)] + lip + [H(.222, -.06, -.20)], [.02] + [.026] * 11 + [.02], .045, n=2, tag="lip")
    for i, a in enumerate(np.linspace(-1.35, 1.35, 13)):
        x, z = tooth_arc(a + rs.uniform(-.03, .03), .158, -.40, .262); L = (.150 + .06 * abs(np.sin(i * 2.3 + 1))) * (1 if i != 8 else .5)
        t = rs.uniform(-.012, .012, 2)
        f.chain([H(x, .03, z), H(x + t[0] * .6, .03 - L * .6, z + .004), H(x * .96 + t[0], .03 - L, z + .014 + t[1])],
                [.025, .021, .007], .008, n=2, tag="teeth")
    # hearing organ: two unequal long folds of cartilage, cupped forward, grown out of the skull like split husk
    for s, sc in ((1, 1.12), (-1, .84)):
        n, u, w = ear_frame(s); E = H(s * .285, .22, -.02); ax = np.array([w, u, n])
        W_, U_ = .195, .52
        bend = lambda q, v: q + (V(-s * .30, -.02, .10) * max(v, 0) ** 1.8 + V(s * .25, .05, .05) * max(-v, 0) ** 1.5) * sc
        pt = lambda a, r, h: bend(E + (w * np.cos(a) * W_ * (1 - .55 * max(np.sin(a), 0) + .25 * max(-np.sin(a), 0)) + u * np.sin(a) * U_) * r * sc + n * h * sc, np.sin(a) * r)
        for v, rw, rt in ((-.86, .140, .075), (-.55, .175, .10), (-.18, .185, .125), (.25, .150, .125), (.62, .085, .10)):
            f.ell(bend(E + u * v * U_ * sc + n * .035 * sc, v), (rw * sc, .22 * sc, rt * sc), .09, ax=ax, tag="ear")
        for v, rw in ((-.80, .095), (-.50, .140), (-.18, .145), (.25, .110), (.62, .045)):
            f.ell(bend(E + u * v * U_ * sc + n * .165 * sc, v), (rw * sc, .19 * sc, .135 * sc), .045, -1, "earin", ax=ax)
        ang = np.linspace(0, 2 * np.pi, 25)
        rim = [pt(a, 1.0 + .06 * np.sin(3 * a + s) + .05 * np.sin(8 * a + s), .085 + .035 * np.sin(2 * a + 1) + .02 * np.sin(5 * a)) for a in ang]
        f.chain(rim, np.array([.024 + .008 * np.sin(4 * a) for a in ang]) * sc, .05, n=2, tag="ear")
        for r0, h0, a0, a1 in ((.62, .058, -2.3, 2.2), (.34, .038, 1.2, 5.0)):                        # inner ridges
            f.chain([pt(a, r0 + .05 * np.sin(3 * a), h0) for a in np.linspace(a0, a1, 9)], np.array([.006, .014, .019, .021, .020, .021, .018, .013, .006]) * sc, .03, n=2, tag="ear")
        for a1 in (np.array([-2.5, -2.05, -1.6, -1.15, -.7, -.1, .6]) + .1 * s):                      # cartilage rays, front and back
            f.chain([pt(a1, .12, .02), pt(a1 + .06, .55, .040), pt(a1, 1.05, .075)], [.020 * sc, .017 * sc, .024 * sc], .035, n=2, tag="ear")
            f.chain([pt(a1, .30, -.075), pt(a1 + .06, .70, -.050), pt(a1, 1.08, .06)], [.022 * sc, .020 * sc, .020 * sc], .045, n=2, tag="ear")
        for a1 in ((-2.28, -1.82, -.92) if s > 0 else (-1.85, -1.38, -2.3)):                          # torn lower edge
            f.ell(pt(a1, 1.10, .06), np.array([.040, .105, .09]) * sc, .02, -1)
        f.ell(E + V(-s * .075, .06, -.055) * sc, .055 * sc, .035, -1, "earin")
        for a in ((5.95, 3.45) if s > 0 else (5.5,)):
            f.ell(pt(a, 1.12, .09), (.045, .06, .08), .025, -1)
    base = skin()

    def det(P, lvl):
        h = base(P, lvl); q = P - N.astype(F)
        if lvl > 1:
            for so in SOCK:             # drum skin: tension creases radiate from each covered socket
                dx = q[:, 0] - so[0]; dy = q[:, 1] - so[1]; r = np.hypot(dx, dy); a = np.arctan2(dy, dx)
                m = ss(r, .08, .15) * (1 - ss(r, .17, .30)) * (q[:, 2] < -.35)
                h = h + m * .0030 * (np.abs(np.sin(a * 4.5 + 4 * noise(P, 5, 3))) ** 2 - .5)
            m = (1 - ss(np.abs(q[:, 1] + .02), .02, .17)) * (q[:, 2] < -.2)
            h = h + m * .0055 * (np.abs(np.sin(np.arctan2(q[:, 0], -q[:, 2] - .3) * 15 + 2.5 * noise(P, 6, 5))) - .5)
        return h
    f.detail = det
    return f


def jaw():
    f = Field(); N = J["Neck"]; H = lambda x, y, z: N + V(x, y, z); T = J["Jaw"]; rs = np.random.RandomState(9)
    for s in (1, -1):
        f.chain([H(s * .215, .10, -.16), H(s * .212, -.12, -.14), H(s * .165, -.225, -.38), H(s * .075, -.268, -.61), H(0, -.272, -.650)],
                [.05, .052, .040, .042, .044], .05)
        # strands on arcs concentric with the hinge: they slide out of the cheek as the jaw drops
        for r, x, th in ((.19, .205, .017), (.265, .192, .021), (.345, .168, .014)):
            al = np.linspace(-.85, .95, 9)
            f.chain([T + V(s * (x + .012 * np.sin(5 * a + r * 9)), r * np.sin(a), -r * np.cos(a)) for a in al],
                    [th * 2, th * 1.5, th, th * .8, th * .8, th, th, th, th], .035, n=2, tag="lip")
        al = np.linspace(-.9, .9, 7)
        f.chain([T + V(s * .200, .11 * np.sin(a), -.11 * np.cos(a)) for a in al], .075, .03, n=2, flat=((1, 0, 0), 4), tag="lip")
    f.ell(H(0, -.245, -.40), (.16, .035, .25), .05, tag="mouth")
    f.chain([H(0, -.20, -.20), H(.01, -.185, -.38), H(.015, -.205, -.54)], [.07, .060, .03], .03, tag="tongue", flat=((0, 1, 0), 1.8))
    A = np.linspace(-1.5, 1.5, 11)
    f.chain([H(tooth_arc(a, .172, -.38, .292)[0], -.120 - .045 * np.cos(a) + .008 * np.sin(6 * a + 1), tooth_arc(a, .172, -.38, .274)[1]) for a in A], .024, .05, n=2, tag="lip")
    f.chain([H(tooth_arc(a, .160, -.38, .268)[0], -.21 - .02 * np.cos(a), tooth_arc(a, .160, -.38, .268)[1]) for a in A], .030, .06, n=2)
    for i, a in enumerate(np.linspace(-1.25, 1.25, 12)):
        x, z = tooth_arc(a + rs.uniform(-.03, .03), .140, -.40, .243); L = .13 + .05 * abs(np.sin(i * 1.9 + 2)); t = rs.uniform(-.012, .012, 2)
        f.chain([H(x, -.21, z), H(x + t[0] * .6, -.21 + L * .6, z + .004), H(x + t[0], -.21 + L, z + .010 + t[1])], [.023, .019, .006], .008, n=2, tag="teeth")
    f.detail = skin()
    return f


RC, RR, RTILT = V(0, 6.33, .06), V(.64, .92, .47), rotx(-.13)


def rib_pt(y, phi, s, b=1.0):
    k = np.sqrt(max(1 - (y / RR[1]) ** 2, .02)) * b
    return RC + RTILT @ V(s * RR[0] * k * np.sin(phi), y, RR[2] * k * np.cos(phi))


SPINE = [V(0, 5.00, .20), V(0, 5.5, .27), V(0, 6.0, .44), V(0, 6.5, .62), V(0, 7.0, .68), V(0, 7.42, .50), V(0, 7.70, .12), V(0, 7.84, -.36)]


def girdle(f, S_):
    s = 1 if S_ == 'L' else -1; S = J['Shoulder' + S_]; up = 0 if s > 0 else .07
    f.chain([V(s * .06, 7.02, -.44), V(s * .42, 7.13, -.40), V(s * .70, 7.22, -.27), S + V(-s * .04, .14, -.04)], [.050, .042, .042, .05], .09)
    f.chain([V(s * .10, 7.68, .06), V(s * .42, 7.46 + up, .22), S + V(-s * .08, .15, .06)], [.14, .11, .09], .13)
    f.chain([V(s * .22, 7.05 + up, .74), V(s * .55, 7.28 + up, .60), S + V(-s * .02, .15, .10)], [.035, .052, .05], .08)
    f.chain([S + V(-s * .14, -.22, .16), V(s * .64, 6.15, .24), V(s * .28, 5.4, .24)], [.085, .06, .04], .14)
    f.chain([V(s * .08, 6.62, -.40), V(s * .48, 6.74, -.40), S + V(-s * .10, -.08, -.10)], [.03, .06, .07], .12)
    f.chain([V(s * .10, 6.45, -.42), V(s * .50, 6.62, -.38), S + V(-s * .10, -.12, -.08)], [.02, .035, .05], .09)
    f.ell(S, .15, .12)


def torso(f):
    pass; rs = np.random.RandomState(5)
    f.ell(RC, RR * .955, .08, ax=RTILT.T)
    f.ell(V(0, 6.98, .14), (.56, .46, .46), .16)
    f.chain([V(0, 5.9, .10), V(0, 5.45, .10), V(0, 5.0, .06), V(0, 4.8, .05)], [.36, .235, .235, .24], .10, flat=((1, 0, 0), .76))
    f.ell(V(0, 5.52, -.44), (.36, .46, .29), .11, -1)
    for s in (1, -1):      # skin and wasted muscle that bridges the shoulder girdle
        f.ell(V(s * .46, 7.02, .06), (.46, .27, .36), .14); f.ell(V(s * .40, 6.72, .34), (.36, .52, .24), .14); f.ell(V(s * .36, 6.86, -.16), (.36, .24, .19), .14)
    for s in (1, -1):
        S = J["ShoulderL" if s > 0 else "ShoulderR"]; up = 0 if s > 0 else .07
        for i in range(9):
            y0 = .66 - i * .175 + rs.uniform(-.015, .015); drop = .30 + .02 * i
            top = [2.75, 2.7, 2.65, 2.6, 2.5, 2.3, 2.0, 1.65, 1.35][i]
            b = 1.0 - (.055 if (s < 0 and i == 4) else 0)                                        # one stove-in rib
            ph = np.linspace(.18, top, 9)
            f.chain([rib_pt(np.clip(y0 - drop * np.sin(p * .5) ** 1.5 * 1.15 + (.10 * max(p - 2.1, 0)), -.86, .84), p, s, b) for p in ph],
                    np.array([.040, .044, .044, .042, .040, .038, .036, .032, .024]) * 1.05, .040, n=2)
        girdle(f, 'L' if s > 0 else 'R')
        f.ell(V(s * .38, 7.33, -.24), (.19, .14, .12), .10, -1)
        f.ell(V(s * .47, 6.84 + up, .56), (.22, .40, .055), .08, ax=[V(.94, .1 * s, -.33 * s), V(-.1 * s, .99, .0), V(.33 * s, .0, .94)])
        f.chain([V(s * .24, 7.20 + up, .68), V(s * .22, 6.85 + up, .74), V(s * .40, 6.42 + up, .62)], [.03, .042, .035], .07)
        f.chain([V(s * .14, 7.95, -.56), V(s * .130, 7.60, -.32), V(s * .06, 7.10, -.40)], [.028, .036, .030], .10)
        f.chain([V(s * .13, 7.88, -.42), V(s * .19, 7.66, -.16), V(s * .42, 7.36, -.04)], [.03, .038, .03], .07)
        f.chain([V(s * .16, 5.95, -.30), V(s * .13, 5.5, -.10), V(s * .13, 5.0, -.12)], [.03, .035, .035], .12)
        for a, b in ((V(s * .115, 5.0, .20), V(s * .13, 6.2, .52)),):
            f.chain([a, (a + b) / 2 + V(s * .02, 0, -.01), b], [.055, .06, .04], .06)
    f.chain([rib_pt(.52, np.pi, 1), rib_pt(.15, np.pi, 1), rib_pt(-.25, np.pi, 1)], [.06, .045, .03], .05)
    f.chain([V(0, 7.30, .20), V(0, 7.58, -.14), V(0, 7.80, -.56), V(0, 7.90, -.72)], [.25, .170, .140, .11], .12)
    f.chain([V(0, 7.70, -.66), V(.01, 7.44, -.36), V(0, 7.08, -.39)], [.040, .046, .04], .07)
    P, _ = resample(SPINE, np.ones(8), 12); L = np.r_[0, np.cumsum(np.linalg.norm(np.diff(P, axis=0), axis=1))]
    f.chain(SPINE, [.05, .05, .055, .06, .06, .055, .045, .03], .08)
    for i, l in enumerate(np.arange(.05, L[-1] - .1, .185)):
        p = V(*[np.interp(l, L, P[:, c]) for c in range(3)]); q = V(*[np.interp(l + .02, L, P[:, c]) for c in range(3)]) - p
        nb = V(0, -q[2], q[1]); nb *= np.sign(nb[2] + nb[1] * .5) / np.linalg.norm(nb)
        r = .040 + .030 * np.exp(-((l - 2.25) / .55) ** 2)
        f.chain([p + nb * .01, p + nb * (.05 + r * .75) - q * 1.2 + V(rs.uniform(-.015, .015), 0, 0)], [r, r * .62], .035)


def pelvis(f):
    pass
    f.chain([V(0, 5.2, .07), V(0, 5.0, .06), V(0, 4.7, .06)], [.235, .235, .25], .1, flat=((1, 0, 0), .76))
    f.ell(V(0, 4.50, .08), (.40, .30, .23), .12)
    f.chain([V(0, 4.45, .0), V(0, 4.25, .03)], [.18, .15], .16)
    f.ell(V(0, 4.76, -.27), (.24, .20, .13), .09, -1)
    f.ell(V(0, 4.46, .13), (.37, .32, .17), .16); f.ell(V(0, 4.62, .29), (.12, .2, .05), .10)      # flat bony plate, no buttocks
    f.chain([V(0, 5.0, .20), V(0, 4.75, .28), V(0, 4.45, .32)], [.05, .055, .03], .06)
    for s in (1, -1):
        f.chain([V(s * .30, 4.50, -.21), V(s * .43, 4.68, -.13), V(s * .46, 4.80, .03), V(s * .30, 4.86, .20), V(s * .12, 4.75, .29)], [.035, .052, .045, .045, .035], .05)
        f.ell(J["HipL" if s > 0 else "HipR"], .165, .12)
        f.ell(V(s * .27, 4.62, .02), (.20, .22, .20), .10); f.chain([V(s * .40, 4.66, .0), V(s * .49, 4.40, .0), V(s * .47, 4.12, .02)], [.07, .095, .11], .14)
        f.chain([V(s * .13, 5.0, -.12), V(s * .13, 4.7, -.10), V(s * .10, 4.35, -.12)], [.035, .035, .03], .12)
        f.chain([V(s * .40, 4.64, -.15), V(s * .22, 4.40, -.16), V(s * .06, 4.24, -.12)], [.035, .030, .02], .09)


def limb(a, b, s):
    return lambda t, ox=0., oz=0.: a + (b - a) * t + V(s * ox, 0, oz)


def uarm(f, S):
    s = 1 if S == "L" else -1; a, b = J["Shoulder" + S], J["Elbow" + S]; p = limb(a, b, s)
    f.chain([p(0), p(.25), p(.6), p(1.0), p(1.04)], [.155, .108, .084, .088, .07], .06)
    f.ell(p(0), (.185, .185, .19), .08); f.ell(p(.12, .03), (.150, .27, .165), .08)
    f.chain([p(.02, .10, -.05), p(.28, .09, -.02), p(.45, .04, 0)], [.07, .06, .02], .05)
    f.chain([p(.12, 0, -.07), p(.48, -.01, -.085), p(.86, -.01, -.055)], [.035, .078, .026], .05)
    f.chain([p(.10, -.02, .08), p(.42, .01, .085), p(.88, 0, .055)], [.04, .076, .030], .05)
    f.chain([p(.45, .06, 0), p(.95, .075, 0)], [.02, .035], .04)
    f.ell(p(.97, .060), (.056, .10, .062), .07); f.ell(p(.975, -.064), (.058, .12, .066), .07)


def farm(f, S):
    s = 1 if S == "L" else -1; a, b = J["Elbow" + S], J["Wrist" + S]; p = limb(a, b, s)
    f.ell(a, (.098, .092, .090), .06)
    f.chain([p(0, .05), p(.3, .06, -.02), p(.7, .05, -.01), p(1, .05), p(1.03, .05)], [.066, .054, .042, .046, .03], .06)
    f.chain([p(-.02, -.02, .075), p(.12, -.03, .06), p(.4, -.05, .035), p(.75, -.05, .01), p(1, -.045, .015), p(1.03, -.045, .015)], [.060, .060, .048, .036, .042, .03], .06)
    f.chain([p(.05, 0, .02), p(.5, 0, .012), p(1, 0, .0)], [.05, .036, .045], .05)
    f.ell(p(-.022, -.01, .10), (.045, .06, .045), .04)
    f.chain([p(.02, .05, -.04), p(.20, .06, -.05), p(.50, .03, -.03)], [.05, .098, .02], .07)
    f.chain([p(.05, -.05, -.03), p(.24, -.065, -.02), p(.55, -.03, -.02)], [.045, .078, .016], .06)
    for ox, oz in ((-.035, .048), (.0, .052), (.035, .045), (-.02, -.048), (.022, -.050)):
        f.chain([p(.42, ox * 1.2, oz * .8), p(.75, ox, oz), p(1.02, ox * 1.1, oz)], [.010, .014, .012], .022)
    f.ell(p(.965, .054), (.034, .07, .036), .04); f.ell(p(.97, -.052, .02), (.038, .06, .040), .04)


def claws(f, S):
    """palm faces back (+Z) at rest, so it faces the floor when the elbow bends"""
    s = 1 if S == "L" else -1; W = J["Wrist" + S]; rs = np.random.RandomState(11 if s > 0 else 23)
    d = W - J["Elbow" + S]; d /= np.linalg.norm(d); X = V(s, 0, 0); X -= d * (X @ d); X /= np.linalg.norm(X); Z = np.cross(X, d) * s; Z *= np.sign(Z[2])
    sc = 1.0 if s > 0 else 1.13; p = lambda y, x=0., z=0.: W + d * y * sc + X * x * sc + Z * z * sc
    f.ell(W, (.074, .064, .062), .05)
    f.chain([p(0), p(.14, 0, .01), p(.36, .01, .005)], [.062, .062, .058], .05, flat=(X, .55))
    curls = [(.10, .30, .42), (.05, .34, .50), (.12, .42, .46), (.22, .50, .55)]
    if s < 0: curls = [(.02, .22, .38), (.16, .30, .42), (-.12, .55, .62), (.25, .62, .50)]
    for i, (L, cu) in enumerate(zip((.78, .96, .90, .66), curls)):
        x0 = (1.5 - i) * -.078; fan = (i - 1.5) * .10 + rs.uniform(-.04, .04)
        k = p(.42 + (.04, .06, .04, -.01)[i], x0, -.012); f.chain([p(.05, x0 * .5, -.02), k], [.024, .031], .025)
        v = d * np.cos(fan) + X * np.sin(fan); q = k; a = 0; f.ell(k, .043 * sc, .025)
        for j, (fr, r1, r2) in enumerate(((.42, .032, .027), (.29, .028, .021))):
            a += cu[j]; w = v * np.cos(a) + Z * np.sin(a); e = q + w * L * fr * sc
            f.chain([q, (q + e) / 2 - Z * .004, e], [r1 * sc, r2 * .92 * sc, r2 * sc], .014, n=2); f.ell(e, (r2 + .0085) * sc, .018); q = e
        a += cu[2]; w = v * np.cos(a) + Z * np.sin(a); w2 = v * np.cos(a + .45) + Z * np.sin(a + .45); nl = L * .34 * sc
        f.chain([q, q + w * nl * .28], [.021 * sc, .021 * sc], .012)
        f.chain([q + w * nl * .10, q + w * nl * .5, q + w * nl * .72 + w2 * nl * .36], [.017 * sc, .017 * sc, .004], .008, tag="nail")
    q = p(.10, -.07, .02); k = p(.27, -.135, .055); f.chain([q, k], [.040, .034], .035); v = d * .80 - X * .42 + Z * .42; v /= np.linalg.norm(v)
    e = k + v * .20 * sc; f.chain([k, e], [.032, .025], .018); f.ell(k, .040, .02); f.ell(e, .032, .02); v = d * .72 - X * .05 + Z * .68; v /= np.linalg.norm(v)
    f.chain([e, e + v * .08 * sc], [.025, .021], .012); f.chain([e + v * .04, e + v * .15 * sc, e + v * .22 * sc + Z * .03 - X * .0], [.018, .016, .004], .008, tag="nail")


def thigh(f, S):
    s = 1 if S == "L" else -1; a, b = J["Hip" + S], J["Knee" + S]; p = limb(a, b, s)
    f.chain([p(0), p(.25), p(.65), p(1), p(1.03)], [.165, .115, .088, .10, .08], .08)
    f.ell(p(.03, .10), (.10, .17, .13), .07)
    f.chain([p(.05, .02, -.11), p(.38, .02, -.10), p(.88, .0, -.07)], [.06, .098, .04], .06)
    f.chain([p(.08, .10, -.02), p(.45, .085, -.03), p(.92, .055, -.05)], [.055, .072, .03], .06)
    f.chain([p(.02, -.10, -.02), p(.35, -.075, -.02), p(.90, -.05, -.02)], [.07, .052, .025], .05)
    f.chain([p(.0, 0, .11), p(.40, .02, .09), p(.95, .055, .075)], [.075, .062, .022], .05)
    f.chain([p(.35, -.03, .085), p(.95, -.055, .075)], [.03, .020], .035)
    f.ell(p(.985, 0, -.095), (.066, .085, .042), .035)
    f.ell(p(.99, .066), (.045, .12, .078), .08); f.ell(p(.985, -.066), (.048, .13, .080), .08)


def shin(f, S):
    s = 1 if S == "L" else -1; a, b = J["Knee" + S], J["Ankle" + S]; p = limb(a, b, s)
    f.ell(a, (.110, .105, .104), .06)
    f.chain([p(0), p(.12, -.005, -.02), p(.5, -.012, -.02), p(.9), p(1), p(1.03)], [.10, .086, .056, .046, .058, .04], .07)
    f.chain([p(.08, 0, -.085), p(.35, -.01, -.065), p(.8, -.015, -.035)], [.032, .028, .018], .030)
    f.chain([p(.05, .06, .02), p(.5, .055, .02), p(.97, .062, .015)], [.035, .020, .035], .035)
    f.chain([p(.06, -.035, .06), p(.25, -.03, .085), p(.52, -.01, .055)], [.045, .088, .02], .06)
    f.chain([p(.06, .035, .06), p(.22, .035, .075), p(.45, .015, .05)], [.04, .066, .02], .06)
    f.chain([p(.40, 0, .06), p(.75, 0, .062), p(1.0, 0, .075)], [.018, .017, .024], .03)
    f.ell(p(.975, .066, .005), .038, .03); f.ell(p(.965, -.066, -.01), .042, .03)


def foot(f, S):
    s = 1 if S == "L" else -1; A = J["Ankle" + S]; rs = np.random.RandomState(31 if s > 0 else 37)
    p = lambda x, y, z: V(A[0] + s * (x - z * .10), y, A[2] + z)
    f.ell(A, (.092, .08, .08), .05)
    f.ell(p(0, .11, .08), (.082, .115, .11), .08); f.chain([p(0, .36, .01), p(0, .20, .05), p(0, .08, -.05)], [.075, .085, .05], .08); f.chain([p(0, .16, .0), p(0, .15, -.30)], [.07, .05], .08)
    f.chain([p(0, .36, 0), p(0, .27, -.12), p(0, .14, -.42)], [.080, .075, .050], .07, flat=((1, 0, 0), .72))
    f.chain([p(.05, .06, .05), p(.07, .055, -.45)], [.05, .04], .05)
    for i, (x, L) in enumerate(((-.115, .40), (-.045, .46), (.03, .40), (.10, .31))):
        r = .040 if i == 0 else .030; k = p(x, .070, -.52 + .03 * i)
        f.chain([p(x * .35, .30 - .02 * i, -.10), p(x * .8, .17, -.34), k], [.018, .024, r], .028)
        f.ell(k, r * 1.2, .025); z = -.52 + .03 * i; xx = x * 1.25 + rs.uniform(-.012, .012)
        m = p(xx, .105, z - L * .42); e = p(xx * 1.05, .045, z - L * .78)
        f.chain([k, m, e], [r * .92, r * .85, r * .72], .018, n=3); f.ell(m, r * 1.02, .016)
        f.chain([e + V(0, .008, .03), p(xx * 1.06, .045, z - L * .98), p(xx * 1.06, .012, z - L * 1.18)], [r * .6, r * .5, .004], .008, tag="nail")


CHAIN = {"uarm": ("uarm", "farm"), "farm": ("uarm", "farm", "claws"), "claws": ("farm", "claws"),
         "thigh": ("pelvis", "thigh", "shin"), "shin": ("thigh", "shin", "foot"), "foot": ("shin", "foot")}


def build(part):
    """neighbours share one field, then each keeps its side of the joint plus a rounded cap: flush at rest, no gap when bent"""
    if part in ("head", "jaw"): return globals()[part]()
    f = Field(); g = globals(); f.detail = skin()
    if part in ("torso", "pelvis"):
        torso(f); pelvis(f)
        if part == "pelvis":
            for S in "LR": thigh(f, S)
    else:
        key, S = part[:-1], part[-1]
        for n in CHAIN[key]: g[n](f) if n in ("torso", "pelvis") else g[n](f, S)
    c = f.cut
    if part == "torso":
        c(J["Neck"], (0, .5, -.86), .155); c(J["Pelvis"], (0, -1, 0), .215, .29)
    elif part == "pelvis":
        c(J["Pelvis"], (0, 1, 0), .211, .285)
        for S, s in (("L", 1), ("R", -1)): c(J["Hip" + S], (s * .55, -.83, 0), .165)
    else:
        s = 1 if S == "L" else -1; d = lambda a, b: J[b + S] - J[a + S]
        if key == "uarm": c(J["Elbow" + S], d("Shoulder", "Elbow"), .088, .120)
        if key == "farm": c(J["Elbow" + S], -d("Elbow", "Wrist"), .085, .115); c(J["Wrist" + S], d("Elbow", "Wrist"), .056, .078)
        if key == "claws": c(J["Wrist" + S], -d("Elbow", "Wrist"), .054, .075)
        if key == "thigh": c(J["Hip" + S], (-s * .55, .83, 0), .161); c(J["Knee" + S], d("Hip", "Knee"), .104, .122)
        if key == "shin": c(J["Knee" + S], -d("Hip", "Knee"), .100, .118); c(J["Ankle" + S], d("Knee", "Ankle"), .073, .092)
        if key == "foot": c(J["Ankle" + S], -d("Knee", "Ankle"), .071, .089)
        f.floor = key == "foot"
    return f


# ---------------------------------------------------------------- marching tetrahedra (closed and manifold by construction)
def polygonise(f, h):
    lo, hi = f.bounds(); n = np.ceil((hi - lo) / h).astype(int) + 1
    ax = [lo[i] + np.arange(n[i]) * h for i in range(3)]
    X = np.stack(np.meshgrid(*ax, indexing="ij"), -1).reshape(-1, 3)
    keep = np.ones(len(X), bool)
    for o, d, r, rx in f.cuts: keep &= (X - o) @ d < rx + 2 * h
    D = np.full(len(X), .3); ik = np.nonzero(keep)[0]
    D[ik] = np.concatenate([f(X[i], 1) for i in np.array_split(ik, len(ik) // 300000 + 1)])
    D = np.where(np.abs(D) < 1e-5, 1e-5, D); G = D.reshape(n) < 0
    c = sum(G[a:n[0] - 1 + a, b:n[1] - 1 + b, e:n[2] - 1 + e].astype(int) for a in (0, 1) for b in (0, 1) for e in (0, 1))
    st = np.array([n[1] * n[2], n[2], 1]); base = np.argwhere((c > 0) & (c < 8)) @ st; tr = []
    for p in ((0, 1, 2), (0, 2, 1), (1, 0, 2), (1, 2, 0), (2, 0, 1), (2, 1, 0)):
        t = np.stack([base, base + st[p[0]], base + st[p[0]] + st[p[1]], base + st.sum()], 1); I = D[t] < 0; k = I.sum(1)
        for lone in range(4):
            o = [x for x in range(4) if x != lone]
            m = ((k == 1) & I[:, lone]) | ((k == 3) & ~I[:, lone]); q = t[m]
            tr.append(np.stack([np.sort(q[:, [lone, x]], 1) for x in o], 1))
        for a, b in ((0, 1), (0, 2), (0, 3)):
            r = [x for x in range(4) if x not in (a, b)]; m = (k == 2) & (I[:, a] == I[:, b]); q = t[m]
            e = [np.sort(q[:, x], 1) for x in ([a, r[0]], [a, r[1]], [b, r[1]], [b, r[0]])]
            tr += [np.stack([e[0], e[1], e[2]], 1), np.stack([e[0], e[2], e[3]], 1)]
    T = np.concatenate(tr); E, inv = np.unique(T.reshape(-1, 2) @ np.array([len(D), 1]), return_inverse=True)
    a, b = E // len(D), E % len(D); w = np.clip(D[a] / (D[a] - D[b]), .08, .92); P = X[a] + (X[b] - X[a]) * w[:, None]
    Fc = inv.reshape(-1, 3); c = P[Fc]; nr = np.cross(c[:, 1] - c[:, 0], c[:, 2] - c[:, 0]); e0 = T[:, 0]
    out = (X[e0[:, 1]] - X[e0[:, 0]]) * np.where(D[e0[:, 0]] < 0, 1, -1)[:, None]
    fl = (nr * out).sum(1) < 0; Fc[fl] = Fc[fl][:, ::-1]
    return P, Fc


def project(f, P, it=3, detail=1, lim=.03):
    P0 = P.copy()
    for _ in range(it):
        g = f.grad(P, .006, detail); P = P - g * f(P, detail)[:, None] * .9
    d = P - P0; l = np.linalg.norm(d, axis=1); return P0 + d * np.minimum(1, lim / np.maximum(l, 1e-9))[:, None]

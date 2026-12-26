"""Port of EchoClientController's bone chain (rest pose -> animated pose, HRP space) plus the four new bones."""
import numpy as np, math
import echo_field as ef
J = {k: v - np.array([0, ef.GROUND, 0]) for k, v in ef.J.items()}


def T(p):
    m = np.eye(4); m[:3, 3] = p; return m


def A(x, y, z):   # CFrame.Angles
    cx, sx, cy, sy, cz, sz = math.cos(x), math.sin(x), math.cos(y), math.sin(y), math.cos(z), math.sin(z)
    m = np.eye(4); m[:3, :3] = np.array([[1, 0, 0], [0, cx, -sx], [0, sx, cx]]) @ np.array([[cy, 0, sy], [0, 1, 0], [-sy, 0, cy]]) @ np.array([[cz, -sz, 0], [sz, cz, 0], [0, 0, 1]])
    return m


piv = lambda p, r: T(p) @ r @ T(-p)
r = math.radians
IDLE = dict(crouch=.56, lean=.44, hp=.12, hy=.28, hr=.28, ty=-r(15), tr=r(6.5), sway=-.08, fwd=.16, outL=.02, outR=.06, aL=.06, aR=.18, elb=.66, eL=.02, eR=.22, rL=-.18, rR=.20, sL=-.22, sR=.22, lunge=0, reach=0, gait=0, phi=0, jaw=.0)
POSES = {
    "rest": dict(IDLE, crouch=0, lean=0, hp=0, hy=0, hr=0, ty=0, tr=0, sway=0, fwd=0, outL=0, outR=0, aL=0, aR=0, elb=0, eL=0, eR=0, rL=0, rR=0, sL=0, sR=0),
    "idle": IDLE,
    "chase": dict(IDLE, crouch=.75, lean=.52, hp=.22, hy=0, hr=.12, ty=0, tr=.05, sway=0, fwd=.85, outL=.14, outR=.14, aL=0, aR=0, elb=.48, eL=0, eR=0, rL=-.22, rR=.22, sL=0, sR=0, gait=1, phi=.9, jaw=.55),
    "capture": dict(IDLE, crouch=.55, lean=.55, hp=-.15, hy=0, hr=0, ty=0, tr=0, sway=0, fwd=1.45, outL=.25, outR=.25, aL=0, aR=0, elb=.15, eL=0, eR=0, rL=-.18, rR=.18, sL=0, sR=0, lunge=.9, jaw=.85),
    "reach": dict(IDLE, crouch=.70, lean=.62, hp=-.12, hy=-.10, hr=.30, ty=.12, tr=.04, fwd=.0, outL=-.02, outR=-.10, aL=.10, aR=1.28, elb=.10, eL=.75, eR=.10, rL=-.18, rR=.0, sL=-.2, sR=.24, jaw=.75),
    "crouch": dict(IDLE, crouch=1.35, lean=1.0, hp=-.3, hy=0, hr=.15, ty=0, tr=0, fwd=.55, outL=.1, outR=.16, aL=.1, aR=.1, elb=.45, eL=0, eR=0, sway=0, sL=0, sR=0),
    "fidget": dict(IDLE, hy=-.35, hr=.45, hp=.18, aR=1.15, eR=1.45, aL=.2, eL=.2, ty=-.12, tr=0),
    "look": dict(IDLE, hy=1.5, hr=.3, hp=.12, ty=.38),
}


def pose(name):
    q = POSES[name]; o = {}
    seg = np.linalg.norm(J["HipL"] - J["KneeL"]); cf = math.acos(max(-1, min(1, 1 - q["crouch"] / (2 * seg))))
    plant = 2 * seg * math.cos(cf) * (1 - math.cos(min(abs(q["sL"]), abs(q["sR"])))) * (1 - q["gait"])      # new: the staggered stance lifts both soles, drop the hips by the same amount
    base = T([q["sway"], -q["crouch"] - plant, -q["lunge"]])
    torso = base @ piv(J["Pelvis"], A(-q["lean"], q["ty"], q["tr"] - q["sway"] * .6)); o["torso"] = torso
    hipM = (J["HipL"] + J["HipR"]) / 2
    o["pelvis"] = base @ piv(J["Pelvis"], A(-q["lean"] * .30, q["ty"] * .5, 0)) if False else base @ piv(hipM, A(-q["lean"] * .12, 0, 0))
    o["head"] = torso @ T([0, -.03 * q["lean"], -.12 * q["lean"]]) @ piv(J["Neck"], A(q["lean"] * .86 + q["hp"], q["hy"], q["hr"]))
    o["jaw"] = o["head"] @ piv(J["Jaw"], A(-q["jaw"], 0, q["jaw"] * .06))
    amp = .55
    for S in "LR":
        s = 1 if J["Hip" + S][0] >= 0 else -1; ph = q["phi"] + (0 if S == "L" else math.pi)
        tp = cf + q["s" + S] + q["gait"] * amp * math.sin(ph); kb = 2 * cf + q["gait"] * (.25 + amp * 1.3) * max(0, math.cos(ph))
        th = base @ piv(J["Hip" + S], A(tp, 0, s * r(2.5))); sh = th @ piv(J["Knee" + S], A(-kb, 0, 0)); o["thigh" + S], o["shin" + S] = th, sh
        o["foot" + S] = sh @ piv(J["Ankle" + S], A((kb - tp) * (1 - .35 * q["gait"]), 0, -s * r(2.5)))
        up = torso @ piv(J["Shoulder" + S], A(q["lean"] + q["fwd"] + q["a" + S], s * .12, s * q["out" + S])); fa = up @ piv(J["Elbow" + S], A(q["elb"] + q["e" + S], 0, q["r" + S]))
        o["uarm" + S], o["farm" + S] = up, fa; o["claws" + S] = fa @ piv(J["Wrist" + S], A(.30 if name in ("capture", "chase", "reach") else -.18, 0, 0))
    return o


if __name__ == "__main__":            # sole height in every pose (0 = on the floor)
    import os, sys
    for n in POSES:
        P = pose(n); lo = {}
        for q in P:
            v = np.load(os.path.join(sys.argv[1], q + ".npz"))["v"] - [0, ef.GROUND, 0]; lo[q] = (np.c_[v, np.ones(len(v))] @ P[q].T)[:, 1]
        print(f"{n:8s} soleL {lo['footL'].min()+ef.GROUND:+.2f} soleR {lo['footR'].min()+ef.GROUND:+.2f} clawL {lo['clawsL'].min()+ef.GROUND:+.2f} clawR {lo['clawsR'].min()+ef.GROUND:+.2f} top {max(a.max() for a in lo.values())+ef.GROUND:.2f}")

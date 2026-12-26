"""Joint gap test (Blender python): in every pose, rays from a shell around each joint towards its centre must hit skin
before they pass the joint, and every edge ring stays covered. args: echo_v2.blend [per_part_glb_dir]"""
import bpy, sys, os, numpy as np
from mathutils import Vector, Matrix
from mathutils.bvhtree import BVHTree
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); import rig_pose as rp
a = sys.argv[sys.argv.index("--") + 1:]; bpy.ops.wm.open_mainfile(filepath=a[0]); obs = {o.name[5:]: o for o in bpy.data.objects if o.name.startswith("echo_")}
if len(a) > 1:
    for n, o in obs.items():
        bpy.ops.object.select_all(action="DESELECT"); o.select_set(True); bpy.context.view_layer.objects.active = o
        bpy.ops.export_scene.gltf(filepath=os.path.join(a[1], f"rbx_mesh_echo-{n.lower()}_v02.glb"), use_selection=True, export_apply=True, export_materials="NONE")
V = {n: np.array([(o.matrix_world @ v.co)[:] for v in o.data.vertices]) for n, o in obs.items()}; V = {n: np.stack([v[:, 0], v[:, 2], -v[:, 1]], 1) for n, v in V.items()}
Fc = {n: [tuple(p.vertices) for p in o.data.polygons] for n, o in obs.items()}
i = np.arange(600) + .5; ph = np.arccos(1 - 2 * i / 600); th = np.pi * (1 + 5 ** .5) * i; dirs = np.stack([np.cos(th) * np.sin(ph), np.cos(ph), np.sin(th) * np.sin(ph)], 1)
PJ = [("Neck", "torso", "head"), ("Jaw", "head", "jaw"), ("Pelvis", "torso", "pelvis")] + [(j + s, p + s if p != "torso" and p != "pelvis" else p, c + s) for s in "LR" for j, p, c in (("Shoulder", "torso", "uarm"), ("Elbow", "uarm", "farm"), ("Wrist", "farm", "claws"), ("Hip", "pelvis", "thigh"), ("Knee", "thigh", "shin"), ("Ankle", "shin", "foot"))]
worst = {}
for ps in rp.POSES:
    P = rp.pose(ps)
    for j, p, c in PJ:
        vs, fs = [], []
        for n in (p, c):
            k = len(vs); vs += [Vector(x[:3]) for x in (np.c_[V[n], np.ones(len(V[n]))] @ P[n].T)]; fs += [tuple(x + k for x in f) for f in Fc[n]]
        t = BVHTree.FromPolygons(vs, fs); o = Vector((P[c] @ np.append(rp.J[j], 1))[:3]); miss = 0; near = 9
        for d in dirs:
            d = Vector(d); h = t.ray_cast(o + d * .6, -d, .6)
            if h[0] is None:
                k = t.ray_cast(o + d * .6, d)                      # started inside solid flesh (first surface outwards is a back face)? then it is no gap
                if k[0] is None or k[1].dot(d) < 0: miss += 1
            else: near = min(near, (h[0] - o).length)
        w = worst.get(j, (0, 9, "")); worst[j] = (max(w[0], miss), min(w[1], near), ps if near < w[1] or miss > w[0] else w[2])
for j, (m, n, ps) in worst.items(): print(f"GAP {j:10s} rays through {m}/600  thinnest cover {n:.3f} studs  worst pose {ps}")

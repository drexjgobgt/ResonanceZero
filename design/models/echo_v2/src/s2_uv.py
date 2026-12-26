"""Stage 2 (Blender python): objects at their joints, one shared UV atlas, tangents. args: cache_dir"""
import bpy, bmesh, sys, os, numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import echo_field as ef
C = sys.argv[sys.argv.index("--") + 1]
WEIGHT = dict(head=1.55, jaw=1.45, claws=1.15, farm=1., torso=1., pelvis=.8, uarm=.95, thigh=.8, shin=.8, foot=.85)
PIV = dict(head="Neck", jaw="Jaw", torso="Pelvis", pelvis="Pelvis", uarm="Shoulder", farm="Elbow", claws="Wrist", thigh="Hip", shin="Knee", foot="Ankle")
bpy.ops.wm.read_factory_settings(use_empty=True)
obs = []
for part in ef.PARTS:
    d = np.load(os.path.join(C, part + ".npz")); v = d["v"]; key = part if part in PIV else part[:-1]
    piv = ef.J[PIV[key] + ("" if key == part else part[-1])]; q = v - piv
    me = bpy.data.meshes.new("echo_" + part); me.from_pydata(np.stack([q[:, 0], -q[:, 2], q[:, 1]], 1).tolist(), [], d["f"].tolist()); me.shade_smooth()
    ob = bpy.data.objects.new("echo_" + part, me); ob.location = (piv[0], -piv[2], piv[1] - ef.GROUND); bpy.context.collection.objects.link(ob); obs.append(ob)
    f = ef.build(part); c = v[d["f"]].mean(1); cap = np.zeros(len(c), bool)
    for o, dr, r, rx in f.cuts:
        n = np.cross(v[d["f"][:, 1]] - v[d["f"][:, 0]], v[d["f"][:, 2]] - v[d["f"][:, 0]]); n /= np.maximum(np.linalg.norm(n, axis=1), 1e-12)[:, None]
        h = (c - o) @ dr - .016; near = np.linalg.norm(c - o, axis=1) < rx + .35
        cap |= near & ((h > .004) | ((h > -.008) & (n @ dr > .75)))
    at = me.attributes.new("cap", "BOOLEAN", "FACE"); at.data.foreach_set("value", cap)
    bm = bmesh.new(); bm.from_mesh(me)
    for e in bm.edges:
        if len(e.link_faces) == 2 and cap[e.link_faces[0].index] != cap[e.link_faces[1].index]: e.smooth = False; e.seam = True
    bm.to_mesh(me); bm.free()
bpy.ops.object.select_all(action="DESELECT")
for ob in obs: ob.select_set(True)
bpy.context.view_layer.objects.active = obs[0]
bpy.ops.object.mode_set(mode="EDIT"); bpy.ops.mesh.select_all(action="SELECT")
bpy.ops.uv.smart_project(angle_limit=1.25, island_margin=.002, area_weight=.3)
bpy.ops.uv.select_all(action="SELECT"); bpy.ops.uv.average_islands_scale(); bpy.ops.object.mode_set(mode="OBJECT")
for ob in obs:
    k = ob.name[5:]; k = k if k in WEIGHT else k[:-1]; uv = ob.data.uv_layers.active.data; a = np.zeros(len(uv) * 2); uv.foreach_get("uv", a); a *= WEIGHT[k]
    cap = np.zeros(len(ob.data.polygons), bool); ob.data.attributes["cap"].data.foreach_get("value", cap)
    a = a.reshape(-1, 2); a[np.repeat(cap, 3)] *= .45; uv.foreach_set("uv", a.ravel())       # hidden caps get few texels
bpy.ops.object.mode_set(mode="EDIT"); bpy.ops.mesh.select_all(action="SELECT"); bpy.ops.uv.select_all(action="SELECT")
bpy.ops.uv.pack_islands(rotate=True, scale=True, margin_method="FRACTION", margin=.0011, shape_method="CONCAVE"); bpy.ops.object.mode_set(mode="OBJECT")
tot = 0
for ob in obs:
    me = ob.data; me.uv_layers.active.name = "UVMap"; me.calc_tangents(); n = len(me.loops); g = lambda c, a, k: (lambda b: (c.foreach_get(a, b), b.reshape(-1, k) if k > 1 else b)[1])(np.zeros(n * k))
    uv = np.zeros(n * 2); me.uv_layers.active.data.foreach_get("uv", uv); vi = np.zeros(n, int); me.loops.foreach_get("vertex_index", vi); cap = np.zeros(len(me.polygons), bool); me.attributes["cap"].data.foreach_get("value", cap)
    co = np.zeros(len(me.vertices) * 3); me.vertices.foreach_get("co", co); co = co.reshape(-1, 3) + np.array(ob.location) + [0, 0, ef.GROUND]
    R = lambda a: np.stack([a[:, 0], a[:, 2], -a[:, 1]], 1)
    u = uv.reshape(-1, 3, 2); ar = np.abs(np.cross(u[:, 1] - u[:, 0], u[:, 2] - u[:, 0])).sum() / 2; tot += ar
    np.savez(os.path.join(C, "uv_" + ob.name[5:] + ".npz"), p=R(co)[vi], n=R(g(me.loops, "normal", 3)), t=R(g(me.loops, "tangent", 3)), s=g(me.loops, "bitangent_sign", 1), uv=uv.reshape(-1, 2), cap=cap)
    me.free_tangents()
print(f"S2 uv coverage {tot:.3f} tris {sum(len(o.data.polygons) for o in obs)}")
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(C, "stage2.blend"))

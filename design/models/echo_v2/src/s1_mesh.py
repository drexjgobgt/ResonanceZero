"""Stage 1 (Blender python): sculpt field -> dense surface -> decimated low poly. args: cache_dir part..."""
import bpy, bmesh, sys, os, time, numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import echo_field as ef
a = sys.argv[sys.argv.index("--") + 1:]; out, parts = a[0], a[1:]
TRIS = dict(head=5600, jaw=2300, torso=5600, pelvis=1300, uarm=1000, farm=1100, claws=2500, thigh=1000, shin=950, foot=950)
STEP = dict(head=.021, jaw=.014, torso=.030, pelvis=.028, uarm=.022, farm=.018, claws=.0125, thigh=.024, shin=.020, foot=.0145)
os.makedirs(out, exist_ok=True)
for part in parts:
    t = time.time(); key = part if part in TRIS else part[:-1]; f = ef.build(part)
    V, Q = ef.polygonise(f, STEP[key] * 1.25); V = ef.project(f, V, 2, 1, STEP[key])
    me = bpy.data.meshes.new(part); me.from_pydata(V.tolist(), [], Q.tolist()); me.validate()
    bm = bmesh.new(); bm.from_mesh(me)
    # keep the largest shell (drops buried specks)
    seen = set(); shells = []
    for v in bm.verts:
        if v in seen: continue
        st = [v]; seen.add(v); sh = []
        while st:
            x = st.pop(); sh.append(x)
            for e in x.link_edges:
                y = e.other_vert(x)
                if y not in seen: seen.add(y); st.append(y)
        shells.append(sh)
    shells.sort(key=len); drop = [v for sh in shells[:-1] for v in sh]; bmesh.ops.delete(bm, geom=drop, context="VERTS")
    bmesh.ops.triangulate(bm, faces=bm.faces[:]); bm.to_mesh(me); n0 = len(bm.faces); bm.free()
    ob = bpy.data.objects.new(part, me); bpy.context.collection.objects.link(ob); bpy.context.view_layer.objects.active = ob
    m = ob.modifiers.new("d", "DECIMATE"); m.ratio = TRIS[key] / n0; m.use_collapse_triangulate = True
    bpy.ops.object.modifier_apply(modifier="d")
    bm = bmesh.new(); bm.from_mesh(me)
    bmesh.ops.dissolve_degenerate(bm, dist=1e-4, edges=bm.edges[:]); bmesh.ops.triangulate(bm, faces=bm.faces[:])
    for _ in range(3):      # collapse can leave rare non-manifold edges or pinholes: remove and refill
        bad = [e for e in bm.edges if len(e.link_faces) > 2]
        if bad: bmesh.ops.delete(bm, geom=list({x for e in bad for x in e.link_faces}), context="FACES")
        bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context="VERTS")
        op = [e for e in bm.edges if len(e.link_faces) == 1]
        if op: bmesh.ops.holes_fill(bm, edges=op, sides=0); bmesh.ops.triangulate(bm, faces=bm.faces[:])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:]); bm.verts.index_update()
    v = np.array([x.co[:] for x in bm.verts]); fc = np.array([[x.index for x in q.verts] for q in bm.faces])
    nm = sum(1 for e in bm.edges if len(e.link_faces) != 2); vol = bm.calc_volume(); bm.free()
    np.savez(os.path.join(out, part + ".npz"), v=v, f=fc)
    print(f"S1 {part} dense {n0} low {len(fc)} shells {len(shells)} nonmanifold {nm} vol {vol:.3f} {time.time()-t:.1f}s", flush=True)

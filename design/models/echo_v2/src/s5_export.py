"""Stage 5 (Blender python): .blend, .glb, .fbx, manifest.json and re-import check. args: stage2.blend"""
import bpy, bmesh, sys, os, json, numpy as np
from mathutils import Vector
D = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, D); OUT = os.path.normpath(os.path.join(D, ".."))
import echo_field as ef
bpy.ops.wm.open_mainfile(filepath=sys.argv[sys.argv.index("--") + 1]); obs = [o for o in bpy.data.objects if o.name.startswith("echo_")]
m = bpy.data.materials.new("RZ_EchoV2"); m.use_nodes = True; nt = m.node_tree; b = nt.nodes["Principled BSDF"]
for f, cs, sock in (("echo_color.png", "sRGB", "Base Color"), ("echo_roughness.png", "Non-Color", "Roughness"), ("echo_normal.png", "Non-Color", None)):
    n = nt.nodes.new("ShaderNodeTexImage"); n.image = bpy.data.images.load(os.path.join(OUT, "textures", f)); n.image.colorspace_settings.name = cs; src = n.outputs[0]
    if sock is None: k = nt.nodes.new("ShaderNodeNormalMap"); nt.links.new(src, k.inputs["Color"]); src = k.outputs[0]; sock = "Normal"
    nt.links.new(src, b.inputs[sock])
PIV = dict(head="Neck", jaw="Jaw", torso="Pelvis", pelvis=None, uarm="Shoulder", farm="Elbow", claws="Wrist", thigh="Hip", shin="Knee", foot="Ankle")
PAR = dict(head="echo_torso", jaw="echo_head", torso="HumanoidRootPart", pelvis="HumanoidRootPart", uarm="echo_torso", farm="echo_uarm", claws="echo_farm", thigh="HumanoidRootPart", shin="echo_thigh", foot="echo_shin")
J = {k: v - np.array([0, ef.GROUND, 0]) for k, v in ef.J.items()}; HM = (J["HipL"] + J["HipR"]) / 2; r = lambda a: [round(float(x), 4) for x in a]
rows, cen = [], {}
for o in obs:
    p = o.name[5:]; key = p if p in PIV else p[:-1]; S = "" if key == p else p[-1]; jn = PIV[key] and PIV[key] + S; piv = J[jn] if jn else HM; me = o.data
    d = Vector((piv[0], -piv[2], piv[1])) - o.location                                    # origin = joint
    if d.length > 1e-6: me.transform(__import__("mathutils").Matrix.Translation(-d)); o.location += d
    if "cap" in me.attributes: me.attributes.remove(me.attributes["cap"])
    me.materials.clear(); me.materials.append(m); bpy.context.view_layer.update()
    v = np.array([(o.matrix_world @ x.co)[:] for x in me.vertices]); v = np.stack([v[:, 0], v[:, 2], -v[:, 1]], 1); lo, hi = v.min(0), v.max(0); c = (lo + hi) / 2; cen[o.name] = c
    bm = bmesh.new(); bm.from_mesh(me); op = sum(1 for e in bm.edges if len(e.link_faces) != 2); vol = bm.calc_volume(); dg = sum(1 for f in bm.faces if f.calc_area() < 1e-9); bm.free()
    uv = np.array([l.uv[:] for l in me.uv_layers.active.data])
    rows.append(dict(name=o.name, triangles=len(me.polygons), size=r(hi - lo), joint=jn or "HipCenter", pivot_hrp=r(piv), center_hrp=r(c), pivot_in_part=r(piv - c), parent=PAR[key] + (S if key in ("farm", "claws", "shin", "foot") else ""),
                     open_or_nonmanifold_edges=op, degenerate_faces=dg, volume=round(vol, 4), uv_in_0_1=bool(uv.min() >= 0 and uv.max() <= 1)))
for q in rows:
    pc = cen.get(q["parent"], np.zeros(3)); q["motor_C0_from_parent"] = r(np.array(q["pivot_hrp"]) - pc); q["motor_C1"] = q["pivot_in_part"]
tot = sum(q["triangles"] for q in rows); allv = np.array([[(o.matrix_world @ x.co)[i] for i in (0, 2)] for o in obs for x in o.data.vertices])
man = dict(asset="RZ_ENT_Echo_v4 (echo_v2 organic)", units="studs", axes="Roblox: +Y up, front = -Z, suffix L = +X (same as rig v3)", hrp_origin="HumanoidRootPart centre, sole at HRP y -4.64 (same as rig v3)",
           rest_height=round(float(np.ptp(allv[:, 1])), 3), total_triangles=tot,
           notes=dict(center_hrp="bounding box centre in HRP space. CFrame.new(center_hrp) is the rest CFrame of the MeshPart relative to HRP, which is what the controller stores as restLocal (its Motor6D C0, Part0 = HRP).",
                      motor_C0_from_parent="only for a true parent-child joint chain: C0 = pivot in the parent part's space, C1 = pivot in the child's space, no rotation."),
           textures=dict(ColorMap="textures/echo_color.png", NormalMap="textures/echo_normal.png (OpenGL, +Y)", RoughnessMap="textures/echo_roughness.png", MetalnessMap=None),
           joint_attributes={"J_" + k: r(v) for k, v in J.items()}, parts=rows)
json.dump(man, open(os.path.join(OUT, "manifest.json"), "w"), indent=1)
for o in bpy.data.objects: o.select_set(o in obs)
bpy.context.view_layer.objects.active = obs[0]
bpy.ops.export_scene.gltf(filepath=os.path.join(OUT, "echo_v2.glb"), export_format="GLB", use_selection=True, export_apply=True, export_yup=True, export_tangents=False, export_animations=False)
bpy.ops.export_scene.fbx(filepath=os.path.join(OUT, "echo_v2.fbx"), use_selection=True, object_types={"MESH"}, apply_scale_options="FBX_SCALE_UNITS", axis_forward="-Z", axis_up="Y", mesh_smooth_type="OFF", bake_anim=False, path_mode="STRIP")
for im in bpy.data.images:
    if im.filepath: im.filepath = "//textures/" + os.path.basename(im.filepath)
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, "echo_v2.blend"), compress=True, relative_remap=False)
bad = [q["name"] for q in rows if q["open_or_nonmanifold_edges"] or q["degenerate_faces"] or q["volume"] <= 0 or not q["uv_in_0_1"] or q["triangles"] >= 10000]
print("S5 parts", len(rows), "tris", tot, "height", man["rest_height"], "BAD", bad)
for ext in ("glb", "fbx"):                                                                  # independent re-import
    bpy.ops.wm.read_factory_settings(use_empty=True); fp = os.path.join(OUT, "echo_v2." + ext)
    bpy.ops.import_scene.gltf(filepath=fp) if ext == "glb" else bpy.ops.import_scene.fbx(filepath=fp)
    err = 0
    for q in rows:
        o = bpy.data.objects[q["name"]]; v = np.array([(o.matrix_world @ x.co)[:] for x in o.data.vertices]); v = np.stack([v[:, 0], v[:, 2], -v[:, 1]], 1); err = max(err, np.abs((v.min(0) + v.max(0)) / 2 - q["center_hrp"]).max(), np.abs(np.ptp(v, 0) - q["size"]).max())
    print("S5 reimport", ext, "tris", sum(len(o.data.polygons) for o in bpy.data.objects if o.type == "MESH"), "max position/size error", round(float(err), 5))

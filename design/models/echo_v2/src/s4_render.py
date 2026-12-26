"""Stage 4 (Blender python): dark-room renders of the game meshes + baked maps. args: stage2.blend out_dir scale samples shot..."""
import bpy, sys, os, math, numpy as np
from mathutils import Vector, Matrix
D = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, D)
import echo_field as ef, rig_pose as rp
a = sys.argv[sys.argv.index("--") + 1:]; bpy.ops.wm.open_mainfile(filepath=a[0]); out, SC, SPP, shots = a[1], float(a[2]), int(a[3]), a[4:]
sc = bpy.context.scene; TX = os.path.join(D, "..", "textures"); G = -ef.GROUND
B = lambda x, y, z: Vector((x, -z, y))                 # Roblox HRP space -> Blender
CC = Matrix(((1, 0, 0, 0), (0, 0, -1, 0), (0, 1, 0, 0), (0, 0, 0, 1)))


def material():
    m = bpy.data.materials.new("RZ_EchoV2"); m.use_nodes = True; nt = m.node_tree; b = nt.nodes["Principled BSDF"]
    def tex(f, cs):
        n = nt.nodes.new("ShaderNodeTexImage"); n.image = bpy.data.images.load(os.path.join(TX, f)); n.image.colorspace_settings.name = cs; return n
    nt.links.new(tex("echo_color.png", "sRGB").outputs[0], b.inputs["Base Color"]); nt.links.new(tex("echo_roughness.png", "Non-Color").outputs[0], b.inputs["Roughness"])
    nm = nt.nodes.new("ShaderNodeNormalMap"); nt.links.new(tex("echo_normal.png", "Non-Color").outputs[0], nm.inputs["Color"]); nt.links.new(nm.outputs[0], b.inputs["Normal"]); return m


M = material(); obs = [o for o in bpy.data.objects if o.name.startswith("echo_")]; rest = {}
for o in obs: o.data.materials.clear(); o.data.materials.append(M); rest[o.name[5:]] = o.matrix_world.copy()


def wall_mat(c, sc_):
    m = bpy.data.materials.new("w"); m.use_nodes = True; nt = m.node_tree; b = nt.nodes["Principled BSDF"]; n = nt.nodes.new("ShaderNodeTexNoise"); n.inputs["Scale"].default_value = sc_; n.inputs["Detail"].default_value = 8
    r = nt.nodes.new("ShaderNodeValToRGB"); r.color_ramp.elements[0].position = .35; r.color_ramp.elements[1].position = .7; r.color_ramp.elements[0].color = [x * .3 for x in c] + [1]; r.color_ramp.elements[1].color = list(c) + [1]
    g = nt.nodes.new("ShaderNodeTexCoord"); nt.links.new(g.outputs["Object"], n.inputs["Vector"]); nt.links.new(n.outputs[0], r.inputs[0]); nt.links.new(r.outputs[0], b.inputs["Base Color"]); b.inputs["Roughness"].default_value = .7; return m


def box(c, s, m):
    bpy.ops.mesh.primitive_cube_add(size=1, location=c); o = bpy.context.object; o.scale = s; bpy.ops.object.transform_apply(location=False, rotation=False, scale=True); o.data.materials.append(m)


cm = wall_mat((.075, .072, .068), .9); n0 = set(bpy.data.objects); box((0, 0, G - .5), (40, 60, 1), cm); box((0, -9.5, 2), (40, 1, 16), cm); box((-8.5, 0, 2), (1, 60, 16), cm); box((8.5, 0, 2), (1, 60, 16), cm); box((0, 0, 8.6), (40, 60, 1), cm)
room = [o for o in bpy.data.objects if o not in n0]; r0 = {o: o.matrix_world.copy() for o in room}
w = bpy.data.worlds.new("w"); sc.world = w; w.use_nodes = True; w.node_tree.nodes["Background"].inputs[0].default_value = (.0011, .0013, .0016, 1)
aim = lambda o, t: setattr(o, "rotation_euler", (t - o.location).to_track_quat("-Z", "Y").to_euler())
fl = bpy.data.lights.new("flash", "SPOT"); fl.spot_size = math.radians(48); fl.spot_blend = .55; fl.shadow_soft_size = .06; fl.color = (1, .94, .84); flo = bpy.data.objects.new("flash", fl); sc.collection.objects.link(flo)
rm = bpy.data.lights.new("rim", "AREA"); rm.size = .8; rm.color = (.50, .74, 1); rmo = bpy.data.objects.new("rim", rm); sc.collection.objects.link(rmo)
cam = bpy.data.cameras.new("c"); co = bpy.data.objects.new("c", cam); sc.collection.objects.link(co); sc.camera = co; cam.sensor_fit = "VERTICAL"; cam.sensor_height = 24
sc.render.engine = "CYCLES"; sc.cycles.samples = SPP; sc.cycles.use_denoising = True; sc.cycles.max_bounces = 3; sc.cycles.use_adaptive_sampling = True; sc.cycles.adaptive_threshold = .03
sc.view_settings.view_transform = "AgX"; sc.view_settings.look = "AgX - Medium High Contrast"
EYE = G + 4.7
# name: pose, azimuth, distance, camera height, target (x,y,z HRP), fov, (w,h), flash W, rim W, jaw override
SH = {
    "front": ("idle", 0, 11.5, EYE, (0, -1.0, -.6), 46, (800, 1100), 620, 260, None),
    "threequarter": ("idle", 38, 11.5, EYE, (0, -1.0, -.6), 46, (800, 1100), 620, 260, None),
    "back": ("idle", 180, 11.5, EYE, (0, -1.0, -.4), 46, (800, 1100), 520, 200, None),
    "side": ("idle", 90, 11.5, EYE, (0, -1.0, -.8), 46, (800, 1100), 620, 260, None),
    "face_closed": ("idle", 8, 3.9, 2.0, "head", 34, (1000, 1000), 70, 150, 0.),
    "face_open": ("idle", 8, 3.9, 2.0, "head", 34, (1000, 1000), 70, 150, 1.08),
    "face_3q_open": ("idle", 52, 3.9, 2.2, "head", 36, (1000, 1000), 70, 150, 1.08),
    "reach": ("reach", -30, 9.0, EYE, (-.3, -.9, -1.5), 54, (1000, 1000), 430, 260, None),
    "capture": ("capture", 30, 10, EYE, (0, -.6, -2), 54, (1000, 900), 420, 260, None),
    "chase": ("chase", 32, 11., EYE, (0, -1.3, -1.), 46, (1000, 1000), 560, 260, None),
    "game_15studs": ("idle", 0, 15, EYE, (0, -.6, 0), 70, (1550, 654), 900, 200, None),
    "crouch": ("crouch", 50, 9.5, EYE, (0, -2, -1), 46, (900, 900), 480, 260, None),
    "fidget": ("fidget", 20, 10, EYE, (0, -.8, -.6), 46, (800, 1000), 560, 260, None),
    "look": ("look", 20, 10, EYE, (0, -.8, -.6), 46, (800, 1000), 560, 260, None),
}
for s in shots:
    ps, az, dist, ch, tg, fov, res, fw, rw, jaw = SH[s]
    if jaw is not None: rp.POSES[ps] = dict(rp.POSES[ps], jaw=jaw)
    P = rp.pose(ps)
    for o in obs: o.matrix_world = CC @ Matrix(P[o.name[5:]].tolist()) @ CC.inverted() @ rest[o.name[5:]]
    if tg == "head": tg = tuple((P["head"] @ np.append(rp.J["Neck"] + [0, .22, -.35], 1))[:3]); ch = tg[1] + .1 - (.25 if jaw else 0); tg = (tg[0], tg[1] - (.12 if jaw else 0), tg[2])
    for o in room: o.matrix_world = Matrix.Rotation(-math.radians(az), 4, "Z") @ r0[o]
    t = B(*tg); A = math.radians(az); d = Vector((math.sin(A), math.cos(A), 0))
    co.location = Vector((t.x, t.y, ch)) + d * dist; aim(co, t); cam.angle = math.radians(fov)
    side = co.rotation_euler.to_matrix() @ Vector((1, 0, 0)); flo.location = co.location + side * dist * .07 - Vector((0, 0, dist * .035)); aim(flo, t + Vector((0, 0, .5 if dist > 6 else 0))); fl.energy = fw * 9
    rmo.location = t - d * min(dist * .45, 5) - side * min(dist * .38, 4.2) + Vector((0, 0, min(dist * .5, 4.6))); aim(rmo, t + Vector((0, 0, .8))); rm.energy = rw
    sc.render.resolution_x, sc.render.resolution_y = int(res[0] * SC), int(res[1] * SC); sc.render.filepath = os.path.join(out, s + ".png"); bpy.ops.render.render(write_still=True); print("S4", s, flush=True)

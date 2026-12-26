"""quick clay look at stage 1 output. args: cache out.png az el dist tx ty tz lens [parts]"""
import bpy, sys, os, math, numpy as np
from mathutils import Vector
a = sys.argv[sys.argv.index("--") + 1:]; cache, out = a[:2]; views = [list(map(float, x.split(","))) for x in a[2].split("/")]; only = a[3:]
bpy.ops.wm.read_factory_settings(use_empty=True); sc = bpy.context.scene
mt = bpy.data.materials.new("c"); mt.use_nodes = True; b = mt.node_tree.nodes["Principled BSDF"]; b.inputs[0].default_value = (.45, .42, .39, 1); b.inputs["Roughness"].default_value = .5
for fn in os.listdir(cache):
    n = fn[:-4]
    if not fn.endswith(".npz") or (only and n not in only): continue
    d = np.load(os.path.join(cache, fn)); v = d["v"]; me = bpy.data.meshes.new(n)
    me.from_pydata([(x, z, y) for x, y, z in v], [], d["f"][:, ::-1].tolist()); me.shade_smooth(); me.materials.append(mt)   # view frame: mirrored axes (x,z,y), front = -Y
    sc.collection.objects.link(bpy.data.objects.new(n, me))
def light(p, t, e, s, c=(1, 1, 1)):
    l = bpy.data.lights.new("l", "AREA"); l.energy = e; l.size = s; l.color = c; o = bpy.data.objects.new("l", l); o.location = p; o.rotation_euler = (Vector(t) - Vector(p)).to_track_quat("-Z", "Y").to_euler(); sc.collection.objects.link(o)
light((-5, -7, 12), (0, 0, 5), 900, 2); light((7, 5, 9), (0, 0, 6), 700, 2, (.7, .85, 1))
w = bpy.data.worlds.new("w"); sc.world = w; w.use_nodes = True; w.node_tree.nodes["Background"].inputs[0].default_value = (.05, .05, .06, 1)
cam = bpy.data.cameras.new("c"); co = bpy.data.objects.new("c", cam); sc.collection.objects.link(co); sc.camera = co
sc.render.engine = "BLENDER_WORKBENCH"; sh = sc.display.shading; sh.light = "MATCAP"; sh.studio_light = "clay_brown.exr"; sh.show_cavity = True; sh.cavity_type = "BOTH"
sc.render.resolution_x, sc.render.resolution_y = 560, 720; sc.view_settings.view_transform = "Standard"
for i, (az, el, dist, tx, ty, tz, lens) in enumerate(views):
    t = Vector((tx, tz, ty)); A, E = math.radians(az), math.radians(el)
    co.location = t + Vector((math.sin(A) * math.cos(E), -math.cos(A) * math.cos(E), math.sin(E))) * dist
    co.rotation_euler = (t - co.location).to_track_quat("-Z", "Y").to_euler(); cam.lens = lens
    sc.render.filepath = f"{out}_{i}.png"; bpy.ops.render.render(write_still=True)

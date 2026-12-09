# Usage: blender -b --factory-startup -P jumpscare_echo.py -- <outdir> [frames e.g. 1,6,12] [samples] [w] [h]
import bpy, sys, os, math, mathutils
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from jumpscare_common import *

argv = sys.argv[sys.argv.index("--")+1:] if "--" in sys.argv else []
OUT = argv[0] if argv else "C:/tmp/echo"
FRAMES = [int(f) for f in argv[1].split(",")] if len(argv) > 1 and argv[1] != "all" else list(range(1, 13))
SAMPLES = int(argv[2]) if len(argv) > 2 else 48
W = int(argv[3]) if len(argv) > 3 else 1024
H = int(argv[4]) if len(argv) > 4 else 576

reset(); setup_render(W, H, SAMPLES)
bpy.ops.import_scene.gltf(filepath=r"D:\Resonanze Zero\assets\forma\uv\RZ_ENT_Echo_v3_rig.glb")
objs = {o.name: o for o in bpy.data.objects if o.type == "MESH"}
for o in objs.values():
    mw = o.matrix_world.copy(); o.parent = None; o.matrix_world = mw
bpy.context.view_layer.update()
# smooth shading
for o in objs.values():
    for p in o.data.polygons: p.use_smooth = True
    mod = o.modifiers.new("ws", "WEIGHTED_NORMAL")

flesh = flesh_material("EchoFlesh", base=(0.018,0.02,0.026), vein=(0.09,0.012,0.016), wet=0.5, scale=14.0)
claw = simple_material("Claw", (0.012,0.011,0.01), rough=0.25, coat=0.8)
cable = simple_material("Cable", (0.02,0.022,0.025), rough=0.35, metal=0.8)
eye = emissive_material("Eye", (0.2, 0.85, 1.0), 14)
core = emissive_material("Core", (0.15, 0.6, 0.9), 4)
for n, o in objs.items():
    if "eyes" in n: set_mat(o, eye)
    elif "core" in n: set_mat(o, core)
    elif "claws" in n: set_mat(o, claw)
    elif "cables" in n: set_mat(o, cable)
    else: set_mat(o, flesh)

# extra horror: maw of teeth under the eyes + drool strands
mouthMat = simple_material("Maw", (0.012,0.0,0.002), rough=0.3, coat=0.6)
toothMat = simple_material("Tooth", (0.22,0.19,0.14), rough=0.4, coat=0.3)
bpy.ops.mesh.primitive_uv_sphere_add(radius=1, location=(0,-0.16,2.6), segments=32, ring_count=16)
maw = bpy.context.active_object; maw.name = "maw"; maw.scale = (0.14,0.07,0.1); set_mat(maw, mouthMat)
teeth = []
for i in range(14):
    a = (i/14) * 2*math.pi
    x, z = 0.12*math.cos(a), 2.6 + 0.085*math.sin(a)
    bpy.ops.mesh.primitive_cone_add(radius1=0.016, radius2=0.0, depth=0.075, location=(x,-0.205,z))
    t = bpy.context.active_object
    d = mathutils.Vector((0, -0.16, 2.6)) - t.location
    t.rotation_euler = (-d).to_track_quat("-Z", "Y").to_euler()
    t.rotation_euler.rotate_axis("X", math.radians(-35))
    set_mat(t, toothMat); teeth.append(t)

# ---- rig empties (Echo faces -Y, toward camera)
root = empty("Root", (0,0,0))
pelvis = empty("Pelvis", (0,0,1.6), root)
torso = empty("Torso", (0,0,0), pelvis)
neck = empty("Neck", (0,0,2.6)); 
shL = empty("ShL", (-0.31,0,2.36)); shR = empty("ShR", (0.31,0,2.36))
elL = empty("ElL", (-0.39,0,1.8)); elR = empty("ElR", (0.39,0,1.8))
for e in (neck, shL, shR): parent_keep(e, torso)
parent_keep(elL, shL); parent_keep(elR, shR)
def P(name, par): parent_keep(objs[name], par)
P("echo_body", torso); P("echo_core", torso); P("echo_cables", torso)
P("echo_head", neck); P("echo_eyes", neck); parent_keep(maw, neck)
for t in teeth: parent_keep(t, neck)
P("echo_uarmL", shL); P("echo_uarmR", shR)
P("echo_farmL", elL); P("echo_clawsL", elL); P("echo_farmR", elR); P("echo_clawsR", elR)
for n in ("echo_thighL","echo_thighR","echo_shinL","echo_shinR"): P(n, root)
for e in (root, pelvis, torso, neck, shL, shR, elL, elR): e.rotation_mode = "XYZ"

corridor(length=16, width=4.4, height=3.6, y0=-1.5)
cam = camera((0, -0.6, 1.62), (0, 6, 2.2), lens=22)
# player's flashlight (slightly off-axis, cool white) + distant red emergency light + rim
fl = light("SPOT", "Flashlight", (0.18, -0.55, 1.45), 140, (1.0, 0.93, 0.82), spot=48, blend=0.55, size=0.03)
aim(fl, (0, 6, 1.9))
red = light("POINT", "Emergency", (1.4, 10.5, 3.1), 120, (1.0, 0.12, 0.08), size=0.2)
rim = light("AREA", "Rim", (0, 9.5, 3.2), 120, (0.35, 0.75, 1.0), size=1.6, rot=(-60,0,0))

# ---- animation (12 frames @16fps). Distance = root y.
#   f1-2 far stare, f3 black flicker (eyes only), f4 closer head-snap, f5 black, f6-12 lunge into lens
poses = {
 1:  dict(y=7.5, rootRx=0,  torso=8,  neckRy=22, neckRx=8,  sh=-8,  el=-10, fl=1.0),
 2:  dict(y=7.3, rootRx=0,  torso=10, neckRy=30, neckRx=10, sh=-10, el=-14, fl=0.9),
 3:  dict(y=5.2, rootRx=0,  torso=14, neckRy=-28,neckRx=6,  sh=-25, el=-25, fl=0.0),
 4:  dict(y=4.4, rootRx=0,  torso=18, neckRy=-38,neckRx=14, sh=-40, el=-35, fl=1.15),
 5:  dict(y=3.0, rootRx=0,  torso=26, neckRy=10, neckRx=10, sh=-60, el=-30, fl=0.0),
 6:  dict(y=2.4, rootRx=0,  torso=34, neckRy=18, neckRx=-6, sh=-75, el=-25, fl=1.3),
 7:  dict(y=1.9, rootRx=0,  torso=40, neckRy=8,  neckRx=-14,sh=-88, el=-18, fl=1.35),
 8:  dict(y=1.5, rootRx=0,  torso=46, neckRy=-6, neckRx=-20,sh=-98, el=-12, fl=1.4),
 9:  dict(y=1.15,rootRx=0,  torso=54, neckRy=-14,neckRx=-26,sh=-104,el=-8,  fl=1.45),
 10: dict(y=1.02,rootRx=0,  torso=56, neckRy=-18,neckRx=-30,sh=-108,el=-6,  fl=1.5),
 11: dict(y=0.94,rootRx=0,  torso=57, neckRy=-20,neckRx=-32,sh=-110,el=-4,  fl=1.55),
 12: dict(y=0.9, rootRx=0,  torso=57.5, neckRy=-21,neckRx=-33,sh=-111,el=-3,  fl=1.6),
}
sc = bpy.context.scene; sc.frame_start, sc.frame_end = 1, 12
for f, p in poses.items():
    key(root, f, loc=(0.0, p["y"], 0.0))
    key(pelvis, f, loc=(0,0,1.6 - 0.0115*p["torso"]))
    key(torso, f, rot=(p["torso"], 0, 0))
    key(neck, f, rot=(p["neckRx"]*0.5 - p["torso"]*0.72, p["neckRy"], 0))
    key(shL, f, rot=(p["sh"], 0, -14 - abs(p["sh"])*0.12)); key(shR, f, rot=(p["sh"]*0.92, 0, 14 + abs(p["sh"])*0.12))
    key(elL, f, rot=(p["el"], 0, 0)); key(elR, f, rot=(p["el"]*1.2, 0, 0))
    fl.data.energy = 140 * p["fl"]; fl.data.keyframe_insert("energy", frame=f)
    rim.data.energy = 120 * max(p["fl"], 0.15); rim.data.keyframe_insert("energy", frame=f)
    red.data.energy = 120 * (0.3 if p["fl"] == 0 else 1.0); red.data.keyframe_insert("energy", frame=f)
for o in (root, pelvis, torso, neck, shL, shR, elL, elR):
    if o.animation_data and o.animation_data.action:
        try:
            for fc in o.animation_data.action.fcurves:
                for kp in fc.keyframe_points: kp.interpolation = "LINEAR"
        except Exception: pass

os.makedirs(OUT, exist_ok=True)
for f in FRAMES:
    sc.frame_set(f)
    sc.render.filepath = os.path.join(OUT, f"echo_{f:02d}.png")
    bpy.ops.render.render(write_still=True)
    print("RENDERED", f)

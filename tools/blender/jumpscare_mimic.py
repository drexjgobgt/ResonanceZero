# Usage: blender -b --factory-startup -P jumpscare_mimic.py -- <outdir> [frames|all] [samples] [w] [h]
# The Mimic: a stolen blocky player avatar, skin splitting with Echo resonance light, jaw unhinged.
import bpy, sys, os, math, mathutils
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from jumpscare_common import *

argv = sys.argv[sys.argv.index("--")+1:] if "--" in sys.argv else []
OUT = argv[0] if argv else "C:/tmp/mimic"
FRAMES = [int(f) for f in argv[1].split(",")] if len(argv) > 1 and argv[1] != "all" else list(range(1, 13))
SAMPLES = int(argv[2]) if len(argv) > 2 else 48
W = int(argv[3]) if len(argv) > 3 else 1024
H = int(argv[4]) if len(argv) > 4 else 576
reset(); setup_render(W, H, SAMPLES)

def infected_skin(name, base, crack=(0.25,0.85,1.0), strength=6.0, scale=6.0):
    m = flesh_material(name, base=base, vein=tuple(c*0.4 for c in base), wet=0.2, scale=scale, bump=0.35)
    nt = m.node_tree; P = nt.nodes["Principled BSDF"]
    tc = node(nt, "ShaderNodeTexCoord", (-1200, -500))
    v = node(nt, "ShaderNodeTexVoronoi", (-950, -500), Scale=scale*0.9); v.feature = "DISTANCE_TO_EDGE"
    nt.links.new(tc.outputs["Object"], v.inputs["Vector"])
    mask = node(nt, "ShaderNodeTexNoise", (-950, -750), Scale=2.2, Detail=3.0)
    nt.links.new(tc.outputs["Object"], mask.inputs["Vector"])
    r = nt.nodes.new("ShaderNodeValToRGB"); r.location = (-700, -500)
    r.color_ramp.elements[0].position = 0.0; r.color_ramp.elements[0].color = (1,1,1,1)
    r.color_ramp.elements[1].position = 0.018; r.color_ramp.elements[1].color = (0,0,0,1)
    nt.links.new(v.outputs["Distance"], r.inputs["Fac"])
    mr = nt.nodes.new("ShaderNodeValToRGB"); mr.location = (-700, -750)
    mr.color_ramp.elements[0].position = 0.5; mr.color_ramp.elements[1].position = 0.62
    nt.links.new(mask.outputs["Fac"], mr.inputs["Fac"])
    mul = node(nt, "ShaderNodeMath", (-450, -600)); mul.operation = "MULTIPLY"
    nt.links.new(r.outputs["Color"], mul.inputs[0]); nt.links.new(mr.outputs["Color"], mul.inputs[1])
    s = node(nt, "ShaderNodeMath", (-250, -600)); s.operation = "MULTIPLY"; s.inputs[1].default_value = strength
    nt.links.new(mul.outputs[0], s.inputs[0])
    P.inputs["Emission Color"].default_value = (*crack, 1)
    nt.links.new(s.outputs[0], P.inputs["Emission Strength"])
    return m

skin = infected_skin("DeadSkin", (0.1, 0.092, 0.085), strength=3.0)
shirt = infected_skin("Shirt", (0.03, 0.05, 0.07), strength=1.0, scale=4.0)
pants = flesh_material("Pants", base=(0.03,0.03,0.035), vein=(0.012,0.012,0.014), wet=0.05, scale=5.0, bump=0.25)
voidm = simple_material("Void", (0,0,0), rough=1.0)
pupil = emissive_material("Pupil", (1.0, 0.92, 0.8), 8)
throat = simple_material("Throat", (0.025,0.0,0.004), rough=0.35, coat=0.5)
tooth = simple_material("Tooth", (0.3,0.27,0.2), rough=0.4, coat=0.3)

def rbox(name, size, loc, mat, bevel=0.06):
    bpy.ops.mesh.primitive_cube_add(size=1, location=loc)
    o = bpy.context.active_object; o.name = name; o.scale = size
    bpy.ops.object.transform_apply(scale=True)
    b = o.modifiers.new("bev", "BEVEL"); b.width = bevel; b.segments = 3
    for p in o.data.polygons: p.use_smooth = True
    set_mat(o, mat); return o

# body in bind pose, facing -Y (toward camera)
legL = rbox("legL", (0.38,0.38,0.9), (-0.2,0,0.45), pants)
legR = rbox("legR", (0.38,0.38,0.9), (0.2,0,0.45), pants)
torsoM = rbox("torso", (0.8,0.42,0.8), (0,0,1.3), shirt)
armL = rbox("armL", (0.34,0.34,1.25), (-0.6,0,1.08), skin)   # too long arms
armR = rbox("armR", (0.34,0.34,1.25), (0.6,0,1.08), skin)
# fingers / claws
claws = []
for side in (-1, 1):
    for i in range(4):
        bpy.ops.mesh.primitive_cone_add(radius1=0.03, radius2=0.004, depth=0.32, location=(side*0.6 + (i-1.5)*0.07, -0.05, 0.3))
        c = bpy.context.active_object; c.rotation_euler = (math.radians(180+12), 0, 0); set_mat(c, tooth); claws.append((side, c))
# head: rounded cylinder, upper skull + separate jaw
bpy.ops.mesh.primitive_cylinder_add(radius=0.3, depth=0.34, vertices=48, location=(0,0,2.03))
head = bpy.context.active_object; head.name = "head"; b = head.modifiers.new("bev","BEVEL"); b.width = 0.1; b.segments = 4
for p in head.data.polygons: p.use_smooth = True
set_mat(head, skin)
bpy.ops.mesh.primitive_cylinder_add(radius=0.28, depth=0.16, vertices=48, location=(0,0,1.79))
jaw = bpy.context.active_object; jaw.name = "jaw"; b = jaw.modifiers.new("bev","BEVEL"); b.width = 0.06; b.segments = 3
for p in jaw.data.polygons: p.use_smooth = True
set_mat(jaw, skin)
# mouth cavity + teeth rows
bpy.ops.mesh.primitive_uv_sphere_add(radius=1, location=(0,-0.12,1.87)); cav = bpy.context.active_object; cav.scale = (0.22,0.2,0.16); set_mat(cav, throat)
upper, lower = [], []
for i in range(11):
    x = -0.2 + i*0.04
    bpy.ops.mesh.primitive_cone_add(radius1=0.018, radius2=0.002, depth=0.09, location=(x,-0.27,1.86)); t = bpy.context.active_object
    t.rotation_euler = (math.radians(180),0,0); set_mat(t, tooth); upper.append(t)
    bpy.ops.mesh.primitive_cone_add(radius1=0.018, radius2=0.002, depth=0.08, location=(x,-0.26,1.86)); t = bpy.context.active_object
    set_mat(t, tooth); lower.append(t)
# eyes: hollow black sockets with pinpoints; stretched smile line painted onto the skull
eyes = []
for side in (-1, 1):
    ez = 2.07 + (0.025 if side > 0 else -0.01)
    bpy.ops.mesh.primitive_uv_sphere_add(radius=1, location=(side*0.115,-0.28,ez)); e = bpy.context.active_object; e.scale = (0.07,0.035,0.125); set_mat(e, voidm); eyes.append(e)
    bpy.ops.mesh.primitive_uv_sphere_add(radius=0.006, location=(side*0.112,-0.318,ez-0.03)); p_ = bpy.context.active_object; set_mat(p_, pupil); eyes.append(p_)

root = empty("Root", (0,0,0))
hips = empty("Hips", (0,0,0.9), root)
torsoPiv = empty("TorsoPiv", (0,0,0), hips)
neck = empty("Neck", (0,0,1.72)); jawPiv = empty("JawPiv", (0,-0.05,1.86))
shL = empty("ShL", (-0.6,0,1.62)); shR = empty("ShR", (0.6,0,1.62))
for e in (neck, shL, shR): parent_keep(e, torsoPiv)
parent_keep(jawPiv, neck)
for o in (head, cav, *upper, *eyes): parent_keep(o, neck)
for o in (jaw, *lower): parent_keep(o, jawPiv)
parent_keep(torsoM, torsoPiv); parent_keep(armL, shL); parent_keep(armR, shR)
for side, c in claws: parent_keep(c, shL if side < 0 else shR)
parent_keep(legL, root); parent_keep(legR, root)
for e in (root, hips, torsoPiv, neck, jawPiv, shL, shR): e.rotation_mode = "XYZ"

corridor(length=16, width=4.4, height=3.6, y0=-1.5)
cam = camera((0, -0.6, 1.62), (0, 6, 1.28), lens=24)
fl = light("SPOT", "Flashlight", (0.18, -0.55, 1.45), 140, (1.0, 0.93, 0.82), spot=46, blend=0.55, size=0.03)
aim(fl, (0, 6, 1.5))
red = light("POINT", "Emergency", (-1.4, 9.5, 3.1), 110, (1.0, 0.12, 0.08), size=0.2)
rim = light("AREA", "Rim", (0, 9.0, 3.2), 110, (0.35, 0.75, 1.0), size=1.6, rot=(-60,0,0))

# 12 frames @16fps
#  f1-3 a "teammate" standing with its back to you; f3-4 the head screws round 180 with the smile
#  f5 head lolls sideways and the jaw unhinges, f6 black (pinpoints only), f7-12 sprints/lunges, jaw hanging
P = {
 1:  dict(y=5.2, yaw=180, head=0,    roll=0,   jaw=0,   lean=0,  arms=0,    fl=1.0),
 2:  dict(y=5.2, yaw=180, head=-40,  roll=4,   jaw=0,   lean=0,  arms=0,    fl=1.0),
 3:  dict(y=5.2, yaw=180, head=-120, roll=8,   jaw=0,   lean=0,  arms=0,    fl=0.9),
 4:  dict(y=5.2, yaw=180, head=-180, roll=10,  jaw=8,   lean=0,  arms=0,    fl=1.1),
 5:  dict(y=5.0, yaw=180, head=-180, roll=62,  jaw=34,  lean=4,  arms=-6,   fl=1.2),
 6:  dict(y=3.6, yaw=40,  head=-30,  roll=40,  jaw=40,  lean=18, arms=-30,  fl=0.0),
 7:  dict(y=2.8, yaw=0,   head=0,    roll=28,  jaw=60,  lean=30, arms=-60,  fl=1.1),
 8:  dict(y=2.1, yaw=0,   head=0,    roll=20,  jaw=70,  lean=38, arms=-80,  fl=1.1),
 9:  dict(y=1.75,yaw=0,   head=0,    roll=14,  jaw=78,  lean=44, arms=-95,  fl=1.1),
 10: dict(y=1.5,yaw=0,   head=0,    roll=10,  jaw=84,  lean=48, arms=-104, fl=1.05),
 11: dict(y=1.35, yaw=0,   head=0,    roll=8,   jaw=88,  lean=50, arms=-110, fl=1.0),
 12: dict(y=1.28,yaw=0,   head=0,    roll=7,   jaw=90,  lean=51, arms=-112, fl=1.0),
}
sc = bpy.context.scene; sc.frame_start, sc.frame_end = 1, 12
for f, p in P.items():
    key(root, f, loc=(0, p["y"], 0), rot=(0, 0, p["yaw"]))
    key(hips, f, loc=(0, 0, 0.9 - 0.006*p["lean"]))
    key(torsoPiv, f, rot=(p["lean"], 0, 0))
    key(neck, f, rot=(-p["lean"]*1.2, p["roll"], p["head"]))
    key(jawPiv, f, rot=(p["jaw"], 0, 0))
    key(shL, f, rot=(p["arms"], 0, -10)); key(shR, f, rot=(p["arms"]*0.9, 0, 12))
    fl.data.energy = 140 * p["fl"]; fl.data.keyframe_insert("energy", frame=f)
    rim.data.energy = 110 * max(p["fl"], 0.12); rim.data.keyframe_insert("energy", frame=f)
for o in (root, hips, torsoPiv, neck, jawPiv, shL, shR):
    if o.animation_data and o.animation_data.action:
        try:
            for fc in o.animation_data.action.fcurves:
                for kp in fc.keyframe_points: kp.interpolation = "LINEAR"
        except Exception: pass
os.makedirs(OUT, exist_ok=True)
for f in FRAMES:
    sc.frame_set(f)
    sc.render.filepath = os.path.join(OUT, f"mimic_{f:02d}.png")
    bpy.ops.render.render(write_still=True)
    print("RENDERED", f)

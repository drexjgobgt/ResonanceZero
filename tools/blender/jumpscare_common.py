# Shared helpers for Resonance Zero jumpscare renders (Blender 4.5, run headless).
import bpy, math, mathutils

def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)

def setup_render(w=1024, h=576, samples=48, engine="CYCLES"):
    sc = bpy.context.scene
    sc.render.engine = engine
    sc.render.resolution_x, sc.render.resolution_y = w, h
    sc.render.resolution_percentage = 100
    sc.render.image_settings.file_format = "PNG"
    sc.render.film_transparent = False
    if engine == "CYCLES":
        sc.cycles.samples = samples
        sc.cycles.use_denoising = True
        sc.cycles.max_bounces = 4
        try:
            prefs = bpy.context.preferences.addons["cycles"].preferences
            for t in ("OPTIX", "CUDA", "HIP", "ONEAPI"):
                try:
                    prefs.compute_device_type = t
                    prefs.get_devices()
                    if any(d.type == t for d in prefs.devices):
                        for d in prefs.devices: d.use = True
                        sc.cycles.device = "GPU"; print("GPU", t); break
                except Exception: pass
        except Exception as e: print("gpu probe fail", e)
    sc.render.use_motion_blur = True
    sc.render.motion_blur_shutter = 0.6
    sc.view_settings.view_transform = "AgX"
    sc.view_settings.look = "AgX - High Contrast"
    sc.view_settings.exposure = 0.0
    world = bpy.data.worlds.new("W"); sc.world = world; world.use_nodes = True
    nt = world.node_tree; bg = nt.nodes["Background"]
    bg.inputs[0].default_value = (0.004, 0.005, 0.007, 1); bg.inputs[1].default_value = 1.0
    vol = nt.nodes.new("ShaderNodeVolumePrincipled")
    vol.inputs["Density"].default_value = 0.018
    vol.inputs["Color"].default_value = (0.6, 0.65, 0.7, 1)
    nt.links.new(vol.outputs[0], nt.nodes["World Output"].inputs["Volume"])

def node(nt, t, loc=(0,0), **inputs):
    n = nt.nodes.new(t); n.location = loc
    for k, v in inputs.items():
        n.inputs[k].default_value = v
    return n

def flesh_material(name, base=(0.035,0.04,0.05), vein=(0.22,0.02,0.025), wet=0.45, sss=(0.6,0.08,0.06), scale=9.0, bump=0.55):
    m = bpy.data.materials.new(name); m.use_nodes = True
    nt = m.node_tree; P = nt.nodes["Principled BSDF"]
    tc = node(nt, "ShaderNodeTexCoord", (-1200, 0))
    noise = node(nt, "ShaderNodeTexNoise", (-950, 200), Scale=scale, Detail=8.0, Roughness=0.62)
    nt.links.new(tc.outputs["Object"], noise.inputs["Vector"])
    vor = node(nt, "ShaderNodeTexVoronoi", (-950, -150), Scale=scale*0.7)
    vor.feature = "DISTANCE_TO_EDGE"
    nt.links.new(tc.outputs["Object"], vor.inputs["Vector"])
    ramp = nt.nodes.new("ShaderNodeValToRGB"); ramp.location = (-700, -150)
    ramp.color_ramp.elements[0].position = 0.0; ramp.color_ramp.elements[0].color = (1,1,1,1)
    ramp.color_ramp.elements[1].position = 0.025; ramp.color_ramp.elements[1].color = (0,0,0,1)
    nt.links.new(vor.outputs["Distance"], ramp.inputs["Fac"])
    mix = node(nt, "ShaderNodeMix", (-450, 100)); mix.data_type = "RGBA"
    mix.inputs[6].default_value = (*base, 1); mix.inputs[7].default_value = (*vein, 1)
    nt.links.new(ramp.outputs["Color"], mix.inputs["Factor"])
    # mottle
    mott = node(nt, "ShaderNodeMix", (-250, 100)); mott.data_type = "RGBA"; mott.blend_type = "MULTIPLY"
    mott.inputs["Factor"].default_value = 0.6
    nt.links.new(mix.outputs[2], mott.inputs[6]); nt.links.new(noise.outputs["Color"], mott.inputs[7])
    nt.links.new(mott.outputs[2], P.inputs["Base Color"])
    P.inputs["Roughness"].default_value = 1.0 - wet
    P.inputs["Subsurface Weight"].default_value = 0.12
    P.inputs["Subsurface Radius"].default_value = sss
    P.inputs["Coat Weight"].default_value = wet
    P.inputs["Coat Roughness"].default_value = 0.12
    b = node(nt, "ShaderNodeBump", (-250, -250), Strength=bump, Distance=0.02)
    add = node(nt, "ShaderNodeMath", (-450, -250)); add.operation = "ADD"
    nt.links.new(noise.outputs["Fac"], add.inputs[0]); nt.links.new(ramp.outputs["Color"], add.inputs[1])
    nt.links.new(add.outputs[0], b.inputs["Height"])
    nt.links.new(b.outputs["Normal"], P.inputs["Normal"])
    return m

def emissive_material(name, color, strength):
    m = bpy.data.materials.new(name); m.use_nodes = True
    P = m.node_tree.nodes["Principled BSDF"]
    P.inputs["Base Color"].default_value = (*color, 1)
    P.inputs["Emission Color"].default_value = (*color, 1)
    P.inputs["Emission Strength"].default_value = strength
    return m

def simple_material(name, color, rough=0.5, metal=0.0, coat=0.0):
    m = bpy.data.materials.new(name); m.use_nodes = True
    P = m.node_tree.nodes["Principled BSDF"]
    P.inputs["Base Color"].default_value = (*color, 1)
    P.inputs["Roughness"].default_value = rough
    P.inputs["Metallic"].default_value = metal
    P.inputs["Coat Weight"].default_value = coat
    return m

def set_mat(obj, mat):
    obj.data.materials.clear(); obj.data.materials.append(mat)

def empty(name, loc, parent=None):
    e = bpy.data.objects.new(name, None); e.location = loc
    bpy.context.scene.collection.objects.link(e)
    if parent: e.parent = parent
    return e

def parent_keep(child, parent):
    bpy.context.view_layer.update()
    mw = child.matrix_world.copy()
    child.parent = parent
    child.matrix_parent_inverse = parent.matrix_world.inverted()
    child.matrix_basis = mw

def key(obj, frame, loc=None, rot=None, scale=None):
    if loc is not None:
        obj.location = loc; obj.keyframe_insert("location", frame=frame)
    if rot is not None:
        obj.rotation_euler = [math.radians(a) for a in rot]; obj.keyframe_insert("rotation_euler", frame=frame)
    if scale is not None:
        obj.scale = scale; obj.keyframe_insert("scale", frame=frame)

def camera(loc, look, lens=24):
    cam = bpy.data.cameras.new("Cam"); cam.lens = lens
    o = bpy.data.objects.new("Cam", cam); bpy.context.scene.collection.objects.link(o)
    o.location = loc
    d = mathutils.Vector(look) - mathutils.Vector(loc)
    o.rotation_euler = d.to_track_quat("-Z", "Y").to_euler()
    bpy.context.scene.camera = o
    return o

def light(kind, name, loc, energy, color, rot=None, size=0.1, spot=None, blend=0.3):
    l = bpy.data.lights.new(name, kind); l.energy = energy; l.color = color
    if kind in ("POINT", "SPOT"): l.shadow_soft_size = size
    if kind == "SPOT" and spot: l.spot_size = math.radians(spot); l.spot_blend = blend
    if kind == "AREA": l.size = size
    o = bpy.data.objects.new(name, l); bpy.context.scene.collection.objects.link(o)
    o.location = loc
    if rot: o.rotation_euler = [math.radians(a) for a in rot]
    return o

def aim(obj, target):
    d = mathutils.Vector(target) - obj.location
    obj.rotation_euler = d.to_track_quat("-Z", "Y").to_euler()

def corridor(length=14, width=4.2, height=3.4, y0=-2):
    # concrete corridor surfaces
    conc = bpy.data.materials.new("Concrete"); conc.use_nodes = True
    nt = conc.node_tree; P = nt.nodes["Principled BSDF"]
    n = node(nt, "ShaderNodeTexNoise", (-600, 0), Scale=6.0, Detail=10.0, Roughness=0.7)
    r = nt.nodes.new("ShaderNodeValToRGB"); r.location = (-350, 0)
    r.color_ramp.elements[0].color = (0.02,0.021,0.022,1); r.color_ramp.elements[1].color = (0.06,0.06,0.058,1)
    nt.links.new(n.outputs["Fac"], r.inputs["Fac"]); nt.links.new(r.outputs["Color"], P.inputs["Base Color"])
    P.inputs["Roughness"].default_value = 0.85
    b = node(nt, "ShaderNodeBump", (-200, -200), Strength=0.4)
    nt.links.new(n.outputs["Fac"], b.inputs["Height"]); nt.links.new(b.outputs["Normal"], P.inputs["Normal"])
    def plane(name, loc, rot, sx, sy):
        bpy.ops.mesh.primitive_plane_add(size=1, location=loc, rotation=[math.radians(a) for a in rot])
        o = bpy.context.active_object; o.name = name; o.scale = (sx, sy, 1); set_mat(o, conc); return o
    cy = y0 + length/2
    plane("Floor", (0, cy, 0), (0,0,0), width, length)
    plane("Ceil", (0, cy, height), (180,0,0), width, length)
    plane("WallL", (-width/2, cy, height/2), (0,90,0), height, length)
    plane("WallR", (width/2, cy, height/2), (0,-90,0), height, length)
    plane("Back", (0, y0+length, height/2), (90,0,0), width, height)

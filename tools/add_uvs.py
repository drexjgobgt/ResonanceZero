"""Add box-projected TEXCOORD_0 (in Roblox studs, 1 stud = 0.28 m) to every primitive of a GLB.
Usage: python add_uvs.py in.glb out.glb
"""
import json, struct, sys
import numpy as np

STUD = 0.28

def read_glb(path):
    b = open(path, "rb").read()
    jl = struct.unpack("<I", b[12:16])[0]
    j = json.loads(b[20:20 + jl])
    off = 20 + jl
    bl = struct.unpack("<I", b[off:off + 4])[0]
    binc = bytearray(b[off + 8: off + 8 + bl])
    return j, binc

def acc_array(j, binc, idx):
    a = j["accessors"][idx]
    bv = j["bufferViews"][a["bufferView"]]
    comp = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}[a["type"]]
    dt = {5126: np.float32, 5125: np.uint32, 5123: np.uint16, 5121: np.uint8}[a["componentType"]]
    start = bv.get("byteOffset", 0) + a.get("byteOffset", 0)
    stride = bv.get("byteStride", 0)
    n = a["count"]
    isz = np.dtype(dt).itemsize * comp
    if stride and stride != isz:
        out = np.empty((n, comp), dt)
        for i in range(n):
            out[i] = np.frombuffer(binc, dt, comp, start + i * stride)
        return out
    return np.frombuffer(binc, dt, n * comp, start).reshape(n, comp).copy()

def node_world(j):
    # only handle translation/rotation/scale + matrix on a flat or nested hierarchy
    import math
    def local(n):
        if "matrix" in n:
            return np.array(n["matrix"], float).reshape(4, 4).T
        t = np.eye(4)
        tr = n.get("translation", [0, 0, 0]); r = n.get("rotation", [0, 0, 0, 1]); s = n.get("scale", [1, 1, 1])
        x, y, z, w = r
        R = np.array([[1-2*(y*y+z*z), 2*(x*y-z*w), 2*(x*z+y*w)],
                      [2*(x*y+z*w), 1-2*(x*x+z*z), 2*(y*z-x*w)],
                      [2*(x*z-y*w), 2*(y*z+x*w), 1-2*(x*x+y*y)]])
        t[:3, :3] = R * np.array(s)
        t[:3, 3] = tr
        return t
    world = {}
    def walk(i, parent):
        m = parent @ local(j["nodes"][i]); world[i] = m
        for c in j["nodes"][i].get("children", []):
            walk(c, m)
    roots = j["scenes"][j.get("scene", 0)]["nodes"]
    for r in roots:
        walk(r, np.eye(4))
    return world

def main(inp, outp):
    j, binc = read_glb(inp)
    world = node_world(j)
    for ni, n in enumerate(j["nodes"]):
        if "mesh" not in n:
            continue
        M = world.get(ni, np.eye(4))
        for p in j["meshes"][n["mesh"]]["primitives"]:
            a = p["attributes"]
            if "TEXCOORD_0" in a:
                continue
            pos = acc_array(j, binc, a["POSITION"]).astype(float)
            wp = (np.c_[pos, np.ones(len(pos))] @ M.T)[:, :3]
            if "NORMAL" in a:
                nrm = acc_array(j, binc, a["NORMAL"]).astype(float) @ M[:3, :3].T
            else:
                nrm = np.zeros_like(wp); nrm[:, 2] = 1
            s = wp / STUD
            ax = np.argmax(np.abs(nrm), axis=1)
            uv = np.empty((len(s), 2), np.float32)
            # X-dominant -> (y,z); Y-dominant -> (x,z); Z-dominant -> (x,y)
            uv[ax == 0] = s[ax == 0][:, [1, 2]]
            uv[ax == 1] = s[ax == 1][:, [0, 2]]
            uv[ax == 2] = s[ax == 2][:, [0, 1]]
            uv[:, 1] *= -1
            while len(binc) % 4:
                binc.append(0)
            off = len(binc)
            binc += uv.tobytes()
            j["bufferViews"].append({"buffer": 0, "byteOffset": off, "byteLength": uv.nbytes})
            j["accessors"].append({"bufferView": len(j["bufferViews"]) - 1, "componentType": 5126,
                                   "count": len(uv), "type": "VEC2",
                                   "min": uv.min(0).tolist(), "max": uv.max(0).tolist()})
            a["TEXCOORD_0"] = len(j["accessors"]) - 1
    while len(binc) % 4:
        binc.append(0)
    j["buffers"][0]["byteLength"] = len(binc)
    js = json.dumps(j, separators=(",", ":")).encode()
    while len(js) % 4:
        js += b" "
    total = 12 + 8 + len(js) + 8 + len(binc)
    with open(outp, "wb") as f:
        f.write(struct.pack("<III", 0x46546C67, 2, total))
        f.write(struct.pack("<II", len(js), 0x4E4F534A)); f.write(js)
        f.write(struct.pack("<II", len(binc), 0x004E4942)); f.write(binc)

if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])

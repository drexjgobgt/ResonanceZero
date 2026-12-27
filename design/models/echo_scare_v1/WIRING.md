# Echo scare head v1

NOT UPLOADED. Waiting for the owner to approve the picture.

New head and jaw for the capture scare model only (`ReplicatedStorage.RZ_Shared.ScareModels.RZ_ENT_EchoCapture`).
Torso, arms and hands stay as they are. The full-body Echo in the world keeps its own head.

## Files that would go up (all in `upload/`)

| File | Use |
| --- | --- |
| `rbx_mesh_echo-scare-head_v01.glb` | MeshPart `echo_head` |
| `rbx_mesh_echo-scare-jaw_v01.glb` | MeshPart `echo_jaw` |
| `rbx_tex_echo-scare-color_v01.png` | ColorMap of both |
| `rbx_tex_echo-scare-normal_v01.png` | NormalMap of both (OpenGL, +Y) |
| `rbx_tex_echo-scare-roughness_v01.png` | RoughnessMap of both |

Two meshes and three 1024 maps. They need their own maps because the echo_v2 atlas has no free space.

## After the upload

Sizes and centres are in `manifest.json`. Numbers there are in HumanoidRootPart space; the live scare model sits 0.34 higher.

1. Keep the part names `echo_head` and `echo_jaw`, and the model attributes `J_Neck`, `J_Jaw`, `J_WristL`, `J_WristR`. The joints did not move.
2. Set `Size` of each part to `size`, and `CFrame` to `CFrame.new(center_hrp + Vector3.new(0, 0.34, 0))`. The centres differ from v2, so the old CFrames do not fit.
   First check the rule on the old parts: their CFrame must equal the `v2.center_hrp` value plus 0.34.
3. One SurfaceAppearance per part with the three maps, AlphaMode Overlay, no metalness.
4. `RenderFidelity` Precise, because the model is only ever seen from less than two studs.
5. JumpscareController needs no change. It tints the SurfaceAppearance grey (143, 133, 130); the new skin is already
   matte and greyer, so try a lighter tint if the face looks too dark.

## Rebuild

`src/s1_mesh.py` (Blender, once per part), `s2_uv.py` (Blender), `s3_bake.py` (Python), `s5_export.py` (Blender).
`s4_render.py` copies the pose maths, camera and lights of the scare stage; `sheet.py` makes the before and after sheet.
Both sides of a sheet get the same extra exposure (+1.5), so the pictures are brighter than the raw stage light.

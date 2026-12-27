# Echo v04 parts: hips (v3c) and slim hands (option A)

Nothing here is uploaded. Each upload needs the owner's yes: 3 meshes and 3 pelvis maps.

| Part name in the place | Mesh file (glb or fbx) | Triangles | Size X, Y, Z (studs) | Centre from HRP | Textures |
|---|---|---|---|---|---|
| `echo_pelvis` | `rbx_mesh_echo-pelvis_v04` | 1500 | 1.2248, 1.3491, 0.6651 | -0.0010, 0.3452, 0.0623 | NEW: `textures/echo_pelvis_color.png`, `_normal.png`, `_roughness.png` (512 px) |
| `echo_clawsL` | `rbx_mesh_echo-claws-l_v04` | 2500 | 0.4638, 1.3764, 0.4746 | 1.3669, -1.8846, 0.1179 | live echo_v2 atlas and live matte roughness |
| `echo_clawsR` | `rbx_mesh_echo-claws-r_v04` | 2500 | 0.5070, 1.5419, 0.5736 | -1.3856, -2.2754, 0.0898 | live echo_v2 atlas and live matte roughness |

Sizes and centres are for the unscaled template (HRP space, before VisualScale). The controller scales at run time.

## Install
1. Swap the mesh on the three existing parts. Keep the part names, set `Size` exactly as above, keep the orientation of the old part
   (same 180 degree turn as the other parts) and all attributes. A glTF import can come in at another scale: only the final `Size` counts.
2. Pelvis: give it its own SurfaceAppearance with the three new maps. Do not touch the SurfaceAppearance of any other part.
3. Controller: r6 (stash r6e3) and later find the new sizes by themselves (`v4.restAt`, `_alt` entries); old and new meshes both work.
   Only when the controller is still r5e2, set these values by hand:
```lua
echo_pelvis_alt = { Vector3.new(-0.0010, 0.3452, 0.0623), 1.349 },
echo_clawsL = { Vector3.new(1.3669, -1.8846, 0.1179), 1.376 }, echo_clawsR = { Vector3.new(-1.3856, -2.2754, 0.0898), 1.542 },
```
4. Other places that clone the full body (menu, lift, jumpscare) take the parts by name; look at each once after the swap.

## Checks
`checks/mesh-check_v04_set.json`: closed meshes, one UV set, 0 errors with the budget set to 2500 (the live hands also have 2500; the
house default for props is 2000, the Roblox limit is 20000). `checks/check_gaps_v3c.txt`: 0 of 600 rays through at every joint
(new pelvis with the live hands).

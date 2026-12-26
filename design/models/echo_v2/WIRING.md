# Echo v2 body: how it is wired

## 0. Status (round r2, tested in Studio)
- Uploaded as Model asset 127527101878363. It arrives at scale 1.000, turned about 180 degrees with a random extra yaw, unanchored.
- Ready template: `ServerStorage.RZ_Gauntlet.RZ_PH_Echo_v4` (RigVersion 4). Code: `EchoClientController.lua` on this branch.
  Rig v3 templates still take the old code path.
- What testing changed against the plan below:
  - **Lift 0.34**: the live HRP rides 4.30 studs above the floor, not 4.64. All parts and all `J_*` attributes are raised by 0.34
    (attribute `Lift`). Do not apply the raw manifest numbers without it.
  - **No MetalnessMap**: the importer adds one and the skin turns to chrome. It is cleared on all 16 parts.
  - `SurfaceAppearance.Color` is (160, 142, 134): with a white tint the torch burns the skin out to plaster.
  - The feet use a planted-foot IK, and claw tips are clamped to the floor by folding the elbow (section 3c is superseded by the code).
  - Light strength per template: attributes `L_Chest L_Aura L_Face L_Crown L_Back` on `RZ_Visual` override the defaults.

### Install for good (Edit mode; the code must be in place first)
```lua
local T, G = game.ServerStorage.RZ_Templates, game.ServerStorage.RZ_Gauntlet
local old = T.RZ_PH_Echo; old.Name = "RZ_PH_Echo_v3_backup"; old.Parent = G
local new = G.RZ_PH_Echo_v4:Clone(); new.Name = "RZ_PH_Echo"; new.Parent = T
```
Roll back by moving `RZ_PH_Echo_v3_backup` back under its old name; the code needs no change.

### Round r3 (code plus one tint, no upload)
- The controller scales the visual by 1.10 about the floor (attribute `VisualScale` on `RZ_Visual`, 1 to 1.12). Hitbox and ranges are unchanged.
- Template change: `SurfaceAppearance.Color` of both claw parts is (238, 216, 200). Ready copy: `RZ_Gauntlet.RZ_PH_Echo_v4_r3`.
- The ear-fold and throat ember is built by the controller; its light is the old `EchoAura`, moved into the head.
- Streaming: the body can stream out and come back with its imported welds switched on again, which stiffens the r2 body. r3 waits for
  `PartCount` MeshParts, re-rigs when parts return, and the model is `Persistent` so it should not stream out part by part at all.
- The Act 2 cue (cyan ear slits) swells between 12 and 30 studs, because at 30 studs the real slits are about two pixels wide.

Template edit for r3, safe to run twice (Edit mode, then save the place):
```lua
local e = game.ServerStorage.RZ_Templates.RZ_PH_Echo
e.ModelStreamingMode = Enum.ModelStreamingMode.Persistent
e.RZ_Visual:SetAttribute("PartCount", 16)
for _, d in e.RZ_Visual:GetDescendants() do
	if d:IsA("SurfaceAppearance") and d.Parent.Name:lower():find("claws") then d.Color = Color3.fromRGB(238, 216, 200) end
end
```
Revert: the same loop with `Color3.fromRGB(160, 142, 134)`, `ModelStreamingMode.Default`, and `SetAttribute("PartCount", nil)`.

- Foot sliding must be measured at the end of the render step, not on Heartbeat: physics moves the root in between.

The sections below are the original plan from r1, kept for the numbers.

## 1. Import (lead, after the owner approves the upload)
- Import `echo_v2.glb` (or `.fbx`) in studs, scale 1, keep the 16 meshes separate, do not merge.
- The file is already in Roblox axes: front = -Z, suffix L = +X (same quirk as rig v3).
  Check after import: `echo_footL` centre must be at about (+0.05, -1.12, -0.42) from `echo_shinL`. If X and Z have the
  opposite sign, the importer turned the model 180 degrees: rotate the whole model by 180 degrees around Y once.
- Every MeshPart: Color white, Material SmoothPlastic, no MaterialVariant, CanCollide/CanTouch/CanQuery off, Massless on,
  Anchored off, CastShadow on, DoubleSided off.
- One SurfaceAppearance per MeshPart, the same three images: ColorMap `echo_color.png`, NormalMap `echo_normal.png`
  (OpenGL, +Y), RoughnessMap `echo_roughness.png`. No metalness map. AlphaMode Overlay.

## 2. Template `RZ_Templates.RZ_PH_Echo.RZ_Visual`
- Back up the old visual, then put the 16 parts under `RZ_Visual`. Keep `EchoAura` if it should survive (it lived in `echo_core`; parent it to `echo_torso`).
- Rest placement: `part.CFrame = HRP.CFrame * CFrame.new(center_hrp)`, `center_hrp` from the manifest. WeldConstraint to HRP as before.
- Set these Vector3 attributes on `RZ_Visual` (manifest `joint_attributes`): `J_Neck J_Jaw J_Pelvis J_ShoulderL/R J_ElbowL/R
  J_WristL/R J_HipL/R J_KneeL/R J_AnkleL/R`, and `RigVersion = 4`.
- `J_Pelvis` is now the waist (0, 0.36, 0.06). The controller only uses it as the torso lean pivot, so this is safe.

The controller drives every part straight from the HRP (`motor.C0 = boneCF * restLocal`, `C1 = identity`) and
`restLocal` is measured at run time, so no C0 has to be typed in. `motor_C0_from_parent` / `motor_C1` in the manifest are only for a real parent-child chain.

| Part | Bone in controller | Works with today's code? |
|---|---|---|
| echo_head | head | yes |
| echo_uarmL/R, echo_farmL/R, echo_thighL/R, echo_shinL/R | uarm, farm, thigh, shin | yes |
| echo_clawsL/R | farm | yes, rigid with the forearm; use the new `claws` bone for wrist motion |
| echo_torso | torso (default branch) | yes |
| echo_pelvis | falls into torso | NO: it would swing off the hips. Needs the `pelvis` bone |
| echo_jaw | falls into torso | NO: needs the `jaw` bone |
| echo_footL/R | falls into torso | NO: needs the `foot` bone |

## 3. Changes in EchoClientController.lua
a) `DEFAULT_JOINTS`: add the new keys, because only listed names are read from attributes:
```lua
Jaw = Vector3.new(0, 3.28, -0.84),
WristL = Vector3.new(1.36, -1.59, -0.04), WristR = Vector3.new(-1.38, -1.90, -0.06),
AnkleL = Vector3.new(0.42, -4.28, 0.02), AnkleR = Vector3.new(-0.42, -4.28, 0.02),
```
b) `rigEchoVisual`: `local organic = (tonumber(visual:GetAttribute("RigVersion")) or 3) >= 4`. When organic:
- skip `applyEchoPartShading` (it hides the head and limbs) and skip the whole "Build sculpted anatomical replacements"
  block (`buildShouldersAndNeck` to `createSpineShrouds`);
- put this in front of the name -> bone chain:
```lua
if organic and lowerName == "echo_jaw" then bone = "jaw"
elseif organic and lowerName == "echo_pelvis" then bone = "pelvis"
elseif organic and side ~= "" and string.find(lowerName, "foot") then bone = "foot"
elseif organic and side ~= "" and string.find(lowerName, "claws") then bone = "claws"
elseif ... -- existing chain
```
- the body is shorter than v3 (the neck joint is 1.47 studs lower), so lower the hard-coded light heights by 1.5: chest 2.88 -> 1.38, crown 5.8 -> 4.3,
  backlight 3.3 -> 1.8, motes 2.8 -> 1.3. The face light follows `joints.Neck` on its own.
- there is no `echo_core`, so no chest waveform. The aura falls back to `RZ_EchoCoreLight` on the HRP.

c) `stepEchoVisualLocomotion`. Compute `thighSeg` and `crouchFlex` before `base`, then plant the feet (the staggered
idle stance lifts both soles; measured offline: soles within 0.03 studs of the floor with this line):
```lua
local plant = 2 * thighSeg * math.cos(crouchFlex) * (1 - math.cos(math.min(math.abs(pose.stanceL), math.abs(pose.stanceR)))) * (1 - gaitWeight)
local base = CFrame.new(swayX + pose.sway, bobY - pose.crouch - plant, -pose.lunge) * CFrame.Angles(0, relYaw, 0)
```
New bones (`thighPitch`, `kneeBend`, `splay` come from the leg loop, `farmCF` from the arm loop):
```lua
local hipMid = (joints.HipL + joints.HipR) * 0.5
local pelvisCF = base * pivot(hipMid, CFrame.Angles(-pose.lean * 0.12, 0, 0))
local jawCF = headCF * pivot(joints.Jaw, CFrame.Angles(-pose.jaw, 0, pose.jaw * 0.06)) -- negative X opens
footCF[s] = shinCF[s] * pivot(joints["Ankle" .. s], CFrame.Angles((kneeBend - thighPitch) * (1 - 0.35 * gaitWeight), 0, -splay))
clawsCF[s] = farmCF[s] * pivot(joints["Wrist" .. s], CFrame.Angles(pose.wrist, 0, 0))
```
and add the four bones to the final `for _, entry in ipairs(visualJoints)` switch.

Pose values used in the renders: `pose.jaw` 0 idle, 0.55 chase, 0.75 reach, 0.85 capture (safe up to 1.08);
`pose.wrist` -0.18 idle, 0.30 when reaching. A slow 0 to 0.12 jaw drift in idle, tied to `smoothHeardNoise`, would suit it.

d) Suggested pose tuning for the longer forearms: Capture `tArmOutL/R` 0.25 -> 0 (the arms spread too wide), and Fidget
`o.armR` 1.15 -> 0.75 (the claw otherwise rises above the head instead of near the face).

## 4. Rebuild
`src/run1.sh <cache>` (sculpt), `src/s2_uv.py` (UV), `src/s3_bake.py <cache> 1024` (maps, plain Python with numpy and Pillow), `src/s5_export.py`
(blend, glb, fbx, manifest), `src/render.sh`, `src/check_gaps.py`. Shape lives in `src/echo_field.py`, skin colour in `s3_bake.py`.

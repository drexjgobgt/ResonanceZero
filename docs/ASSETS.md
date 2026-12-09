# Forma assets (Claude) — imported 2026-12-08

All live in `ServerStorage.RZ_Assets` as local (unlinked) Models. Pivot = bottom-center at the model's footprint, front faces **-Z** (Roblox LookVector). Anchored. Neon parts have CastShadow off. `PrimaryPart` set.

| Model | Asset ID | Size (studs W×H×D, approx) | Parts (animatable / scriptable) |
|---|---|---|---|
| RZ_ENT_Echo | 80159855304260 | 5.5 × 11.2 × 3.3 | echo_body (CanCollide off), echo_core (Neon cyan), echo_eyes (Neon) |
| RZ_PRP_AcousticDampener_01 | 96568992549637 | 5.8 × 9.1 × 3.8 | damp_screen (Neon cyan, set Color for state), damp_light (Neon red -> green when stabilized), damp_coil |
| RZ_PRP_Locker_01 | 133914168087912 | 3.2 × 7.5 × 2.5 | locker_door (separate, swing/slide for hide), locker_shell |
| RZ_PRP_CoreChamber_01 | 113844273234248 | 17.3 × 18.6 × 17.1 | core_orb (Neon, pulse), core_ring / core_ring2 (spin), core_console + core_panel + core_lever (Phase Reset interact, console is at front -Z) |
| RZ_ENV_AcousticPanel_01 | 72296528228264 | 8.6 × 8.6 × 1.0 | wall_frame, wall_foam (tile on walls, foam side faces -Z) |
| RZ_LBY_ElevatorGate_01 | 134613867888213 | 15.4 × 12.9 × 2.2 | lift_doorL / lift_doorR (slide X to open), lift_light (Neon red), lift_panel |

## Sprint 2 additions

| Model | Asset ID | Size (studs W×H×D) | Notes |
|---|---|---|---|
| RZ_ENT_EchoFace | 119833813043259 (v2, v1 77576731062261 retired) | 3.8 × 7.0 × 4.1 | **Jumpscare close-up.** Copy lives in `ReplicatedStorage.RZ_Shared.ScareModels`. Pivot = skull center (not bottom). face_skull, face_eyes (Neon + cyan PointLight), face_crack (Neon), face_mouth (dark Neon + red PointLight), face_teeth, face_spikes. Scale with `ScaleTo`. |
| RZ_LBY_MissionBoard_01 | 96427122342583 | 14.3 × 10.8 × 1.9 | Free-standing board + lamp (board_light). Lobby copy has map/papers removed so Gemini's BriefingGui reads cleanly. |
| RZ_LBY_GearRack_01 | 116324963298758 | 10.2 × 7.1 × 1.8 | Flashlights, radios with LEDs, hard cases. Lobby copy scaled ×1.5. |
| RZ_LBY_ReadyTerminal_01 | 135115242737524 | 2.5 × 4.5 × 4.0 | term_screen (Neon cyan), term_button (Neon red, can be recolored for ready state). |
| RZ_LBY_LiftFrame_01 | 105989041600261 | 31.3 × 18.0 × 2.6 | Portal around the lobby lift opening (24 × 12). lift_sign plate holds Gemini's ElevatorSign SurfaceGui; lift_lamps (Neon red). |
| RZ_LBY_CeilingLamp_01 | 109519426640822 | 3.0 × 3.0 × 3.0 | Cage pendant, lamp_bulb Neon. Lobby copies carry a warm PointLight with shadows. |
| RZ_LBY_Crate_01 | 83903163701543 | 4.4 × 2.6 × 3.1 | Equipment crate for dressing. |
| RZ_MNU_Transmitter_01 | 123769106612603 | 14.3 × 9.3 × 4.5 | Menu centerpiece: desk, 3 CRTs, oscilloscope wave (tx_wave Neon), reels (tx_reels can spin), VU meters, knobs, mic. |
| RZ_MNU_SpeakerTower_01 | 134847761903601 | 2.4 × 13.4 × 1.9 | Speaker stack + Tesla coil (spk_glow Neon, spk_tip Neon red). |

### Placement (Sprint 2)
- `Workspace.Lobby.RZ_Dressing`: mission board (-24,1,-28) facing +Z, gear rack (35.4,1,0) facing -X, ready terminal (14.5,1,-27.4), lift frame (-0.23,1,-27.6), 5 cage lamps, 7 crates.
- Placeholders kept as invisible colliders / GUI hosts: `Props.RZ_PH_MissionBoard.Primary` (resized 15×8, BriefingGui on its +Z face), `RZ_PH_GearRack` parts hidden (GearSign moved up 4.6), `RZ_PH_ElevatorCab.ReadyTerminal` hidden (ReadyPrompt still on it), `ElevatorSign` moved onto the lift frame sign plate.
- `Workspace.MenuScene.RZ_Dressing`: transmitter (0,501,-13.2), two speaker towers at x ±10.5 angled 20° to camera, 5 floor cables. Placeholder console body + coils hidden; coil PointLights moved onto the towers; `MonitorScreen` (WaveformDisplay) re-hung on the north wall at y 512.4, 9 × 4.

Source GLBs: `D:\Resonanze Zero\assets\forma\`, previews in `preview\`.
Import fixes applied: scale (GLB came in 1 m = 1 stud, scaled by 1/0.28), colors/materials re-applied by part name (importer dropped all), yaw rotated so front = -Z, pivots moved to bottom-center, package links removed (repairs live only in this place copy).

## Sprint 2 texture pass (Claude, using the images Gemini generated, see IMAGES.md)
- **MaterialVariants** live in `MaterialService`:
  - RZ_ConcreteWall (Concrete, 16 studs/tile)
  - RZ_ConcreteFloor (Concrete, 14)
  - RZ_CeilingConcrete (Metal, 18)
  - RZ_RustedDiamondPlate (DiamondPlate, 10)
  - RZ_CorrodedTeal (Metal, 12)
  - RZ_CorrodedTealDoor (CorrodedMetal, 10)
  - RZ_LabTiles (Concrete, 12)
  - RZ_HazardStripes (Metal, 6)
  - RZ_AcousticFoam (Fabric, 6)
- **Where they are assigned:** 272 parts across Map, MapTemplate, Lobby and MenuScene.
  - Walls use concrete. EngineRoom walls use teal metal and SonarRoom walls use lab tiles.
  - Floors use concrete floor or rusted diamond plate.
  - Ceilings use the dark ceiling concrete.
  - Doors and pipes use corroded teal.
  - The lobby ElevatorPad uses hazard stripes.
  - Every retinted part stores its original look in the `RZ_OrigColor` / `RZ_OrigMaterial` attributes.
- **Decals** live in `RZ_Decals` folders under Map (mirrored in MapTemplate), Lobby and MenuScene. Each decal sits on an invisible, non-colliding carrier part, placed by raycast. They are:
  - Room stencils: SECTOR 0, ENGINE ROOM, SONAR, ARCHIVE, CORE, EXIT, B-7.
  - DO NOT MAKE NOISE plates.
  - Safety posters.
  - Claw marks.
  - High grime streaks.
  - Dust footprints.
- **Retints:** acoustic foam (wall_foam) is now charcoal Fabric, and the lobby crates are darker metal.

## Sprint 3 cosmetics (Claude), stored in `ReplicatedStorage.RZ_Shared.Cosmetics`
All cosmetics are cosmetic-only: same light stats, no gameplay effect.

| Item | Source asset id | Form | Notes |
|---|---|---|---|
| Flashlights/FL_Standard | 85081409697229 | Model, PrimaryPart Handle | Black aluminium tube, rubber grip rings. BeamColor cool white. Free. |
| Flashlights/FL_Military | 80271765435541 | Model | Olive square body, hex bezel, clip. BeamColor warm. FlashlightSkins pass. |
| Flashlights/FL_Vintage | 92920373933924 | Model | Brass with chrome rings, wide reflector. BeamColor amber. FlashlightSkins pass. |
| Flashlights/FL_EchoTouched | 76716494136098 | Model | Black body, cyan Neon rings and lens, spiked bezel. BeamColor cyan. FlashlightSkins pass. |
| Headgear/HG_GasMask | 119850737046558 | Accessory (FaceFrontAttachment) | Rubber mask, round lenses, olive filter. OperatorHeadgear pass. |
| Headgear/HG_HardHat | 77405323873053 | Accessory (HatAttachment) | Yellow miner hat with headlamp (decorative). OperatorHeadgear pass. |

**Flashlight rig:**
- Handle is an invisible 0.2 part at the grip point.
- Two attachments on the Handle: `Grip` (identity orientation) and `Lens`.
- Front is the Lens LookVector (-Z).
- Equip by welding Handle to the RightHand.

## Sprint 3.1 prop texture pass (Claude)

**UVs.** The original Forma GLBs had no `TEXCOORD_0`. On flat faces Roblox guessed UVs well enough, but curved parts (coils, rings, pipes, cages) rendered as flat colour.
- `tools/add_uvs.py` writes box-projected UVs measured in studs (1 stud = 0.28 m) into each GLB. The new files are in `assets/forma/uv/`.
- The re-uploaded models were swapped in with `MeshPart:ApplyMesh`, so every part keeps its position, size and attributes. The cosmetics were not re-uploaded.

| Model (UV) | Asset ID |
|---|---|
| RZ_PRP_AcousticDampener_01 | 85377637963976 |
| RZ_PRP_CoreChamber_01 | 82479273717661 |
| RZ_PRP_Locker_01 | 92573578596487 |
| RZ_ENV_AcousticPanel_01 | 100460634129806 |
| RZ_LBY_ElevatorGate_01 | 98800723874265 |
| RZ_ENT_Echo | 126376741308360 |
| RZ_ENT_EchoFace | 102521323276012 |
| RZ_LBY_CeilingLamp_01 | 101677532787450 |
| RZ_LBY_Crate_01 | 106845685409302 |
| RZ_LBY_GearRack_01 | 134164702953620 |
| RZ_LBY_LiftFrame_01 | 97675414407789 |
| RZ_LBY_MissionBoard_01 | 135251447346414 |
| RZ_LBY_ReadyTerminal_01 | 122738960700289 |
| RZ_MNU_SpeakerTower_01 | 80040645465873 |
| RZ_MNU_Transmitter_01 | 71444149835282 |

**Materials.** These are PBR MaterialVariants generated in Studio, stored in `MaterialService.AssistantMaterials`. 347 MeshParts were assigned by part name, across:
- Map, MapTemplate, Lobby, MenuScene
- RZ_Templates, which includes the Echo
- RZ_Assets
- ScareModels

| Variant | Parts |
|---|---|
| `RZ_PropPaintedSteel` (Metal), tinted with the original colour | `damp_body`, `locker_shell`, `locker_door`, `crate_body`, `core_console`, `term_body`, `tx_desk`, `lift_frame`, `board_frame`, `lamp_body`, `rack_frame`, `lift_sign` |
| `RZ_PropRustSteel` (CorrodedMetal) | `damp_cap`, `damp_fins`, `core_struts`, `core_ring`, `crate_bands`, `lamp_cage`, `lift_pipes`, `wall_frame`, `locker_handle`, `term_vents` |
| `RZ_PropRustSteel`, tinted 118,82,62 to read as copper (replaces `RZ_PropCopper`, which looked flat) | `damp_coil`, `damp_pipes`, `core_ring2`, `spk_coil`, `spk_coilwire` |
| `RZ_RustedDiamondPlate` | `damp_base`, `core_plinth`, `lift_cols`, `lift_doorL`, `lift_doorR` |
| `RZ_PropDirtySteel` | knobs, reels, hooks, torches, latches, switches |
| `RZ_PropGrimyPlastic` | CRTs, radios, cases, hazard and chevron trims, cable |
| `RZ_PropOldPaper` | labels, tags, signs, papers, map |
| `RZ_PropWornWood` | `spk_cab` |
| `RZ_AcousticFoam` | `wall_foam` |
| `RZ_EchoFlesh` (Slate, 60,62,70) | `echo_body`, `face_skull`, `face_spikes` |

Neon parts were left unchanged. Each retinted part stores its original look in the `RZ_PropOrigColor`, `RZ_PropOrigMaterial` and `RZ_PropOrigVariant` attributes.

### RZ_PRP_AudioLog_01: field tape recorder (Claude, Sprint 3.1)
- Asset `72597749398156`, with UVs. The Forma source is `assets/forma/RZ_PRP_AudioLog_01.glb`, and the UV build is in `assets/forma/uv/`.
- Size is about 2.83 × 2.42 × 0.82 studs. The pivot is at the bottom centre and the front faces −Z.
- The model has 13 parts:
  - body and trim
  - cassette window, with the cassette, reels, tape and label behind it
  - speaker grille
  - 5 piano keys, a handle and a side knob
  - `rec_led` (Neon red) and `rec_signal` (Neon cyan)
- Textures:
  - `RZ_PropGrimyPlastic`: body, cassette, reels, handle
  - `RZ_PropDirtySteel`: trim, grille, keys, knob
  - `RZ_PropOldPaper`: label
  - Glass: window
- Placement:
  - Each `Map/MapTemplate.Interactive.AudioLogs.RZ_PH_AudioLog_0X` has a `RZ_Visual` child resting on the surface below it.
    - LOG_01 and LOG_03 sit on the floor at y −300.
    - LOG_02 sits on the SonarDesk at y −297.
  - `Primary` is now an invisible hitbox around the recorder. It still holds the ProximityPrompt and a dimmed cyan PointLight.
- `ObjectiveService`: when a log is collected, every `RZ_Visual` part is hidden and the PointLight is switched off. Before, the code set `Primary.Transparency = 0.85`. It falls back to that when a log has no visual.

## Sprint 4 — Echo v2, Noise Lure, Lift FX, ElevenLabs audio (Claude)

### RZ_ENT_Echo v2 (asset 122355587370914)
Built in Forma from the reference art. It is a 3.03 m gaunt humanoid: a bald egg head, a glowing waveform "teeth" fissure, a chest waveform crack, a glowing dorsal spine, rib ridges, neck/limb cables, long arms with 4 clawed fingers plus a thumb, and long feet.
- Parts (all under `RZ_Templates.RZ_PH_Echo.RZ_Visual`, each `<name>_Node` Model, WeldConstraint to HRP):
  - `echo_body` (torso+legs+head, Slate + RZ_EchoFlesh 44,46,54)
  - `echo_armL`, `echo_armR` (RZ_EchoFlesh)
  - `echo_eyes` (face waveform, Neon 120,230,255)
  - `echo_core` (chest waveform + spine vertebrae, Neon; holds `EchoAura`)
  - `echo_claws` (Slate 16,16,18), `echo_cables` (Metal 26,28,32)
- Feet sit at template y=0 (floor), and the top is ~10.8 studs.
- The old visual is backed up at `RZ_Assets.RZ_Visual_v1`, and the old asset model was renamed `RZ_Assets.RZ_ENT_Echo_v1`.
- Preview: `assets/forma/preview/echo_full.png`.

### RZ_PRP_NoiseLure_01 (asset 79995080358526)
A throwable canister, about 2 studs tall.
- Location: `ReplicatedStorage.RZ_Shared.Props.RZ_PRP_NoiseLure_01`, with a copy in RZ_Assets.
- PrimaryPart is `Handle` (invisible), with an `Emitter` Attachment near the top.
- Parts: lure_body (DirtySteel), lure_cap (RustSteel copper), lure_grille, lure_antenna, lure_tab (GrimyPlastic), lure_led (Neon cyan + PointLight `LureGlow`), lure_label (OldPaper). Every part is welded to Handle.

### RZ_LiftFX (lobby cab, map cab, MapTemplate cab)
Folder `RZ_LiftFX` contains:
- `FloorIndicator`: its Front face points into the cab.
- `WallMonitor`: its Front face points into the cab.
- `Speaker`
- `EmergencyLight_1..4`: each holds a PointLight `Emergency` (red, Enabled=false, Brightness 0), plus a bezel, frame and cage trim.

### ElevenLabs audio (all Approved)
See `ReplicatedStorage.RZ_Shared.AudioIds` (src/ReplicatedStorage/RZ_Shared/AudioIds.lua) for the 23 IDs. Sources are in `assets/audio/elevenlabs/final/`.

## Echo rig v3 — segmented for animation (Claude)
- Asset 140183877082348 (`assets/forma/uv/RZ_ENT_Echo_v3_rig.glb`, preview `assets/forma/preview/echo_v3_rig.png`). Same silhouette as v2, split into 15 meshes:
  echo_body, echo_head, echo_eyes, echo_core, echo_cables, echo_uarmL/R, echo_farmL/R, echo_clawsL/R, echo_thighL/R, echo_shinL/R.
- `RZ_Templates.RZ_PH_Echo.RZ_Visual` replaced (old one backed up as `RZ_Assets.RZ_Visual_v2`). Joint pivots stored as HRP-local Vector3 attributes `J_Neck, J_Pelvis, J_ShoulderL/R, J_ElbowL/R, J_HipL/R, J_KneeL/R` on RZ_Visual (`RigVersion` = 3).
- Note: mesh suffix L/R follows Forma side (L = Roblox +X). Animation code reads joints by the same suffix, so it stays consistent.
- Animation: procedural in `EchoClientController` (Motor6D chain root→torso→head / upper arm→forearm+claws / thigh→shin). States: Idle (breathing, head drift, random neck jerks), Patrol walk (hunched stalk, loose arm swing), Investigate/LostTrack (head scan + tilt, right arm reaching), Chase (deep crouch, 29° lean, arms forward, clawing), Capture (lunge, arms thrust). Stride rate is matched to ground speed; footsteps fire on each foot plant.

## RZ_PRP_SignalRouter_01 — Act 2 signal router rack (Claude)
- Asset 90147293416145 (`assets/forma/uv/RZ_PRP_SignalRouter_01.glb`, preview `assets/forma/preview/signal_router.png`). 3.5 × 6 × 2.4 studs (+ antennas), front = -Z (LookVector).
- `ReplicatedStorage.RZ_Shared.Props.RZ_PRP_SignalRouter_01` (+ copy in RZ_Assets): `Primary` (invisible collision, PrimaryPart), `Screen` (Glass + SurfaceGui `ScreenGui.Frame.Status` + SurfaceLight), `StatusCore` (Neon + PointLight `StatusLight`), `ToneKeys/Key_LOW|MID|HIGH|ZERO` (Neon amber/green/magenta/cyan, left→right as seen from the front), meshes rack_body (PaintedSteel), rack_frame/grille/antenna (DirtySteel), rack_cables (GrimyPlastic), rack_label (HazardStripes).
- Console B relays `Map.Interactive.Relays.RZ_PH_Relay_01/02` (+ MapTemplate) now use it: old Primary kept (invisible, ProximityPrompt intact), visual meshes under `RZ_RouterVisual`, `StatusCore`/`Screen`/`ToneKeys` as direct children; front faces +Z.

## RZ_PRP_HorrorLamp_01 — industrial pendant lamp (Claude)
- Asset 90252609040639 (`assets/forma/uv/RZ_PRP_HorrorLamp_01.glb`, preview `assets/forma/preview/horror_lamp.png`), imported at scale 1.4 (3.1 studs wide, ~3 studs drop).
- `ReplicatedStorage.RZ_Shared.Props.RZ_PRP_HorrorLamp_01` (+ copy in RZ_Assets): Mount (DirtySteel, PrimaryPart, top = ceiling attach), Cable, Shade (PaintedSteel 88,76,54), Cage (DirtySteel), Bulb (Neon 255,176,104) with SpotLight `LampLight` (6.5 / range 45 / 125°) and PointLight `LampGlow` (2.0 / 14).
- Placed at all 76 `Map.LampAnchors` (raycast to ceiling) in `Map.HorrorLamps` + `MapTemplate.HorrorLamps`. Attribute `LampMode`: Steady (~60%), Flicker (~28%), Dead (~12%, light off, dark glass bulb). Shadows on every 3rd lamp.
- Driven by `HorrorAtmosphereController.bindMapLights`: flicker, Echo proximity drain (<28 studs) and Act 3 red pulse, bulb colour/glow follow the light.

## Blender jumpscare flipbooks (Claude)
- Scripts: `tools/blender/jumpscare_common.py`, `jumpscare_echo.py`, `jumpscare_mimic.py` (Blender 4.5, Cycles, headless) + `jumpscare_post.py` (grain, chromatic aberration, vignette, scanlines). Raw renders in `assets/images/jumpscare/raw_*`, final frames in `assets/images/jumpscare/echo|mimic/`.
- Echo: Echo v3 rig re-posed with procedural wet flesh, glowing eyes, toothed maw; 12 frames (far stare → blackout flickers → lunge into the lens). `Config.JumpscareFlipbooks.Echo`.
- Mimic: stolen blocky player avatar with cracked skin glowing with resonance light, hollow eyes, unhinged jaw; head turns 180° then it lunges. `Config.JumpscareFlipbooks.Mimic`. Frame IDs (01–12): 121471218062147, 114740849366723, 90992008964680, 132463463953151, 132551745437766, 113891764131630, 91897098931193, 105463798517476, 134378538890290, 127028376968804, 74828801046123, 76584077216375 (all Approved). Contact sheet: `assets/images/jumpscare/mimic_contact_sheet.jpg`.
- Sounds: `EchoJumpscareShriek` / `MimicJumpscareScream` play with the flipbook.

## UI horror textures (Claude)
- RZ_UI_GrungePanel 124970393216573, RZ_UI_Scratches 102447856777966, RZ_UI_Scanlines 72825412104595, RZ_UI_FramePanel9 78374966246924 (9-slice 40px), RZ_UI_Vignette 129551346413845. Sources in `assets/images/ui_horror/`; used by `RZ_Shared.UiTheme`.

### ElevenLabs batch 3 (blind Act 1 / sight cutscenes / flipbooks)
EchoSightAwaken 105672901898319, NarratorEchoCanSee 92812872288315, NarratorEchoFullSight 124184945265774, NarratorEchoBlindTip 89138029990999, EchoBlindListen 119764959933481, EchoJumpscareShriek 91243476628852, MimicJumpscareScream 89864877579609.

## Forma prop replacements for blocky placeholders (Claude)
Plain box Parts in the Map were swapped for textured Forma meshes. The originals are kept as invisible colliders and tagged with the attribute `RZ_VisualSwap`. The meshes are in `Map.RZ_PropVisuals` and `MapTemplate.RZ_PropVisuals`, are non-collidable, and use RZ_* MaterialVariants. Templates are in `ServerStorage.RZ_Assets`. The GLBs are `assets/forma/RZ_PRP_*_01.glb` (UV versions in `uv/`, previews in `preview/`).

| Model | Asset ID | Replaces |
|---|---|---|
| RZ_PRP_OfficeDesk_01 | 125321016231700 | OfficeDeskA/B, RecordsTable |
| RZ_PRP_ControlConsole_01 | 130033602375936 | SonarDesk, ControlDeskSub |
| RZ_PRP_LabTable_01 | 107362903523549 | SpecimenTable, Workbench |
| RZ_PRP_FilingCabinet_01 | 124574766020942 | FilingCab1, ToppledCab_*_Body (4) |
| RZ_PRP_ShelfRack_01 | 128737963210639 | ArchiveRack x2, StorageRackW x2, RecordsShelf x2, ToolRack |
| RZ_PRP_ServerRack_01 | 103078360125876 | ServerRackE1/E2 |
| RZ_PRP_Transformer_01 | 81832874561648 | TransformerA/B |
| RZ_PRP_Pump_01 | 72518339018285 | PumpUnit |
| RZ_PRP_SpecimenTank_01 | 128734330130080 | SpecimenChamber |
| RZ_PRP_BoilerTank_01 | 137334933780262 | BoilerTankA/B (+ saddles); the collider was stretched to 10.6 studs |
| RZ_PRP_PhaseConsole_01 | 79497374842819 | RZ_PH_PhasePanel_01-03 Primary (StatusCore neon + prompt untouched) |
| RZ_LBY_Crate_01 (existing) | - | CrateStack1, FallenCrate |

Screenshots: `docs/screenshots/forma_props/`.

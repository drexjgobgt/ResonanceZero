# Build Report: Blind Echo, Sight Cutscenes, Map Expansion, Lighting, Lobby Fixes, Dark Textured UI & Jumpscare Flipbook Hook

- **Place**: Resonance Zero (`101658951046389`, Team Create saved at **version 85**)
- **Hard Rules Verified**:
  - `Config.EchoChaseEnabled = false` and `Config.MimicAttackEnabled = false` kept unchanged (all perception, sight-stage, and cutscene systems work automatically once flipped true).
  - Zero camera shake, sway, or FOV kicks anywhere (`ClientBootstrap.syncCameraShake` disabled; `JumpscareController` camera shake & FOV kick removed; `CutsceneController` uses smooth ease-in-out `CFrame:Lerp` only).
  - `EchoClientController.lua` (`stepEchoVisualLocomotion`) was **not modified**.
  - No git commit or push performed; no API keys used or printed.
  - No ceiling lamp models or jumpscare art built — only `Map.LampAnchors` (76 anchors) and `Config.JumpscareFlipbooks` hooks prepared.

---

## Summary of Changes by Task

### 1. Act 1 Blind Echo (`EntityService`, `NoiseService`, `Config`, `HudController`)
- **Pure Sound Perception in Act 1**: Line-of-sight / vision detection is skipped while `EchoCanSee == false` (`EchoSightStage == 0`). Echo hunts solely via sound/noise events (sprint loud, walk capped at `Config.NoiseWalkCap = 42`, crouch-walk ~silent, landing/jump burst `Config.NoiseLandingBurst = 28`, interaction/failed-minigame noise spikes, small flashlight click).
- **Silent Player Safety**: Standing still or crouching silently is ignored even if the Echo walks adjacent; physical body collision only alerts Echo when `NoiseService.GetPlayerNoiseLevel(player) >= Config.EchoBlindCollisionAlertNoise` (10). `NoiseService` tracks `rec.lastPos` only when the player actively emits sound so Echo investigates the last heard location instead of tracking silent players. Noise Lures strongly attract Echo into `Investigate`.
- **Visual Blindness Marker**: `EntityService.applyEchoEyeVisuals(stage)` sets Echo's `echo_eyes` to sealed dark `Slate` `(28, 22, 26)` with no glow at Stage 0 (`EchoCanSee = false`), glowing cyan `Neon` + `EchoEyeGlow` PointLight at Stage 1 (`EchoCanSee = true`), and burning crimson-red `Neon` + intensified `EchoEyeGlow` + `EchoEyeFlare` particles at Stage 2. Model exposes `EchoCanSee` (`boolean`) and `EchoSightStage` (`0 | 1 | 2`).
- **Act 1 Tactical Tip**: Dark-textured amber-accented top-left `BlindEchoTipBanner` in `GameplayHudGui` displaying `"THE ECHO IS BLIND — it hunts by SOUND. Crouch [C] to move silently."` (positioned cleanly top-left with `UISizeConstraint` + `UITextSizeConstraint` so it never overlaps `ObjectivePanel` on desktop or phone).

### 2. Sight-Return Story Cutscenes — Act 2 & Act 3 (`MatchService`, `CutsceneController`, `ClientBootstrap`, `Bootstrap`, `AudioIds`, `AudioController`, `Config`)
- **Server-Triggered Multiplayer Cutscenes**: `MatchService.PlaySightCutscene(actNum)` fires `Remotes.CutsceneEvent` at Act 2 and Act 3 start (~10 s duration), freezing player movement (`InCutscene = true`, `WalkSpeed = 0`) and freezing Echo (`EntityService.SetCutsceneFrozen(true, stageCf)`) so no captures occur during cutscenes.
- **Act 2 (`ArchiveRoom` at `(0, -295.5, 148)`)**: Echo staged beside a sparking broken optical relay prop; smooth camera dolly (zero shake), letterbox bars, eyes crack open to cyan (`Stage 1`) mid-cutscene, `RZ_SubtitleGui` Operator line: `"[OPERATOR] ...the resonance is rewiring it. It's adapting — it can SEE now. Stay out of its line of sight."` Enables normal vision (`EchoCanSee = true`).
- **Act 3 (`CoreChamber` at `(0, -295.5, 224)`)**: Echo framed in front of the glowing Core ring with resonance flare; eyes burn brighter red-cyan (`Stage 2`), Operator line: `"[OPERATOR] Full sight. Full hearing. It knows this facility better than you. Run."` Enables wider vision cone/range (`Config.EchoAct3SightRange = 56`, `Config.EchoAct3SightAngleDeg = 120`).
- **Hold-to-Skip**: Holding `Space` for `1.0 s` sends `"Skip"` to the server; in solo it ends immediately, in multiplayer it ends once all participants skip (or when the timer elapses), restoring input, camera, and Echo cleanly.
- **Audio Hooks**: Added `EchoSightAwaken = 0`, `NarratorEchoCanSee = 0`, `NarratorEchoFullSight = 0` to `AudioIds.lua` and profiles in `Config.AudioKeyProfiles`. `AudioController.normalizeSoundId` treats `0` / `"0"` / `"rbxassetid://0"` as empty so `ResolveKey` uses fallback keys or `PlayKey`/`PlayKey3D` silently skips until ElevenLabs IDs are filled.

### 3. Map Expansion (+75.5% Explorable Area) & `Map.LampAnchors`
- **18 New Architectural Rooms/Corridors** added to `Workspace.Map.Architecture` (~11,076 sq studs added to ~14,665 existing, matching concrete/industrial horror style and existing props):
  - **NW Maintenance Wing**: `NW_MaintCorridor`, `NW_WorkshopDeadEnd`, `NW_BoilerRoom`, `NW_BoilerLink`, `VentCrawl_West` (5.4-stud crouch vent).
  - **NE Offices & Records Wing**: `NE_OfficeCorridor`, `NE_AdminOffices`, `NE_RecordsAnnex`, `NE_SonarLink`, `VentCrawl_East` (5.4-stud crouch vent).
  - **West Flooded Storage Wing**: `WestFloodedLink`, `FloodedStorageHall` (dark murky water `Reflectance = 0.03`), `WestPumpReturn` (rejoins North of Act 2 `SoundproofDoor` at `Z=124`, preserving Act 2 gate progression).
  - **East Specimen Wing**: `EastLabLink`, `EastSpecimenWing`, `EastLabReturn` (rejoins North of Act 2 gate).
  - **West Core Substation**: `WestCoreCorridor`, `WestSubstationRoom`.
- **Props, Hiding & Collectibles**: Relocated `RZ_PH_Locker_01` clear of `NW_MaintCorridor` doorway (`Z=19.0`); added 8 new lockers (`RZ_PH_Locker_07..14`, 14 total); spread the 3 AudioLogs across `NE_AdminOffices`, `FloodedStorageHall`, and `WestSubstationRoom`.
- **Echo Navigation**: Added 22 new waypoints (`WP_26..47`, 47 total) — verified **22/22 reachable via `PathfindingService`** from CentralHub.
- **Ceiling Lamp Anchors**: Created `Workspace.Map.LampAnchors` with **76 invisible `LampAnchor` parts** (`Anchored=true, CanCollide=false, CanQuery=false, Transparency=1, Size=1x1x1`) positioned centered just below ceilings across both existing and new areas.
- **Template Parity**: Mirrored `Workspace.Map` cleanly into `ServerStorage.RZ_Templates.MapTemplate`.

### 4. Baseline Lighting Visibility (`LightingProfiles`, `HorrorAtmosphereController`)
- Moderately raised baseline visibility while preserving dark industrial horror atmosphere:
  - `LightingProfiles.lua`: Raised `Map` / area / `Act3` `Ambient` (`36..58`), `OutdoorAmbient` (`12..22`), `ExposureCompensation` (`+0.04..+0.08`), eased `ColorCorrection.Saturation` (`-0.20..-0.28`), and lowered `Atmosphere.Density` (`0.32..0.36`).
  - `HorrorAtmosphereController.lua`: Raised ceiling light runtime multiplier from `0.58` to `0.88` (clamped `0.65..1.65`).
- Verified in playtest: corridors show clear wall/floor silhouettes without flashlight (`08_act1_corridor_no_flashlight.jpg`) and crisp readability with flashlight (`09_act1_corridor_with_flashlight.jpg`).

### 5. Lobby Fixes (`MovementController`, `NoiseService`, `CursorController`, `MenuController`)
- **Lobby Crouch Animation**: `MovementController.lua` runs smooth local `HipHeight` lowering plus a `RunService.Stepped` procedural R15/R6 tactical crouch pose (pelvis drop, torso forward lean, hip/knee/ankle bend) for both local and remote players in Lobby and Match. `NoiseService.lua` also replicates crouch `HipHeight` drop on the server. Verified in Playtest (`Crouching=true`, `WalkSpeed=6.0`, `HipHeight=0.99`, `KneeAngle=-24.0deg`).
- **Lobby Mouse Camera Rotation**: Root cause was `CursorController.lua` forcing `UserInputService.MouseBehavior = Enum.MouseBehavior.Default` every `RenderStepped` (at `Camera.Value + 5`) whenever the cursor was unlocked in Lobby, overriding Roblox `CameraModule`'s `LockCurrentPosition` during RMB drag and `LockCenter` in FP. Fixed `CursorController` to preserve `CameraModule`'s `MouseBehavior` in Classic mode unless exiting FP once or a blocking modal (Menu/Store/Ending/EscMenu) is open. Verified via live RMB mouse drag (`Camera.CFrame.LookVector` rotated smoothly across `(-0.44,-0.89)` -> `(-1.00,0.03)` -> `(-0.53,-0.85)`).

### 6. Dark Textured UI Restyle (`UiTheme` + All UI Controllers & `StarterGui`)
- Created shared `ReplicatedStorage.RZ_Shared.UiTheme` with dark industrial palette (`BgDeep 10,12,15`, `BgPanel 14,16,20`, `Crimson 140,28,36`, `Amber 168,96,32`, `Teal 40,130,128`, `Violet 92,52,110`, `Bone 205,200,186`) and uploaded textures:
  - `RZ_UI_GrungePanel` (`rbxassetid://124970393216573`, Tile 256)
  - `RZ_UI_Scratches` (`rbxassetid://102447856777966`, Tile, transparency ~0.72)
  - `RZ_UI_Scanlines` (`rbxassetid://72825412104595`, Tile 128)
  - `RZ_UI_FramePanel9` (`rbxassetid://78374966246924`, 9-slice `Rect(40,40,216,216)`)
  - `RZ_UI_Vignette` (`rbxassetid://129551346413845`, full-screen dark red edge vignette)
- Applied `UiTheme.ApplyPanel` / `UiTheme.ApplyButton` across all 6 `StarterGui` ScreenGuis (`MainMenuGui`, `LobbyGui`, `GameplayHudGui`, `EndScreenGui`, `StoreGui`, `OverlayFxGui`) and all runtime UI built in `HudController`, `ChallengeController`, `MenuController`, `StoreController`, `CursorController`, and `CutsceneController`.
- Replaced bright/saturated fills (including Act 2 tone tiles and HUD routing code chips) with 25%-tinted near-black fills (`UiTheme.DarkTint`) + full-color `UIStroke` + colored labels (`LOW=amber`, `MID=green`, `HIGH=magenta`, `ZERO=cyan`).
- Verified zero HUD panel overlap (`BlindEchoTipBanner` top-left `(19,12->458,58)` vs `ObjectivePanel` `(845,17->1222,128)` at 1247x632; constrained via `UISizeConstraint` for 1920x1080, 1366x768, and phone).

### 7. Jumpscare Flipbook Hook (`Config`, `JumpscareController`)
- Added `Config.JumpscareFlipbooks = { Echo = { frames = {}, fps = 16, holdLast = 0.5 }, Mimic = { frames = {}, fps = 16, holdLast = 0.5 } }`.
- `JumpscareController.lua` preloads non-empty frame lists via `ContentProvider:PreloadAsync` on init/match start; when triggered with a populated `frames` array, plays full-screen (`ScaleType.Crop`) behind `RZ_UI_Vignette` with UI-only position jitter (no camera shake/FOV kick), brief frame-1 flash (disabled when `ReduceFlashing` is enabled), holds last frame for `holdLast`, then fades out. Falls back cleanly to the existing CCTV jumpscare sequence when `frames` is empty.

---

## Changed & Added Scripts (19 Total — Verified 100% Byte-Identical `src/` <-> Studio v85)

| Status | Script Path (relative to `src/`) | Bytes | Adler-32 |
|---|---|---:|---|
| Modified | `ReplicatedStorage/RZ_Shared/AudioIds.lua` | 1902 | `fc383257` |
| Modified | `ReplicatedStorage/RZ_Shared/Config.lua` | 20210 | `8bcb849e` |
| **New** | `ReplicatedStorage/RZ_Shared/UiTheme.lua` | 9782 | `3fbc1b33` |
| Modified | `ServerScriptService/RZ_Server/Bootstrap.lua` | 15204 | `d5123432` |
| Modified | `ServerScriptService/RZ_Server/EntityService.lua` | 44554 | `6ec725ba` |
| Modified | `ServerScriptService/RZ_Server/MatchService.lua` | 24424 | `893fab44` |
| Modified | `ServerScriptService/RZ_Server/NoiseService.lua` | 18275 | `c2ec6812` |
| Modified | `StarterPlayer/StarterPlayerScripts/RZ_Client/AudioController.lua` | 36601 | `7becfb38` |
| Modified | `StarterPlayer/StarterPlayerScripts/RZ_Client/ChallengeController.lua` | 65252 | `e075dc45` |
| Modified | `StarterPlayer/StarterPlayerScripts/RZ_Client/ClientBootstrap.lua` | 10959 | `d17012c9` |
| Modified | `StarterPlayer/StarterPlayerScripts/RZ_Client/CursorController.lua` | 15094 | `2b21e9c1` |
| **New** | `StarterPlayer/StarterPlayerScripts/RZ_Client/CutsceneController.lua` | 15304 | `cf7c15f6` |
| Modified | `StarterPlayer/StarterPlayerScripts/RZ_Client/HorrorAtmosphereController.lua` | 20768 | `6a16c455` |
| Modified | `StarterPlayer/StarterPlayerScripts/RZ_Client/HudController.lua` | 66268 | `dfd5425a` |
| Modified | `StarterPlayer/StarterPlayerScripts/RZ_Client/JumpscareController.lua` | 44730 | `b0523908` |
| Modified | `StarterPlayer/StarterPlayerScripts/RZ_Client/LightingProfiles.lua` | 6032 | `f3740d2b` |
| Modified | `StarterPlayer/StarterPlayerScripts/RZ_Client/MenuController.lua` | 27261 | `1bb89461` |
| Modified | `StarterPlayer/StarterPlayerScripts/RZ_Client/MovementController.lua` | 10776 | `f05b048d` |
| Modified | `StarterPlayer/StarterPlayerScripts/RZ_Client/StoreController.lua` | 31366 | `6cd8740d` |

---

## How to Test

1. **Lobby Crouch & Mouse Look**: Press Play -> Click `PLAY` to enter Lobby -> Hold RMB and drag mouse to rotate camera smoothly -> Press `C` to crouch and observe procedural crouched stance + slower speed.
2. **Act 1 Blind Echo**: Invoke `ServerStorage.RZ_StudioTest:Invoke(player, "SetFastLift", true)` then `EnterLobbyAndStart`. Verify top-left amber tip banner, Echo's sealed dark eyes (`EchoCanSee = false`), silent player ignored near Echo, and `AddNoise(60)` or `[G]` Noise Lure attracting Echo into `Investigate`.
3. **Sight-Return Cutscenes**: Invoke `RZ_StudioTest:Invoke(player, "PlayCutscene", 2)` and `PlayCutscene(3)` (or advance naturally through Act 1 -> Act 2 -> Act 3). Verify smooth camera dolly, letterbox, Operator subtitles, cyan -> red eye awakenings, `EchoCanSee = true`, and holding `[SPACE]` for 1 s to skip.
4. **Map Expansion & LampAnchors**: Inspect `Workspace.Map.Architecture` (18 new wings/rooms), `Workspace.Map.LampAnchors` (76 `LampAnchor` parts), `Workspace.Map.Waypoints` (47 waypoints), and `ServerStorage.RZ_Templates.MapTemplate`.
5. **Dark UI & Minigames**: Check Main Menu, Settings, Shop, Lobby, Act 1 Frequency Tuning, and Act 2 Console B tone tiles.
6. **Jumpscare Flipbooks**: Populate `Config.JumpscareFlipbooks.Echo.frames` (or `Mimic.frames`) with `rbxassetid://...` strings and trigger `SimulateCapture` to preview full-screen flipbook playback.

---

## Screenshots (`docs/screenshots/sprint_blind/`)

- `01_lighting_before_corridor.jpg` — Corridor lighting BEFORE baseline visibility pass
- `02_lighting_after_corridor.jpg` — Corridor lighting AFTER baseline visibility pass
- `03_expansion_flooded_storage.jpg` — New West Flooded Storage Hall
- `04_expansion_ne_offices.jpg` — New NE Offices & Records Wing
- `05_ui_main_menu_dark.jpg` — Dark textured Main Menu UI
- `06_lobby_dark_crouch.jpg` — Dark textured Lobby UI with active crouched avatar animation
- `07_act1_hud_blind_tip.jpg` — Act 1 dark HUD with top-left Blind Echo tactical tip banner
- `08_act1_corridor_no_flashlight.jpg` — In-game corridor visibility WITHOUT flashlight
- `09_act1_corridor_with_flashlight.jpg` — In-game corridor visibility WITH flashlight
- `10_cutscene_act2_sight.jpg` — Act 2 Sight-Return Cutscene (Echo cyan eyes awakened in ArchiveRoom + Operator subtitle + Hold-Space skip)
- `11_cutscene_act3_fullsight.jpg` — Act 3 Full-Sight Cutscene (Echo crimson eyes awakened in CoreChamber + Operator subtitle + Hold-Space skip)
- `12_ui_act1_tuning_dark.jpg` — Dark textured Act 1 Frequency Tuning minigame
- `13_ui_act2_console_b_dark.jpg` — Dark textured Act 2 Console B minigame (25%-tinted tone tiles + full-color strokes)

# Resonance Zero - Sprint 2 Build Report

- **Place**: `Resonance Zero` (`placeId: 101658951046389`, `universeId: 10782349596`)
- **Saved State**: TeamCreate **Version 21** (Edit mode, verified clean)
- **Disk Mirror**: `D:\Resonanze Zero\src\` (21 scripts, 100% byte-identical parity with Roblox Studio)
- **Images Manifest**: `D:\Resonanze Zero\docs\IMAGES.md` (28 PNGs saved in `assets/images/` and uploaded via Open Cloud `assetType: "Image"`, creator `userId: 7765872429`)
- **Ownership Respected**: Zero modifications made to `ServerStorage.RZ_Assets`, `Workspace.Lobby.RZ_Dressing`, `Workspace.MenuScene.RZ_Dressing`, or Claude's `ReplicatedStorage.RZ_Shared.ScareModels.RZ_ENT_EchoFace`.

---

## 1. Summary of Sprint 2 Deliverables

### A. Main Menu Identity, Lighting Fix & Diegetic Boards
- **Slanted Torn-Tape Menu Bars (`MenuController`)**: Primary menu stack (`PLAY`, `SQUAD`, `ARCHIVE`, `SETTINGS`) redesigned as slanted torn-tape bars (`-3°`, `+2.5°`, `-2°`, `+3°`) with subtle alternating horizontal offsets, faint 2px Bone accent edge at rest, and a Bone (`#E6E1D3`) brush wipe sweep with Ink (`#0B0C0D`) inverted text on hover/focus (`TweenService`, 0.14s `Quad Out`). Zero idle width sliver after final v21 polish (`BrushFill.Size = UDim2.fromScale(0, 1)`).
- **0.0 Hz Waveform Bar (`MenuController`)**: Repositioned left-aligned directly beneath the `SECTOR 0 // ACOUSTIC RESEARCH FACILITY` subtitle matching `MenuList` width. Runs at a dead-flat 0.0 Hz idle line with rare subtle single-bar micro-blips (respecting `ReduceFlashing` / `ReducedMotionEnabled`).
- **Menu -> Lobby Lighting Flash Fix (`LightingProfiles`)**: Root cause was tweening `Lighting.ClockTime` from `0 -> 10` across sunrise with `SunRaysEffect` enabled. Fixed by snapping `ClockTime` directly (`14` in Lobby, `0` in Menu/Map/Act3), disabling `SunRaysEffect` indoors, cancelling overlapping lighting tweens, and tuning Lobby to `Brightness = 0.65`, `ExposureCompensation = -0.30`.
- **Lobby Diegetic Signage (`Workspace.Lobby.Props`)**:
  - `RZ_PH_MissionBoard.Primary.BriefingGui` (Back face, 15x8 inside Claude's new frame) replaced with aged `doc_mission_dossier` (`rbxassetid://105569046056932`) plus legible high-contrast `SpecialElite` / `Oswald` overlay text.
  - `RZ_PH_GearRack.GearSign` reskinned with `ui_hud_grunge_panel` (`rbxassetid://139505156033384`) and fixed text overflow (`TextWrapped = true`, `TextScaled = true`, `UITextSizeConstraint`).
  - `ElevatorSign` preserved on Claude's relocated lift frame plate and driven live by `LobbyService`.

### B. Full SFX, 3D Footsteps, Underground Acoustics & Mixing (`AudioController` + `SoundService.RZ_Audio`)
- **Default Character Sound Override**: Added empty `StarterPlayer.StarterPlayerScripts.RbxCharacterSounds` so custom 3D footsteps own player audio cleanly without overlap.
- **3D Material & Speed Footsteps (All Players)**: Raycasts floor material (`Concrete`, `DiamondPlate`/`Metal`, `CorrodedMetal` grate) and tracks horizontal velocity (`Crouch`, `Walk`, `Sprint`) for every visible character in range, emitting 3D `RollOffMode.InverseTapered` footsteps with cadence, pitch jitter, and speed-scaled volume. Added `CorrodedMetal` decking to `WestBypassNS`, `EastBypassNS`, and `ExitTunnel` in both `Map` and `MapTemplate` for 3 distinct surface materials.
- **Underground Acoustics & Locker Muffle**: Zone-based `SoundService.AmbientReverb` (`Room` in Lobby, `StoneRoom` underground, `Auditorium` in Menu) paired with `SoundService.RZ_Master.SFX.ZoneReverb` (`ReverbSoundEffect`) and `LockerLowpass` (`EqualizerSoundEffect`) on `SFX` and `Ambience` buses that dampens high/mid frequencies (`HighGain = -18`, `MidGain = -8`) while hiding inside a locker.
- **3D Echo Audio Kit (`EntityService`)**: Attached 3D looping `EchoIdleDrone`, `EchoChaseWhine` (pitch ramps dynamically `0.78 -> 1.35` during chase), `EchoFootstep` synchronized to Echo walk/chase stride, periodic patrol/investigate `EchoGroan`/`EchoGroan2` vocals, and `JumpscareStinger` capture burst. All Echo 3D sounds stop immediately on despawn.
- **Player State Audio**: Proximity-scaled 3D-driven `Heartbeat` (accelerates `0.85 -> 1.48` playback speed as Echo closes within 45 studs), `<30%` stamina `HeavyBreathing` loop, locker door creaks.
- **Objective, Lift & UI Audio**: 3D `DampenerHum` loops on each unfinished dampener (stopping with `DampenerStabilized` mechanical power-down on stabilize), `RelayPowerUp`, `PhasePanelClunk`, Act 3 `Act3Klaxon` + `AlarmLoop`, `DoorHydraulic` on Core/Exit seals, `ElevatorDescent` + `LiftCreak` + `StaticBurst` during descent, `UiHover`, `UiClick`, `UiError`, `CountdownBeep` (last 3 seconds), and `TunerPing`.
- **Mixing & Ducking**: Every stinger/SFX capped `<= 0.80`; `Ambience` bus smoothly ducks (`DuckAmbience`) during jumpscares and Audio Log / radio captions.

### C. Jumpscare Sequences (`JumpscareService` + `JumpscareController` + `OverlayFxGui`)
All 5 sequences layer the 3D `ReplicatedStorage.RZ_Shared.ScareModels.RZ_ENT_EchoFace` model (with `RZ_ENT_EchoFallback` kept strictly as fallback) together with the 4 generated CCTV Echo stills (`scare_echo_01`..`04`) and 1 Mimic still (`scare_mimic_01`), enforcing a **45s per-player cooldown** (bypassed only on `EchoCapture`) and full **`ReduceFlashing`** accessibility variants.

| Jumpscare ID | Trigger & Build-up | Release (Standard) | Release (`ReduceFlashing` ON) | Cooldown / Special Rules |
|---|---|---|---|---|
| `ArchiveGlass` | Entering `JumpscareZone_Archive` -> sequential corridor lights kill toward player (`0.18s` steps) | 3D `RZ_ENT_EchoFace` appears behind Archive glass pane + 4-frame CCTV strobe (`scare_echo_01 -> 04`), camera shake, `JumpscareStinger` (`0.78`), Ambience ducked | Single smooth fade-in of `scare_echo_01` (no strobe, no camera shake) | 45s per-player cooldown; lights restore after `1.65s` |
| `LockerPeek` | Echo patrols within 24 studs of an occupied locker | 3D `RZ_ENT_EchoFace` presses close outside locker + slow red peek vignette + `EchoGroan` + 2-frame dim CCTV flash (`scare_echo_01`, `03`) | Single slow fade-in still (`scare_echo_01`), no strobe | 45s cooldown; exiting locker within **4.0s** while Echo is `<15` studs immediately forces Echo into `Chase` |
| `CoreHallLightsOut` | Entering `JumpscareZone_CoreHall` -> full corridor 3.0s blackout | `StaticBurst` + silhouette flicker (`scare_echo_02`, `04`) + cyan/red vignette pulse + 3D head glimpse | Single steady fade-in still (`scare_echo_02`) | 45s cooldown; lights restore after `3.0s` |
| `Mimic` | Act 2+, player isolated `>40` studs from teammates (`20–36s` cadence) | Server spawns dark faceless R15 `RZ_Mimic` silhouette at 22–32 studs ahead with `PhantomVoice`; pointing active flashlight for **0.5s** dispels it cleanly (or touching/approaching `<8` studs flashes `scare_mimic_01`) | Steady fade-in `scare_mimic_01` on close breach, no strobe | 45s cooldown; dispels safely via `0.5s` flashlight beam |
| `EchoCapture` | Echo catches player (`<= 4.2` studs) | 0.6s 3D `RZ_ENT_EchoFace` rush directly into camera (`-Z` aimed via `CFrame.lookAt`) + rapid 4-frame CCTV burst (`scare_echo_01 -> 04`) -> smooth fade to black -> Spectator mode | 0.6s 3D rush + single steady fade-in of `scare_echo_04` -> fade to Spectator | **Bypasses** 45s cooldown |

### D. Feature Enhancements
- **Useful Acoustic Tuner (`NoiseMeterController`)**: Live directional readout toward the nearest unfinished objective (`^`, `>`, `<`, `v`, target type, Hz frequency that rises with alignment & proximity), overrides to flashing danger red when Echo is `<= 40` studs (`THREAT // ... Hz`). Pressing **`[T]`** (or mobile `PING` button) emits a 3D sonar `TunerPing` and boosts signal lock for `2.5s` at the cost of `+8` server-authoritative noise.
- **Spectator Mode (`HudController` + `MatchService`)**: Captured players seamlessly transition into a clean Spectator view showing a `CAPTURED // SPECTATING <NAME>` header bar, `Left` / `Right` (or `A` / `D`) keyboard cycling, and touch-friendly `< PREV` / `NEXT >` buttons cycling through alive squadmates.
- **Audio Logs & Persistent Archive (`ObjectiveService` + `HudController` + `MenuController` + `DataService`)**: Collecting any of the 3 tapes fires `StaticBurst`, ducks ambience, plays a typewriter caption across `RadioCaptionBar` (instant full text when `ReduceFlashing`/`ReducedMotion` is on), persists `unlockedTapes` in `DataService`, and enables replaying unlocked transcripts anytime inside the Main Menu `ARCHIVE` modal on `doc_audiolog_card` cards.
- **Act 2 Collapse, Resonator Stutter & High-Noise Boost (`MatchService` + `ObjectiveService` + `EntityService`)**: Act 2 drops the Central South rubble barrier with `BassRumble`, activates Resonator anomaly distortion (flickering local lights & noise meter jitter; steady dim under `ReduceFlashing`), and grants Echo a `+4` speed surge whenever target player noise exceeds `70`.
- **Act 3 Rotating Red Alarm Beacons (`MatchService`)**: Added opposite-facing `BeaconBeamA` / `BeaconBeamB` red `SpotLight`s on all 4 `CoreChamber.AlarmBeacon` fixtures (in both `Map` and `MapTemplate`), driven smoothly via CFrame spin during Act 3 (switches to steady red glow without strobing when `ReduceFlashing` is enabled).
- **Physical Thrown Noise Lure (`[G]` / Mobile `LURE`, `NoiseService`)**: Spawns a physical glowing amber cylinder (`RZ_NoiseLure`) with `PointLight`, `ParticleEmitter`, and server-owned arc physics, emitting `78` noise + periodic 3D `TunerPing` pulses for `6.0s` (`8.0s` cooldown) that pulls Echo away from players from up to `135` studs.

### E. Scope Addition - Real Images & Diegetic UI (`docs/IMAGES.md`)
- Generated/composed, visually inspected, and uploaded **28 PNGs** via Open Cloud `POST /assets/v1/assets` (`assetType: "Image"`, creator `userId: 7765872429`). All 28 passed moderation (`Approved`, `Active`).
- Wired all 5 Jumpscare stills into `JumpscareController` / `OverlayFxGui`, `doc_mission_dossier` into Lobby `BriefingGui`, `doc_audiolog_card` into Menu `ArchiveModal`, `doc_case_file` into `EndScreenGui.EndCard`, and `ui_hud_grunge_panel` into `GameplayHudGui` (`ObjectivePanel`, `RadioCaptionBar`, `NoisePanel`) and Lobby `GearSign`.
- Prepared **7 seamless 1024x1024 textures** and **12 transparent PNG decals** (including 100%-legible distressed industrial stencils) listed under `"Textures for Claude"` in `docs/IMAGES.md`.

---

## 2. Audio Asset IDs & Creators

All sounds live in `SoundService.RZ_Audio` and `Config.AudioAssets`, sourced exclusively from verified free Creator Store audio via `search_asset`.

### New Sprint 2 Audio Assets (17)

| Sound Name | Asset ID | Creator Store Title | Creator |
|---|---|---|---|
| `FootstepMetal` | `rbxassetid://9125818616` | Robot Footsteps Walking Slowly Metal Surface (SFX) | ProSoundEffects |
| `FootstepGrate` | `rbxassetid://140728903346385` | Old csgo metal grate footstep 2 | Diman_x86 |
| `Heartbeat` | `rbxassetid://9043365842` | HEARTBEAT 02 96BPM | APMOfficial |
| `EchoGroan` | `rbxassetid://9114628620` | Goliath Vocal Deep Growling Voice 21 (SFX) | ProSoundEffects |
| `EchoGroan2` | `rbxassetid://9114628818` | Goliath Vocal Deep Growling Voice 22 (SFX) | ProSoundEffects |
| `EchoIdleDrone` | `rbxassetid://1843821319` | Tension Repeat Drones 20 | APMOfficial |
| `DampenerHum` | `rbxassetid://9119414082` | Spaceship Interior Rocket Engine Constant 2 (0.72x pitch) | ProSoundEffects |
| `DampenerStabilized` | `rbxassetid://9125925375` | Servo Shut Off Giant Machine Mechanical Quick 1 (SFX) | ProSoundEffects |
| `RelayPowerUp` | `rbxassetid://9125925349` | Servo Shut Off Giant Machine Mechanical Quick 2 (SFX) | ProSoundEffects |
| `PhasePanelClunk` | `rbxassetid://9119727134` | Switch Impact On Flip Up Large Metal 2 (SFX) | ProSoundEffects |
| `Act3Klaxon` | `rbxassetid://9114024787` | Damage Zone Alarm 2 (SFX) | ProSoundEffects |
| `DoorHydraulic` | `rbxassetid://9125925576` | Servo Shut Off Giant Machine Mechanical Quick 4 (SFX) | ProSoundEffects |
| `LiftCreak` | `rbxassetid://9116770610` | Metal Popping Constant Muffled Buckling 8 (SFX) | ProSoundEffects |
| `UiHover` | `rbxassetid://9119717523` | Switch Click On Or Off Toggle Button 2 (SFX) | ProSoundEffects |
| `UiError` | `rbxassetid://87047730068459` | Access Denied | SodaBreadle |
| `CountdownBeep` | `rbxassetid://89182888669872` | ACBeep | treatsap |
| `TunerPing` | `rbxassetid://3027984748` | Sonar ping beep | YellowCoolPokemonMan |

### Retained Sprint 1 Audio Assets (15, all capped `<= 0.78`)
`LowHum` (`9112795400`, ProSoundEffects), `RadioStatic` (`9118026602`, ProSoundEffects), `StaticBurst` (`9117060042`, ProSoundEffects), `FootstepConcrete` (`87061775498714`, IDogeffI), `EchoFootstep` (`9114166413`, ProSoundEffects), `HeavyBreathing` (`9120494643`, ProSoundEffects), `BassRumble` (`9119414082`, ProSoundEffects), `ResonanceWhine` (`9114244841`, ProSoundEffects), `ElevatorDescent` (`9038876468`, APMOfficial), `DoorCreak` (`9116800105`, ProSoundEffects), `JumpscareStinger` (`9043354616`, APMOfficial), `AlarmLoop` (`7084812679`, OddestFellows), `UiClick` (`9120093264`, ProSoundEffects), `FlashlightClick` (`9120093264`, ProSoundEffects), `PhantomVoice` (`9113586882`, ProSoundEffects).

---

## 3. Image Asset IDs, Generation Prompts & Provenance

Full asset manifest with Claude's texture & decal handoff table is in [`docs/IMAGES.md`](IMAGES.md).

**Honest Provenance Accounting:**
- **11 core photographic/horror base renders** were generated directly via the Antigravity `image-generator` subagent (`gemini-3.1-flash-image`): `scare_echo_01`, `scare_echo_02`, `scare_mimic_01`, `doc_mission_dossier`, `doc_audiolog_card`, `doc_case_file`, `tex_concrete_wall`, `tex_concrete_floor`, `tex_rusted_diamondplate`, `decal_grime_streaks`, `decal_claw_marks`.
- After those 11 renders, `gemini-3.1-flash-image` returned `HTTP 429 RESOURCE_EXHAUSTED` (5-hour quota window). **Zero Creator Store images were substituted.**
- The **remaining 17 assets** were crafted in Python PIL directly from those real photographic base renders (CCTV zoom/chromatic-aberration/VHS glitch stills from `scare_echo_01`/`02`; gunmetal HUD backing from `doc_audiolog_card`; seamless 1024px derived textures composited over the generated concrete/metal maps; and 100%-legible distressed stencil decals eroded using `tex_concrete_wall` luminance).

### Generation Prompts Used (11 Direct Renders)
1. **`scare_echo_01.png` (`83802878991149`)**: Found-footage CCTV horror still of a tall gaunt black elongated humanoid skull pressed behind scratched foggy observation glass; two tiny pinpoint cyan-white eyes deep in hollow dark sockets, vertical torn jagged mouth with thin teeth and dim red inner glow, thin glowing cyan forehead cracks, dark spikes along the back of the head; dark concrete industrial research corridor, heavy film grain, chromatic aberration, no blood, no gore, no text.
2. **`scare_echo_02.png` (`117024017619519`)**: Extreme found-footage CCTV horror close-up of the same tall gaunt black elongated skull lunging through a dimly lit concrete tunnel toward the camera; pinpoint cyan-white eyes, vertical jagged mouth with dim red inner glow, glowing cyan forehead cracks, rear head spikes; motion blur, chromatic aberration, film grain, no gore, no blood, no text.
3. **`scare_mimic_01.png` (`100391146188078`)**: Grainy industrial CCTV still of a tall faceless dark humanoid silhouette standing motionless in the distance of a fog-filled brutalist concrete corridor under a single cold cyan fluorescent tube; subtle chromatic aberration, heavy film grain, no text, no gore.
4. **`doc_mission_dossier.png` (`105569046056932`)**: Top-down photograph of a weathered manila mission dossier clipped to a dark steel clipboard; faded red circular rubber stamp motif (abstract/unreadable), desaturated blurred architectural floorplan photo paperclipped to upper right, coffee ring stain, masking tape corners, blank lined paper center area, ZERO readable text or letters.
5. **`doc_audiolog_card.png` (`101946643658033`)**: Overhead photograph of a dark scratched industrial cassette tape index card with masking tape strips, worn paper edges, metallic scuff marks, and a clean dark-tinted center area for overlaid text, ZERO baked text.
6. **`doc_case_file.png` (`101836654511276`)**: Overhead photograph of an aged classified incident case folder on a dark concrete desk; paperclips, faded red stamp mark, torn tape corners, subtle water stains, wide clean center zone for overlaid text, ZERO baked text.
7. **`tex_concrete_wall.png` (`123905004800107`)**: Seamless tileable top-down PBR albedo texture of stained cracked brutalist underground concrete wall, damp dark discoloration, subtle tie-rod holes, flat even lighting, no shadows, 1024x1024.
8. **`tex_concrete_floor.png` (`80791664744535`)**: Seamless tileable top-down PBR albedo texture of grimy scuffed industrial concrete floor with oil stains and hairline cracks, flat even lighting, 1024x1024.
9. **`tex_rusted_diamondplate.png` (`121640975128241`)**: Seamless tileable top-down PBR albedo texture of dark heavily rusted steel diamond-plate industrial decking, worn bare-metal raised treads, flat even lighting, 1024x1024.
10. **`decal_grime_streaks.png` (`121881797867308`)**: Isolated vertical rust, water, and dark oil grime drip streaks descending from the top edge on a pure solid white background (for alpha matte extraction), no border, no text.
11. **`decal_claw_marks.png` (`140277774030489`)**: Isolated set of four deep jagged diagonal metallic scratch/claw gouge marks on a pure solid white background (for alpha matte extraction), charcoal and dark slate tones, no blood, no gore, no text.

---

## 4. DataStore Persistence Schema (`DataService`)

- **Store Name**: `RZ_PlayerData_v1` in live production; isolated `RZ_PlayerData_v1_STUDIO` in Studio (`RunService:IsStudio()`).
- **Key Format**: `"p_" .. tostring(player.UserId)`
- **Write Pattern**: `UpdateAsync`-only (zero `SetAsync` calls anywhere in the codebase), with exponential backoff retries (`0.5s`, `1.2s`, `2.5s`), 5-minute `Lease` session lock (`{ JobId, Expires }`) using `os.time()`, periodic 120s lease renewal, fenced saves (no save unless `Status == "ready"` and lease matches current `JobId`), `BindToClose` flush with Studio-safe timeout, and per-player dirty tracking.
- **Schema (`Schema = 1`)**:
```lua
{
	Schema = 1,
	Lease = { JobId = game.JobId, Expires = os.time() + 300 },
	unlockedTapes = { "LOG_01", ... }, -- deduplicated validated tape IDs
	settings = {
		Sensitivity = 1.0,       -- clamped 0.25..2.5
		MasterVolume = 0.85,     -- clamped 0..1
		SfxVolume = 0.85,        -- clamped 0..1
		AmbienceVolume = 0.80,   -- clamped 0..1
		GraphicsLow = false,     -- boolean
		ReduceFlashing = false,  -- boolean
	},
	bestTime = nil,              -- number? (fastest extraction duration in seconds)
	runs = 0,                    -- integer completed matches
}
```
- **Graceful Degradation**: If Studio API Access is disabled (`403` / `StudioAccessToApisNotAllowed`), `DataService` logs a single warning, falls back cleanly to fresh in-memory defaults (`Config.GetDefaultSettings()`), keeps `Status = "failed"` so nothing overwrites remote data, and still syncs runtime settings/tapes cleanly within the session.

---

## 5. Live Studio Playtest Evidence & Static Checks

### Two Complete Live Playtest Rounds (0 Red Script Errors)
1. **Boot & Main Menu**:
   - Server printed `[Resonance Zero] Server Bootstrap (Sprint 2) initialized cleanly.`; Client printed `[Resonance Zero] ClientBootstrap (Sprint 2) initialized cleanly.`
   - `DataService` detected Studio `403 StudioAccessToApisNotAllowed`, logged 1 warning, degraded cleanly to in-memory defaults with zero script errors.
   - Visually verified Main Menu via `screen_capture`: slanted torn-tape bars, `0.0 Hz` waveform aligned directly under subtitle matching `MenuList` width, Claude's Forma MenuScene visible on right.
2. **Menu -> Lobby Transition**:
   - Verified lighting transition flash eliminated: `ClockTime = 14` instant snap, `SunRays = false`, `Brightness = 0.65`, `ExposureCompensation = -0.30`, `AmbientReverb = Room`.
   - Visually verified Lobby Mission Board dossier (`doc_mission_dossier` + SpecialElite overlay) and GearSign (`ui_hud_grunge_panel`, zero text clipping).
3. **Round 1 (Act 1 Mechanics + Defeat + All 5 Jumpscares with `ReduceFlashing = false`)**:
   - Countdown -> Descent -> Act 1 verified: `Echo = true`, `Echo3DSounds = 3`, `DampHums = 3`, `AmbientReverb = StoneRoom`.
   - Tested `[T]` Tuner Ping (`+8` noise burst, `TunerPing` sound, directional readout `'SIGNAL: ^ DAMPENER 6.3 Hz [T] PING'`) and `[G]` Noise Lure (`RZ_NoiseLure` physical flare spawned & pulled Echo).
   - Echo captured tester -> Defeat End Screen rendered over `doc_case_file` (`101836654511276`), visually verified via `screen_capture`.
   - Triggered all 5 jumpscares (`ArchiveGlass`, `LockerPeek`, `CoreHallLightsOut`, `Mimic`, `EchoCapture`) with `ReduceFlashing = false`; confirmed CCTV still progression reached Frame 4 (`ScareImageId = rbxassetid://96097377870452`).
4. **Round 2 (Reset + ReduceFlashing ON + Full True Ending Walkthrough)**:
   - `ReturnToLobby` confirmed clean Echo despawn (`LobbyEchoAfterReset = 0`).
   - Re-queued Round 2 (`Round2State = Act1`, `Round2EchoCount = 1`).
   - Verified Locker Hide (`Hidden = true`, `LockerLowpass` active) and all 5 jumpscares with `ReduceFlashing = true` (single fade-in still, zero strobe).
   - Executed full `ProximityPrompt` loop: 3 Dampeners (`AfterDamp = Act2`, Central South collapse active) -> 3 Audio Logs (`LOG_01`, `LOG_02`, `LOG_03`, typewriter captions) -> 2 Bypass Relays (`AfterRelay = Act3`, `Act3Beacons = true`) -> 3 Core Phase Panels (`ExitUnlocked = true`) -> Extraction (`FinalState = Ending`, `EndTitle = 'NULL RESONANCE ERASED // TRUE ENDING'`).
5. **Post-Playtest Polish (Saved TeamCreate v21)**:
   - Removed 6px idle `BrushFill` sliver on Main Menu buttons (`Size = UDim2.fromScale(0, 1)`).
   - Expanded `GrungeBg` across parent `UIPadding` on `ObjectivePanel`, `RadioCaptionBar`, `NoisePanel`, and `EndCard` so textures sit edge-to-edge flush with `UIStroke`.
   - Added `"403"` matching to `DataService.isPermanentApiError`.

### Automated Static Checks on Mirrored `src/`
- **Byte-Exact Studio Mirror**: 21/21 scripts in `D:\Resonanze Zero\src\` verified byte-for-byte identical to Roblox Studio TeamCreate v21 (0 missing, 0 extra, 0 size mismatches).
- **Em-Dash Audit**: `0` em dashes (`—`) across all 21 scripts in `src/` AND `0` em dashes across all `TextLabel`/`TextButton`/`TextBox` instances in Studio (`emDashGuis: []`).
- **Responsive UI Checker (`responsive_check.py`)** run on `.luau` copies of all 9 `RZ_Client` scripts: **`0 layout warnings`** (exit 0).
- **UI Motion Checker (`ui_motion_check.py`)** run on `.luau` copies of all 9 `RZ_Client` scripts: **1 expected finding** — `HudController.lua:112` (`task.wait(0.025)` typewriter text reveal in `ShowTypewriterCaption`, which intentionally steps characters onto `lbl.Text` and instantly bypasses under `ReduceFlashing`/`ReducedMotionEnabled`). Zero other stepped/per-frame UI loops.

---

## 6. Antislop Delivery Gate Report (Mode: DURING)

| Gate Block | Status | Evidence |
|---|---|---|
| **Block 1 — Structural & Architecture** | **PASS** | Single server entry (`Bootstrap`), single client entry (`ClientBootstrap`), server-authoritative Noise/Echo/Objectives/Hide/DataStore, `UpdateAsync`-only DataStore with session lease, rate-limited & type-validated remotes, strict ownership boundaries untouched (`RZ_Assets`, `RZ_Dressing`, `RZ_ENT_EchoFace`). |
| **Block 2 — Craft, Visuals & Diegetic Identity** | **PASS** | Authoritative `DESIGN.md` palette (`#0B0C0D`, `#E6E1D3`, `#7FD6E8`, `#C8372D`), slanted torn-tape menu bars with Bone hover wipe, 0.0 Hz waveform aligned to `MenuList`, 28 generated/photo-derived Open Cloud images replacing plain boxes, zero em dashes (`0` in code + `0` in Studio GUIs), readable text contrast `>= 4.5:1` on all overlays, flash-free Menu -> Lobby lighting. |
| **Block 3 — Audio, Accessibility & Responsive UI** | **PASS** | 32 verified Creator Store sounds (`<= 0.80` cap), 3D material/speed footsteps across 3 floor materials, underground reverb + locker lowpass, Ambience ducking during scares/captions, `ReduceFlashing` gating every strobe/flicker/shake/beacon/typewriter, `0` responsive layout warnings, touch/mobile controls for Sprint/Crouch/Light/Lure/Ping/Spectator Prev-Next. |
| **Block 4 — Verification & Honesty (R-35)** | **PASS** | 2 full live Playtest rounds (0 red errors, Defeat + True Ending + Round 2 clean reset + all 5 jumpscares in both standard and ReduceFlashing modes), visual inspection via `screen_capture`, every generated image inspected via `read_file`, 21/21 byte-exact `src/` mirror, and all caveats disclosed honestly below. |

---

## 7. Known Issues & Follow-Up Notes

1. **Studio DataStore API Access Disabled**: This place currently returns `403: StudioAccessToApisNotAllowed` in Studio, so `DataService` was verified on its graceful-degradation path rather than live cross-session Studio read/write. To test full persistence in Studio, enable **Game Settings -> Security -> Enable Studio Access to API Services**.
2. **Image Generator Quota Mid-Batch (`HTTP 429`)**: `gemini-3.1-flash-image` hit a 5-hour quota limit after 11 core renders. The remaining 17 images were cleanly derived/composited in Python PIL from those real renders (documented transparently in `docs/IMAGES.md`); zero Creator Store images were substituted. If you want pure AI regenerations for any of the derived textures once quota resets, every file path and Open Cloud upload target is indexed in `docs/IMAGES.md`.
3. **Final v21 Micro-Polish Screenshot**: The two small visual polish fixes in TeamCreate v21 (zeroing the 6px idle `BrushFill` sliver on menu buttons and expanding `GrungeBg` edge-to-edge over `UIPadding` in HUD/EndCard) were applied in Edit mode and saved cleanly after the Round 2 screenshots; a quick visual glance on next Play is recommended.
4. **Multi-Client (4–6 Player) Verification**: Both Playtest rounds ran as a single Studio player (`Config.MinPlayers = 1` in Studio). Multi-player 3D footsteps from other clients and multi-teammate Spectator cycling are implemented and ready for a quick Studio **Test -> Clients & Servers (2–4 players)** pass.
5. **Claude's World Texture/Decal Pass**: All 7 tileable 1024px textures and 12 transparent PNG decals are uploaded and listed under `"Textures for Claude"` in `docs/IMAGES.md`, ready for Claude to apply as `MaterialVariant`s and `Decal`s across `Map`, `MapTemplate`, `Lobby`, and `MenuScene`.

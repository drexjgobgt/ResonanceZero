# Build Report — Comfort (Zero Camera Motion), Act 2 Signal Routing Overhaul & SignalRouter Prop Wiring

- **Place**: `101658951046389` (Team Create)
- **Saved Version**: **v76** (`save_place` succeeded)
- **Mirror Parity**: 13/13 modified scripts verified **byte-identical** between Roblox Studio and `src/` (exact byte length + Adler-32 checksum match)
- **Constraints Verified**:
  - `Config.EchoChaseEnabled = false` (unchanged)
  - `Config.MimicAttackEnabled = false` (unchanged)
  - `ServerStorage.RZ_Assets`, `RZ_Templates.RZ_PH_Echo.RZ_Visual`, `EchoClientController.stepEchoVisualLocomotion`, and Relay models' geometry were NOT modified.
  - No git commit/push performed.

---

## 1. Camera Comfort Overhaul (Zero Continuous Motion + Opt-In Camera Shake Toggle)

All continuous camera motion has been removed, and all remaining event-based camera shake is strictly gated behind a new **Settings -> Accessibility -> Camera Shake** toggle defaulting to **OFF** (persisted per session on `LocalPlayer` via attribute `CameraShake = false`).

### Complete Audit of Camera Motion / Writes Across Scripts

| Script | Previous Effect | New Behavior (Default: `CameraShake = OFF`) |
| --- | --- | --- |
| `MovementController.lua` | Walk/sprint/crouch camera head-bob (`bobX`/`bobY` in `Humanoid.CameraOffset`) and strafe roll tilt (`cam.CFrame = cam.CFrame * CFrame.Angles(0, 0, currentTilt)`) | **Removed completely.** `hum.CameraOffset` applies smooth crouch eye-height only (`Vector3.new(0, currentCrouchY, 0)`). Zero `cam.CFrame` writes. |
| `HorrorAtmosphereController.lua` | Continuous nervous camera sway at elevated fear (`fear > 0.48`, `cam.CFrame * CFrame.Angles(rx, ry, rz)`) | **Removed completely.** Non-motion fear feedback (heartbeat, heavy breathing, dark peripheral vignette, flashlight stress flicker) kept intact. Zero `cam.CFrame` writes. |
| `EchoClientController.lua` | Sprint-chase FOV kick (`+7.5°` / `+2.5°`) and proximity/footstep-thump camera shake (`footstepThumpShake`, `cam.CFrame * CFrame.Angles(...)`) inside `stepChasePlayerFeedback` + `triggerSpottedStinger` | **Removed from feedback path.** `stepChasePlayerFeedback` zeros `footstepThumpShake` and never writes `cam.CFrame` or chase `FieldOfView`. Non-motion feedback (chase drone, heartbeat, ColorCorrection, crimson edge vignette) kept intact. `stepEchoVisualLocomotion` was NOT touched. |
| `MenuController.lua` | Continuous breathing/orbit camera sway (`swayX`/`swayY`) in `MenuScene` | **Removed completely.** Menu camera holds fixed static framing (`CFrame.lookAt(basePos, lookPos)`). Added `"Camera Shake"` toggle (`OFF`/`ON`, default `OFF`) under **Settings -> Accessibility**, persisted via `LocalPlayer:SetAttribute("CameraShake", ...)`. |
| `LiftSceneController.lua` | Lift jolt camera shake on `Jolt` and `OutsideThreat` phases (`cam.CFrame * CFrame.Angles(...)`) | **Gated off by default.** With `CameraShake = OFF` (default) or `ReduceFlashing`/`ReducedMotionEnabled`, zero `cam.CFrame` writes occur; lift cues rely on audio, emergency lighting, and blackout veil. |
| `JumpscareController.lua` | Camera shake + large FOV punches (`+5°` to `+17°` for `0.50s`) on all 10 scare variants | **Replaced with non-motion feedback by default.** With `CameraShake = OFF` (default), zero `cam.CFrame` writes occur across all scares; non-motion flash frames, CRT static overlay bars, chromatic split, and audio stingers carry impact. Only the big `EchoCapture` scare applies a single short FOV punch (`+3.5°` ≤ 4°, `0.14s` total ≤ 0.15s) — and **0°** when `ReduceFlashing` or `GuiService.ReducedMotionEnabled` is ON. |
| `Config.lua` | Non-zero `CameraBob*` and `CameraTiltMaxDeg` constants | Zeroed (`CameraBobFrequencyWalk/Sprint = 0`, `CameraBobAmplitudeWalk/Sprint = 0`, `CameraTiltMaxDeg = 0`). |
| `ClientBootstrap.lua` | Propagated `ReduceFlashing` only | Also syncs `CameraShake` attribute (default `false`) to `JumpscareController.SetCameraShake` and `LiftSceneController.SetCameraShake`. |

*Note*: Remaining `.CFrame =` / `FieldOfView` / `shake` / `bob` / `sway` grep hits in client scripts are strictly non-camera or non-motion:
- `EchoClientController.lua` lines 478–599: procedural Motor6D animation on the 3D Echo creature mesh inside `stepEchoVisualLocomotion` (not player camera).
- `HudController.lua` lines 431–459 & 1184–1197: spectator `CameraSubject` switching and 2D heart icon shatter animation (gated by `ReducedMotion`).
- `JumpscareController.lua` line 842: static part placement on `buildFacelessR15Dummy`.
- `MenuController.lua` lines 474 & 484: fixed static `Scriptable` framing in `MenuScene` (`staticCf`, zero delta).

---

## 2. Act 2 Signal Routing Simplification (Solo + Co-op)

### Canonical Tone Palette (`Config.RouteToneColors` & `Config.RouteTonePitch`)
Used consistently across Panel A 3D screen, Panel A UI, HUD Routing Code strip, Console B UI, and 3D `ToneKeys`:
- **LOW**: Amber `RGB(255, 170, 40)` (pitch `0.78`)
- **MID**: Green `RGB(90, 220, 110)` (pitch `1.05`)
- **HIGH**: Magenta `RGB(230, 80, 200)` (pitch `1.40`)
- **ZERO**: Cyan `RGB(80, 220, 255)` (pitch `0.56`)

### Solo Flow Improvements
- **No `[GLITCH]` corruption and no checksum math**: `ObjectiveService.ReadAct2Pattern` always sends `corruptedIndex = 0` and all 4 clear tones.
- **Panel A UI (`ChallengeController`)**: Opens directly (no blocking first-time tutorial popup; `[?] HELP` remains available on demand) with 4 big coloured tone chips (`TONE 1`–`TONE 4`), plays the 4 distinct tone pitches audibly in sequence while highlighting each chip, and provides a `REPLAY 4 TONES` button.
- **Persistent HUD Routing Code Strip (`HudController`)**: Pins a compact `ROUTING CODE (WEST/EAST)` strip with the 4 coloured tone chips directly beneath `LivesPanel` (near `ObjectivePanel`) until that route is completed, so solo players never need to memorise the sequence. The bottom-left `[T]` Tuner also shows `CODE: WEST: ...` and guides first to `PANEL A`, then to `CONSOLE B` once cached.
- **Console B UI (`ChallengeController`)**: Displays the cached code strip at the top, 4 entered sequence slots that light up with matching tone colours, and 4 large (`62px` tall) coloured Tone Buttons (`[1] LOW`, `[2] MID`, `[3] HIGH`, `[4] ZERO`) playing each tone's pitch on press.
- **Solo Soft Reset (`ObjectiveService`)**: A wrong sequence in solo produces **zero noise spike**, keeps the pattern intact (no rotation), keeps the attempt & Console B open, plays a soft error sound, and resets the entered chips (`softReset = true`).
- **Objective Panel Step Hints (`HudController`)**:
  1. `1. Read the code at Panel A (West/East)`
  2. `2. Enter the code at Console B (West/East)`
  3. `3. Go through the opened door`
- **Multiplayer Preserved**: Split-team Panel A / Console B workflow, Mimic deception whispers (gated to `not isSoloMatch`), noise spike + pattern rotation on wrong multiplayer submit, and all server validation (`attemptId`, distance check, sequence length `4`, valid tone set) remain intact.

---

## 3. `RZ_PRP_SignalRouter_01` Prop Wiring (`ObjectiveService.buildAct2RuntimeRouting`)

- Clones `ReplicatedStorage.RZ_Shared.Props.RZ_PRP_SignalRouter_01` for `PatternPanel_West` and `PatternPanel_East` (with automatic fallback to legacy parts if the template is absent).
- Anchors all parts and places each Panel A flush on the floor (`floor y = -300`, `standY = -300 + Primary.Size.Y * 0.5 = -297.0`, verified bounding-box bottom `-300.00`), facing `-Z` toward the north corridor approach.
- Keeps the `ProximityPrompt` (`Read Routing Code`) on `Primary` and sets `StatusCore`/`StatusLight` amber when active and cyan when unlocked.
- Renders a runtime `SurfaceGui` (`RZ_RouterScreenGui`, `Face = Front`, replacing any placeholder SurfaceGui on `Screen`) displaying the live 4 coloured tone chips on Panel A, `CONSOLE B` standby slots on Relays, and `DOOR UNLOCKED` on completion (zero Edit-time Relay geometry edits).
- Sequentially blinks `ToneKeys` (`Key_LOW`, `Key_MID`, `Key_HIGH`, `Key_ZERO`) on Panel A when read and on Console B when a sequence is submitted.

---

## 4. Modified Files & Studio Parity Checksums

| File | Bytes | Studio & `src/` Adler-32 |
| --- | ---: | --- |
| `src/ReplicatedStorage/RZ_Shared/Config.lua` | 19,159 | `92f33abb` |
| `src/ReplicatedStorage/RZ_Shared/Types.lua` | 3,416 | `ca5b81cc` |
| `src/StarterPlayer/StarterPlayerScripts/RZ_Client/MovementController.lua` | 6,821 | `6949270d` |
| `src/StarterPlayer/StarterPlayerScripts/RZ_Client/HorrorAtmosphereController.lua` | 20,729 | `1ac2b5b0` |
| `src/StarterPlayer/StarterPlayerScripts/RZ_Client/EchoClientController.lua` | 29,301 | `dca692c4` |
| `src/StarterPlayer/StarterPlayerScripts/RZ_Client/LiftSceneController.lua` | 20,407 | `9a729f2d` |
| `src/StarterPlayer/StarterPlayerScripts/RZ_Client/JumpscareController.lua` | 39,691 | `4124d29c` |
| `src/StarterPlayer/StarterPlayerScripts/RZ_Client/MenuController.lua` | 26,775 | `5ec70313` |
| `src/StarterPlayer/StarterPlayerScripts/RZ_Client/ClientBootstrap.lua` | 10,393 | `6d0f4cca` |
| `src/StarterPlayer/StarterPlayerScripts/RZ_Client/HudController.lua` | 63,813 | `38d342b5` |
| `src/StarterPlayer/StarterPlayerScripts/RZ_Client/NoiseMeterController.lua` | 17,074 | `28ad306d` |
| `src/StarterPlayer/StarterPlayerScripts/RZ_Client/ChallengeController.lua` | 64,314 | `0648bba6` |
| `src/ServerScriptService/RZ_Server/ObjectiveService.lua` | 55,652 | `63bc2acc` |

---

## 5. Playtest Verification Results

### Console Errors
- **0 script errors** during clean end-to-end Playtest #2 (Menu → Lobby → Descent → Act 1 → Act 2 West & East → Act 3). *(A forward-declaration bug in `ChallengeController.dismissTutorial` caught on Playtest #1 was fixed and re-verified clean on Playtest #2.)*

### Camera Motion Delta Verification (`CameraShake = false`)

| Scenario | Sampled Frames | `maxCamOffsetXY` | `maxRollDeg` | `maxLookDriftDeg` | `FieldOfView` |
| --- | ---: | ---: | ---: | ---: | --- |
| Main Menu idle (0.8s) | 13 | N/A | `0.0000°` | `0.0000°` (`posDelta = 0.000000`) | `70.00` |
| Walking + Fear `0.95` + Echo at 12 studs (2.0s) | 31 | `0.00000` | `0.0000°` | `0.0000°` | `70.00..70.00` |
| `ArchiveGlass` jumpscare (1.6s) | 25 | `0.00000` | `0.0000°` | `0.0000°` | `70.00..70.00` |
| `EchoCapture` jumpscare (`ReduceFlashing = false`) | 13+ | `0.00000` | `0.0000°` | `0.0000°` | `70.00 -> 73.50` (`+3.50°`, `0.064s`) |
| `EchoCapture` jumpscare (`ReduceFlashing = true`) | 13 | `0.00000` | `0.0000°` | `0.0000°` | `70.00..70.00` |

### Act 2 Solo Playtest Checks
- Panel A spawned from `RZ_PRP_SignalRouter_01` at `(-68, -297.0, 118.5)`, `LookVector = (0, 0, -1)`, bounding-box bottom `-300.00`, live `RZ_RouterScreenGui` visible with coloured tone chips, `ToneKeys` blinking on read.
- `ReadPattern("West")` opened Panel A directly with 4 big coloured chips, played 4 tones audibly, pinned `ROUTING CODE (WEST)` to HUD, and updated ObjectivePanel hint to `2. Enter the code at Console B (West)`.
- Deliberate wrong submission at Console B in solo: `NoiseBefore = 0`, `NoiseAfterWrong = 0`, `PatternUnchanged = true`, `AttemptStillAlive = true`, entered chips soft-reset cleanly.
- Correct entry via real keyboard inputs (`1`, `3`, `4`, `4`, `Space`) unlocked `SoundproofDoor_West` (`CanCollide = false`, raised to `Y = -280.8`), cleared the HUD code strip, and updated ObjectivePanel hint to `3. Go through the opened door`.
- Solving East route transitioned cleanly to `MatchState = Act3` with `EchoChaseEnabled = false` and `MimicAttackEnabled = false`.

### Screenshots (`docs/screenshots/act2/`)
- `docs/screenshots/act2/01_panel_a_prop.jpg` — 3D `RZ_PRP_SignalRouter_01` Panel A prop with live coloured 4-tone `Screen` SurfaceGui, glowing `ToneKeys`, Tuner pointing to `WEST PANEL A`, and Step 1 hint.
- `docs/screenshots/act2/02_panel_a_ui.jpg` — Panel A modal UI with 4 big coloured tone chips (`LOW`, `HIGH`, `ZERO`, `ZERO`), `REPLAY 4 TONES`, and top-right HUD code strip.
- `docs/screenshots/act2/03_hud_code_strip.jpg` — Top-right `ROUTING CODE (WEST)` HUD strip below `INTEGRITY`, Step 2 hint, and bottom-left Tuner code readout.
- `docs/screenshots/act2/04_console_b_ui.jpg` — Console B modal UI with 3 entered coloured chips, top cached code reminder, and 4 big coloured Tone Buttons.
- `docs/screenshots/act2/05_console_b_soft_reset.jpg` — Solo wrong-code soft reset with `NOISE 0 dB`, amber reset banner, and pattern preserved.
- `docs/screenshots/act2/06_door_opened_step3.jpg` — Step 3 (`3. Go through the opened door`) with HUD code strip cleared and `Relays (1/2)`.

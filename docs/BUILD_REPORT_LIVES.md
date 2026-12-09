# Resonance Zero - Player Lives (Hearts) & Playtest No-Chase Build Report

- **Place**: `101658951046389` (Team Create)
- **Saved Version**: **v62** (`save_place`, Team Create)
- **Source Mirror**: `D:\Resonanze Zero\src\` (100% byte-identical CRC32 parity across all 7 edited scripts)
- **Protected Assets Untouched**: `ServerStorage.RZ_Assets`, `ServerStorage.RZ_Templates.RZ_PH_Echo.RZ_Visual`, and `EchoClientController.stepEchoVisualLocomotion` (Claude-owned procedural gait block) were not modified.

---

## 1. Summary of Changes

### Task A: Playtest No-Chase Toggle (`Config.EchoChaseEnabled = false`)
- Added `Config.EchoChaseEnabled = false` in `ReplicatedStorage.RZ_Shared.Config` with the required reminder comment (`-- PLAYTEST: Echo never chases/captures. Set true only when the owner says publish.`).
- Guarded every Chase and Capture transition in `ServerScriptService.RZ_Server.EntityService`:
  - Sight detection (`findVisiblePlayer`), high-noise threshold (`Config.EchoHighNoiseChaseThreshold`), active Chase continuation, Capture at `Config.EchoCaptureRange`, and post-LockerPeek early-exit chase all fall back to `"Investigate"` toward the last seen/noise position when `Config.EchoChaseEnabled ~= true`.
  - `ChaseIntensity` attribute and `ChaseCueRemote` intensity are forced to `0.0` while chase is disabled (distance and resonator distortion still report for the Noise Meter / Tuner).
- Guarded `triggerSpottedStinger` and `stepChasePlayerFeedback` in `StarterPlayerScripts.RZ_Client.EchoClientController` (outside `stepEchoVisualLocomotion`) so zero chase drone, crimson edge vignette, red ColorCorrection, chase FOV kick, or spotted stinger fire when `Config.EchoChaseEnabled ~= true`.

### Task B: Server-Authoritative Player Lives (Hearts)
- Added lives tuning in `Config.lua`:
  - `Config.LivesStandard = 3`
  - `Config.LivesHardcore = 2`
  - `Config.LifeLostRespawnDelay = 1.8`
  - `Config.LifeLostInvulnDuration = 4.0`
- Registered server-to-client-only `RemoteEvent` `ReplicatedStorage.RZ_Remotes.LifeLost` centrally in `Bootstrap.lua` (no `OnServerEvent` listener; clients cannot spoof or trigger life changes).
- Initialized `MaxLives`, `Lives`, and `Invulnerable` player attributes in `Bootstrap.onPlayerAdded` and synchronized them from `Shared:GetAttribute("Difficulty")` (`"Standard"` = 3, `"Hardcore"` = 2) on `MatchService.StartDescent`, `MatchService.TeleportToLobby`, and `MatchService.EndMatch`.
- Reworked `EntityService.capturePlayer(victim)` (server-authoritative):
  - Enforces strict guards against double-capture (`capturingPlayers[victim]`) and invulnerability (`Invulnerable == true`). Also excluded invulnerable/capturing players from `findVisiblePlayer()` and chase targeting.
  - Decrements `Lives`, resets victim noise, fires `LifeLost` with `{ lives, maxLives, isFinal }`, and plays the existing `EchoCapture` jumpscare.
  - **When `Lives > 0`**: keeps `Alive = true` and `Spectating = false`, sets `Invulnerable = true` immediately, pushes The Echo away to `LostTrack` targeting the farthest map waypoint, and after `1.8s` teleports the victim to a safe checkpoint and runs a `4.0s` post-respawn invulnerability window.
  - **Safe Respawn Checkpoint Policy (`pickSafeRespawnCFrame`)**: prefers the Map Lift Arrival cab (`Map.Architecture.LiftArrival.RZ_PH_MapElevatorCab.SpawnSlot2`, approx `(0, -296.5, -5)`) whenever The Echo is `>= 45` studs away. If The Echo is within 45 studs of Lift Arrival, picks the farthest already-reached safe checkpoint for the current Act (Act 1+: `WP_01`/`WP_02`; Act 2+: West/East corridor hubs `WP_08`/`WP_13`; Act 3: Core approach `WP_17`/`WP_20`), facing `+Z`.
  - **When `Lives == 0`**: immediately sets `Alive = false` and `Invulnerable = false`, lets the jumpscare and final heart shatter play (`2.75s`), then runs the existing elimination flow (`Spectating = true`, teleport to holding area, `onPlayerCapturedCb` -> `MatchService.CheckAllEliminated()` -> `Defeat` in solo).

### Task C: Hearts HUD + Life-Lost Animation
- Built `GameplayHudGui.LivesPanel` in `HudController.lua`:
  - Positioned top-right directly beneath `ObjectivePanel` (`Position = UDim2.new(0.98, 0, 0.03, 110)`, `AnchorPoint = (1, 0)`, `Size = 264x54`), keeping `BottomLeftHud`, `ObjectivePanel`, `ControlHintsPanel`, `RadioCaptionBar`, and mobile touch controls completely unobstructed across all 5 viewports under `UiScaleController`.
  - Uses existing Ink Dark (`#0B0C0D`) + `GrungeBg` + Oswald/SpecialElite typography (zero em dashes).
  - Standard mode: Cyan `#7FD6E8` border and `INTEGRITY` label with 3 crimson heart slots (`\u{2665}` filled / `\u{2661}` empty outline).
  - Hardcore mode: Danger Red `#C8372D` border, dark crimson panel tint, and `HARDCORE` label with 2 heart slots.
  - Invulnerability grace state: Cyan border highlight with `SHIELDED` readout during the 4s post-respawn window.
  - Strictly hidden in `Menu`, `Lobby`, `Descending`, and `Ending`; visible only during `Act1`–`Act3`.
- Built `GameplayHudGui.LifeLostBanner` and `OverlayFxGui.LifeLostPulse` (edge-to-edge `ScreenInsets.None`, untouched by `UIScale`):
  - Timed to play cleanly right as the `EchoCapture` transition veil clears (`+1.45s`), so the heart animation is never hidden behind the blackout veil:
    1. Lost heart pops big (`UIScale` `1.0 -> 1.56`) and flashes vivid red.
    2. Rapid horizontal/rotational shake with a 3-segment jagged fracture crack overlay down the center.
    3. Two clipped halves (`LeftHalf` / `RightHalf`) slide and rotate apart (`±16px, +10px, ±28°`) while fading out to reveal the hollow outline (`\u{2661}`).
    4. Simultaneous crimson screen-edge pulse (`OverlayFxGui.LifeLostPulse`), centered banner (`"SIGNAL INTEGRITY: 2 LEFT"`, `"LAST LIFE"`, or `"SIGNAL LOST"`), and `Heartbeat` + `HeavyThudOutside` audio via `AudioController`.
  - Full `ReduceFlashing` / `GuiService.ReducedMotionEnabled` compliance: skips shake, red edge flash, and flying split halves; smoothly fades the lost heart to its empty outline and fades the banner without bounce.
  - Wired `ClientBootstrap.lua` to close any open `ChallengeController` modal on `LifeLost`.

### Task D: Studio Test Hook
- Exposed `EntityService.SimulateCaptureForTest(victim)` (strictly gated by `RunService:IsStudio()`) calling the real `capturePlayer(victim)` path.
- Added `SimulateCapture`, `SetDifficulty`, `ReturnToLobby`, and expanded `GetState` fields (`lives`, `maxLives`, `invulnerable`, `difficulty`, `echoState`, `echoPos`, `echoChaseEnabled`) to `handleStudioTest` inside `if RunService:IsStudio() then ... end` in `Bootstrap.lua`.

---

## 2. Modified Files & Byte-Identical Mirror Parity

| Script Path | Studio Bytes | Disk `src\` Bytes | CRC32 | Parity |
|---|---:|---:|---|---|
| `src/ReplicatedStorage/RZ_Shared/Config.lua` | 16660 | 16660 | `0c710fb1` | MATCH |
| `src/ServerScriptService/RZ_Server/Bootstrap.lua` | 13471 | 13471 | `c0d4fd93` | MATCH |
| `src/ServerScriptService/RZ_Server/EntityService.lua` | 37468 | 37468 | `1af94c21` | MATCH |
| `src/ServerScriptService/RZ_Server/MatchService.lua` | 20579 | 20579 | `b52ad04f` | MATCH |
| `src/StarterPlayer/StarterPlayerScripts/RZ_Client/HudController.lua` | 47715 | 47715 | `a0a40b37` | MATCH |
| `src/StarterPlayer/StarterPlayerScripts/RZ_Client/ClientBootstrap.lua` | 8194 | 8194 | `8f4c42d7` | MATCH |
| `src/StarterPlayer/StarterPlayerScripts/RZ_Client/EchoClientController.lua` | 30929 | 30929 | `af73fa13` | MATCH |

---

## 3. Studio Playtest Results

All automated and visual checks were run in Studio Play mode (`start_stop_play`) with **0 script errors** in console output:

1. **Echo No-Chase Verification (`Config.EchoChaseEnabled = false`)**:
   - Teleported player 8 studs directly in front of The Echo with clear LOS and injected repeated 95 dB noise bursts for 4 seconds (Echo walked as close as `2.7` studs, inside `EchoCaptureRange = 4.2`).
   - Result: `states={Investigate=20}`, `chaseSeen=false`, `captureSeen=false`, `maxChaseInt=0.00`, `lives=3/3`, `alive=true`.
   - Client feedback check: `RZ_ChaseColorCorrection.Enabled=false`, `minVigEdgeTrans=1.00`, `dronePlaying=false`, `hbPlaying=false`.
2. **Solo Standard Mode (`3 -> 2 -> 1 -> 0 -> Defeat`)**:
   - Start Act 1: `diff=Standard`, `lives=3/3`, `LivesPanel.Visible=true`.
   - `SimulateCapture` #1: `ok=true reason=LIFE_LOST lives=2/3`. Immediate duplicate call rejected (`ok=false reason=ALREADY_CAPTURING`). At `1.95s`: respawned safely at Lift Arrival `(0.0, -296.5, -5.0)`, `invuln=true`, `echoState=LostTrack`.
   - `SimulateCapture` #2: `ok=true reason=LIFE_LOST lives=1/3 alive=true invuln=true`. Capture attempt during 4s respawn shield rejected (`ok=false reason=INVULNERABLE`). Invulnerability cleared cleanly after `4.0s`.
   - `SimulateCapture` #3: `ok=true reason=ELIMINATED lives=0 alive=false`. Final heart shattered cleanly, followed by `MatchState=Ending` (Defeat) at `2.90s`.
3. **Solo Hardcore Mode (`2 -> 1 -> 0 -> Defeat`)**:
   - Returned to Lobby (`state=Lobby`, hearts hidden, lives reset), switched `Difficulty="Hardcore"`, started Act 1: `diff=Hardcore`, `lives=2/2`, red Hardcore HUD styling confirmed visually.
   - `SimulateCapture` #1: `ok=true reason=LIFE_LOST lives=1/2 alive=true`; invulnerability blocked capture (`reason=INVULNERABLE`).
   - `SimulateCapture` #2: `ok=true reason=ELIMINATED lives=0 alive=false` -> `MatchState=Ending` (Defeat) at `2.90s`.
4. **Console Output**: **0 red script errors** (only the 6 pre-existing `ContentId: rbxassetid://203785492` engine messages from an unrelated world/avatar asset).

---

## 4. 5-Viewport Responsive Verification & Screenshots

All screenshots are archived under `D:\Resonanze Zero\docs\screenshots\lives\`:

| Viewport | Device Preset | `RZ_DeviceScale` | `LivesPanel` Bounds | Overlaps (Obj / Hints / BottomLeft) | Screenshot Path |
|---|---|---:|---|---|---|
| `1920x1080` | `hd_1080` | `1.12` | `(1585,98)-(1881,158)` | `false / false / false` | `docs/screenshots/lives/hud_lives_1920x1080.jpg` |
| `1366x768` | `average_windows` | `1.07` | `(1056,82)-(1338,140)` | `false / false / false` | `docs/screenshots/lives/hud_lives_1366x768.jpg` |
| `1280x720` | `hd_720` | `1.00` | `(990,74)-(1253,127)` | `false / false / false` | `docs/screenshots/lives/hud_lives_1280x720.jpg` |
| `1024x768` | `ipad_6th_generation` | `0.80` | `(792,53)-(1003,96)` | `false / false / false` | `docs/screenshots/lives/hud_lives_1024x768.jpg` |
| `844x390` | `iphone_14` (Landscape) | `0.56` | `(586,15)-(734,45)` | `false / false / false` | `docs/screenshots/lives/hud_lives_844x390.jpg` |
| `1280x720` | Hardcore HUD (`2/2`) | `1.00` | Hardcore tint + 2 hearts | `false / false / false` | `docs/screenshots/lives/hud_lives_hardcore.jpg` |
| `1280x720` | Mid-Anim (Crack + Pulse + Banner) | `1.00` | Pop/Shake/Crack + Red Edge + Banner | `false / false / false` | `docs/screenshots/lives/hud_lives_mid_anim_crack.jpg` |
| `1280x720` | Mid-Anim (Split Halves + Banner) | `1.00` | Two Halves Splitting + Rotating | `false / false / false` | `docs/screenshots/lives/hud_lives_mid_anim_split.jpg` |

---

## 5. Honest Caveats

- Playtests were verified in single-client Studio Play mode (covering Solo Standard, Solo Hardcore, Echo No-Chase, invulnerability & double-capture guards, 5-viewport layout bounds, and live animation frame captures). Multi-player co-op elimination into Spectate mode (when a teammate remains alive after 0 lives) is wired and code-reviewed, and should get a quick 2-client smoke test before final publish when `Config.EchoChaseEnabled` is flipped to `true`.

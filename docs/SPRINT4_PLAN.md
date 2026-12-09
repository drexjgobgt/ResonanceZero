# Resonance Zero - Sprint 4 Plan

## Gemini (Scripting, Objectives, Opening Lift Scene, Audio Wiring, Responsive UI)

### Concurrency & Ownership Guardrails
- Zero edits to world geometry (`Map`, `MapTemplate`, `Lobby`, `MenuScene` part positions/colors/materials) and zero edits to `ServerStorage.RZ_Templates.RZ_PH_Echo.RZ_Visual`.
- All new interactive props needed at runtime (Act 2 soundproof doors/panels, Act 3 blast doors, Map lift arrival doors fallback) are created dynamically inside `Workspace.Map.RZ_RuntimeInteractive` on match start so Claude's Edit-mode map/dressing work is never overwritten.
- `RZ_LiftFX` (`EmergencyLight_1..4`, `FloorIndicator`, `WallMonitor`, `Speaker`), `ReplicatedStorage.RZ_Shared.Props.RZ_PRP_NoiseLure_01`, and `ReplicatedStorage.RZ_Shared.AudioIds` are consumed dynamically with graceful fallbacks.
- Place is saved once at the very end.

---

### 1. Objective Redesign (Solo 1P + Co-op 2-6P, Server-Authoritative)

#### New Remotes (created centrally on server in `ReplicatedStorage.RZ_Remotes`)
| Remote | Type | Direction | Contract |
|---|---|---|---|
| `ObjectiveChallenge` | `RemoteEvent` | Server <-> Client | Client sends `{ action = "Start" | "Submit" | "Abort" | "TriggerBlastDoor", stationId, ... }`. Server validates rate limit, Alive, distance, attempt token, plausible solve time, tolerance, and pushes challenge state / results back. |
| `LiftSequence` | `RemoteEvent` | Server -> Client | Server drives synced opening lift timeline cues (`Phase`, `RadioLine`, `Floor`, `Blackout`, `Jolt`, `DoorOpen`, `End`). |
| `AudioCue` | `RemoteEvent` | Server -> Client | Server triggers key-based `AudioIds` cues (narrator stingers, Mimic whispers, blast door slam, soundproof door unlock, lure chirp, etc.) with automatic fallback to `Config.AudioAssets`. |
| `StudioTestHook` | `RemoteFunction` | Client -> Server | **Studio-only (`RunService:IsStudio()`)** test harness for MCP playtest automation (enter lobby, ready, trigger stations, throw lure, trigger blast door, verify server rejections). Never created in live servers. |

#### Act 1: "The Quiet Hum" (Frequency Tuning & Stealth Co-op)
- Interacting with any of the 3 Acoustic Dampeners requests a server-issued tuning challenge (`targetFreq` in `0.5..9.5 Hz`, `targetPhase` in `0..360 deg`, tolerance band, attempt window `22s` co-op / `28s` solo, attempt ID).
- Opens `TuningMinigameGui`: dual-channel analog oscilloscope (live player waveform overlaid against target cyan waveform + sweeping resonance needle), sliders/step buttons for Frequency + Phase, and a **LOCK FREQUENCY** button plus **PAUSE / ABORT** button.
- **Solo support**: HUD Noise/Tuner & Echo-proximity strip remains visible inside the tuning overlay; player can **ABORT** cleanly (small noise burst `+12 dB`) to hide or throw a lure; Solo starts with higher Noise Lure stock (`5` lures vs `3` per player in co-op) and replenishes `+1` lure per completed act.
- **Failure / Wrong Lock**: Server validates `|freq - targetFreq| <= tolFreq`, `angleDiff(phase, targetPhase) <= tolPhase`, elapsed `>= 0.8s` (anti-instant-cheat), and `<= window`. Wrong lock triggers a loud `TuneFailSpike` noise burst (`+68 dB`) at the dampener, drawing The Echo.
- **Success**: Plays `TuneLock`, stabilizes dampener (`damp_light` green / `StatusCore` cyan), advances count `0/3 -> 3/3`.

#### Act 2: "Acoustic Distortion" (Split-Team Signal Routing & Mimic Deception)
- South corridor collapses; West & East Bypass routes each contain a **Soundproof Seal Door** (blocks direct passage to the Relay Console on the opposite side until unlocked, or opens via opposite-side Signal Console).
- Each Bypass has:
  - **Pattern Panel A** (readable on the entry side of the soundproof bulkhead): displays a server-generated 4-tone frequency sequence (e.g. `LOW / MID / HIGH / ZERO` with Hz labels and audio tones).
  - **Routing Console B** (on the relay side / opposite room): accepts 4-tone sequence entry to unlock the Soundproof Seal & power the Bypass Relay.
- **Co-op (2-6P)**: Player A reads the live sequence at Panel A and relays it to Player B at Console B while The Mimic injects fake distorted whispers (`MimicWhisperHelp`) and occasional fake tone pings.
- **Solo (1P)**: Reading Panel A caches the 4-tone sequence on the player's HUD Tuner for `35s` (decay bar visible); player navigates the open bypass loop to Console B before decay expires. In Solo, The Mimic corrupts **1 tone** (marked `[GLITCH]` with red static flicker in the cached Tuner readout, while Panel A shows the clean tone + parity/checksum hint) so the player must identify/deduce the corrupted tone. Wrong entry triggers a noise spike (`+58 dB`) and rotates the sequence.

#### Act 3: "Zero Point" (Multi-Station Phase Reset & Tactical Escape)
- Core Seal Door opens; `240s` evacuation alarm (`CoreAlarmLoop`) begins.
- **3 Core Chamber Phase Consoles** (`Alpha`, `Beta`, `Gamma`):
  - **Co-op (2-6P)**: Each console runs a quick phase-alignment lock (`1` slider / sweeping needle lock). Once primed, a console holds alignment for `18s` (co-op) / `26s` (solo) with a visible countdown bar and pulsing cyan/amber beacon. All 3 consoles must be aligned simultaneously within the hold window to execute Phase Reset and open the Emergency Exit!
  - **Solo (1P)**: Hold window extended to `26s` per console (`Config.PhaseHoldWindowSolo`) so one operator can chain Alpha -> Beta -> Gamma under alarm pressure.
- **Tactical Blast Doors & Rescue Lures**:
  - 2 player-triggered **Tactical Blast Doors** (Core Corridor North entrance & Exit Tunnel threshold) with server-enforced cooldown (`20s`) and seal duration (`10s`). Slamming a blast door (`BlastDoorSlam`) physically seals the corridor (`CanCollide = true` + PathfindingModifier `BlockedDoor`) to temporarily trap The Echo behind it while escaping.
  - Emergency rescue lure supply crate in Core Chamber grants `+2` lures on Act 3 start so operators can pull The Echo away from the exit tunnel.

#### Noise Lure Upgrade (`NoiseService`)
- Server validates: `Alive == true`, not hidden, `LureStock > 0` (replicated via `LureStock` attribute: Solo starts `5`, Co-op starts `3`, `+1` on Act 2, `+2` on Act 3), cooldown (`Config.NoiseLureCooldown = 8.0s`), throw direction normalized + finite, landing validated via server raycast arc (`maxRange = 42` studs).
- Uses `ReplicatedStorage.RZ_Shared.Props.RZ_PRP_NoiseLure_01` (PrimaryPart `Handle`, attachment `Emitter` for light + `LureBeepLoop` sound) when present, falling back cleanly to a styled temporary beacon part.
- Attracts The Echo via `NoiseService.GetActiveLure()` for `Config.NoiseLureDuration` (`7.0s`).

---

### 2. Opening Scene: Playable 28-Second Lift Ride (No Loading Screen)
- Players stay in first-person inside `Workspace.Lobby.RZ_PH_ElevatorCab` with full movement, camera look, and flashlight control (`MovementController` + `FlashlightController` enabled during `Descending`).
- **00:00 - 00:08**: Lobby steel doors (`ElevatorDoorLeft/Right`) close (`LiftDoorClank`), overhead white `ElevatorLightPart` cuts out, `RZ_LiftFX.EmergencyLight_1..4` red PointLights fade in (fallback: red cab light), `LiftWinchLoop` starts, `FloorIndicator` SurfaceGui counts `B1 -> B2 -> B3 -> SUB-LEVEL ZERO`.
- **00:08 - 00:20**: Operator radio briefing plays from `RZ_LiftFX.Speaker` (`RadioBriefing`) with synchronized accessible subtitles in `RadioCaptionBar`. Final line breaks into `RadioStaticCut` + low hum; `WallMonitor` SurfaceGui switches from Sector 0 schematic map to a jittering `0.0 Hz` flatline waveform.
- **00:20 - 00:26**: Violent jolt (`LiftJolt` + light camera shake respecting `ReduceFlashing`/`ReducedMotionEnabled`), lift stops, lights go pitch black for `1.8s`. **During blackout**: server seamlessly teleports all participants from `Lobby.RZ_PH_ElevatorCab` to `Map.Architecture.LiftArrival.RZ_PH_MapElevatorCab` preserving relative cab offset and facing orientation; `MetalScrapeOutside` + `HeavyThudOutside` play outside the closed arrival doors; HUD Noise Meter flashes red briefly as a mechanic teaser.
- **00:26 - 00:30**: Map cab emergency lights restore, arrival doors grind open slowly with stutter (`LiftDoorCreak`) onto the dark foggy concrete corridor with a distant flickering yellow ceiling light. Minimal title `"RESONANCE ZERO // ACT I: THE QUIET HUM"` (`NarratorAct1` stinger) fades in, followed by `"Stabilize 3 Acoustic Dampeners (0/3)"`. Players walk straight out into `HubNorth`.

---

### 3. Audio Wiring & SoundGroups (`AudioIds` + `AudioController`)
- Add `Voice` and `Music` SoundGroups under `SoundService.RZ_Master` (alongside `Ambience`, `SFX`, `UI`) so radio/narrator dialogue, chase/alarm beds, and SFX stay cleanly balanced under the `0.80` loudness ceiling.
- Create `ReplicatedStorage.RZ_Shared.AudioResolver` (or helper inside `AudioController`) that checks `ReplicatedStorage.RZ_Shared.AudioIds[key]` first (any non-empty string, normalized to `rbxassetid://...`) and falls back seamlessly to `Config.AudioAssets` / `SoundService.RZ_Audio`.
- Wire all 23 `AudioIds` keys to their exact gameplay moments:
  - Lift: `LiftDoorClank`, `LiftWinchLoop`, `RadioBriefing`, `RadioStaticCut`, `LiftJolt`, `MetalScrapeOutside`, `HeavyThudOutside`, `LiftDoorCreak`
  - Echo: `EchoScreech` (chase start), `EchoBreathLoop` (3D loop on Echo), `EchoClicks` (stalking clicks), `EchoCaptureRoar` (capture scare)
  - Mimic: `MimicWhisperHelp` (Act 2 deception & apparition)
  - Objectives: `TuneLock`, `TuneFailSpike`, `LureBeepLoop`, `LureThrow`, `CoreAlarmLoop`, `BlastDoorSlam`, `SoundproofDoorUnlock`
  - Narrator: `NarratorAct1`, `NarratorAct2`, `NarratorAct3` (played on act title cards)

---

### 4. Collapsed UI Audit & Responsive Overhaul (Antislop DURING + `rbx-ui-responsive`)
- Audit all 6 existing `ScreenGui`s (`MainMenuGui`, `LobbyGui`, `GameplayHudGui`, `StoreGui`, `EndScreenGui`, `OverlayFxGui`) plus the new `ChallengeGui` across 5 viewports via Device Simulator: `1920x1080`, `1366x768`, `1280x720`, `1024x768` (tablet), and `844x390` (phone landscape).
- Capture BEFORE screenshots, fix every issue, and capture AFTER screenshots:
  - **Responsive Device `UIScale` (`UiScaleController`)**: One clamped `UIScale` per interactive ScreenGui (computed from viewport height vs 1080p baseline, floored so text >= 12px and tap targets >= 44px on `844x390`). Set `ScreenInsets = DeviceSafeInsets` on interactive GUIs so notched iPhones never obscure left/right HUD controls.
  - **MainMenuGui**: Replace chaotic zig-zag offsets/alternating tilts on the 6 torn-tape buttons with intentional, aligned left-anchored stack (uniform subtle `-1.5°` slant, clean `UIListLayout` spacing, `AutomaticSize` / responsive scaling so all 6 buttons + `MenuHint` fit comfortably on `844x390` without overflowing; fix `FreqText` `TextSize=8` bug!).
  - **Settings / Squad / Manual / Archive Modals**: Convert `SettingsModal.RightRows` and `SquadModal.Body` into `ScrollingFrame`s with `AutomaticCanvasSize = Y` and `UISizeConstraint` so nothing clips on `844x390`.
  - **LobbyGui**: Prevent `SlotsPanel` + `LobbyTopBar` + `GameplayHudGui.BottomLeftHud` collision on small viewports (hide `BottomLeftHud` in Lobby OR compact `SlotsPanel` with `ScrollingFrame` and wrap `LobbyTopBar` cleanly).
  - **GameplayHudGui**: Scale `BottomLeftHud`, `ObjectivePanel`, `ControlHintsPanel`, `SpectatorPanel`, and `RadioCaptionBar` (`AutomaticSize = Y`) cleanly so zero overlaps occur on `844x390` landscape; add Lure stock counter + Act 2 cached pattern strip + Act 3 blast door indicator.
  - **StoreGui & EndScreenGui**: Fix `TopBar` overlap (`Header` / `TokenBadge` / `Btn_Close`) using `UIListLayout` / flexible widths; make `EndCard` scrollable/layout-driven with `UIListLayout` so `Btn_ReturnLobby` never collides with `EndStats`.
  - **Antislop R-02..R-39**: Zero em dashes, contrast >= 4.5:1, tap targets >= 44px, Escape/Backspace/ButtonB close modals, `ReduceFlashing` honored everywhere.

---

### 5. End-to-End Playtest Verification
- Run full solo match in Studio Play mode via MCP + Studio-only test hooks:
  1. MainMenu -> EnterLobby -> Ready -> 28s Lift Scene (doors close, red lights, floor count, radio briefing + subtitles, jolt, blackout teleport, doors open, Act 1 card).
  2. Act 1: Trigger Dampener #1 with deliberate wrong lock (verify noise spike + Echo reaction), then solve all 3 Dampeners -> Act 2 transition.
  3. Throw Noise Lure -> verify stock decrement, raycast landing, chirp, Echo pull.
  4. Act 2: Read Panel A (verify cached Tuner pattern + 1 glitched tone in solo), submit sequence at Console B for both bypasses -> unlock Soundproof Doors + Relays -> Act 3 transition.
  5. Act 3: Trigger Tactical Blast Door (verify seal + cooldown), chain-align all 3 Phase Panels within solo hold window -> unlock Emergency Exit -> reach Exit Airlock -> Victory / EndScreen.
- Confirm 0 red console errors, mirror every script to `src\` with CRC32 verification, write `docs/BUILD_REPORT_SPRINT4.md`, and save the place once.

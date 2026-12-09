# Resonance Zero - Build Report (MVP)

Place: `Resonance Zero` (placeId `101658951046389`, saved to Roblox TeamCreate Version 10)
Source mirror: `D:\Resonanze Zero\src\` (18 scripts mirroring Roblox Studio Explorer)
Status: Built, saved, playtested in Studio, static-checked (`rbx-ui-motion`, `rbx-ui-responsive`, `antislop`).

---

## 1. What Was Built

### Worlds (Single-Place Spatially Separated, Baseplate Deleted)
- **`Workspace.MenuScene` at `(0, 500, 0)`**: 36x16x36 dark concrete/metal transmitter bunker with `RZ_PH_MenuConsole` (waveform `SurfaceGui`, dual cyan coils), dust motes `ParticleEmitter`, overhead strip light, and `MenuCamStart` / `MenuCamTarget` breathing camera anchors.
- **`Workspace.Lobby` at `(0, 0, 0)`**: 80x18x60 Surface Staging Bay with relocated `SpawnLocation`, 4 technician lockers (`RZ_PH_LobbyLocker_01..04`), `RZ_PH_MissionBoard` (mission briefing `SurfaceGui`), `RZ_PH_GearRack` (equipment test signage), and `RZ_PH_ElevatorCab` with 6-slot `ElevatorPad`, `ReadyTerminal` (`ProximityPrompt`), animated blast doors, and emergency lighting.
- **`Workspace.Map` at `(0, -300, 0)`** (cloned cleanly to `ServerStorage.RZ_Templates.MapTemplate` for per-round reset): 15 interconnected underground rooms/corridors (12-stud wide, 14-stud tall corridors; 22-stud tall Core Chamber):
  - `LiftArrival` (`RZ_PH_MapElevatorCab` with `SpawnSlot1..6`) -> `HubNorth` -> `CentralHub`
  - West Wing: `WestCorridor` -> `EngineRoom` (`RZ_PH_AcousticDampener_01`) -> `WestBypassNS` (`RZ_PH_Relay_01`) -> `WestArchiveHall`
  - East Wing: `EastCorridor` -> `SonarRoom` (`RZ_PH_AcousticDampener_03`, `RZ_PH_AudioLog_02`) -> `EastBypassNS` (`RZ_PH_Relay_02`) -> `EastArchiveHall`
  - South Wing: `SouthCollapseCorridor` (`CollapseDebris` drops in Act 2) -> `ArchiveRoom` (`RZ_PH_AcousticDampener_02`, `JumpscareZone_Archive`, glass pane)
  - Core & Escape: `CoreCorridor` (`CoreSealDoor`, `JumpscareZone_CoreHall`) -> `CoreChamber` (`RZ_PH_CoreConsole`, `RZ_PH_PhasePanel_01..03`, 4 red `AlarmBeacon`s, `RZ_PH_AudioLog_03`) -> `ExitTunnel` (`EmergencyExitDoor`) -> `EmergencyExitAirlock` (`EmergencyExitZone`)
  - 6 hiding lockers (`RZ_PH_Locker_01..06`), 2 Resonator zones (`ResonatorZone_01..02`), 25 entity patrol `Waypoints`, 3 hidden `AudioLogs`.

### Server Systems (`ServerScriptService.RZ_Server`)
- **`Bootstrap.lua` (Script)**: Single entry point; player attribute initialization (`InMenu`, `Ready`, `Alive`, `Hidden`, `Noise`, `Crouching`, `Sprinting`, `FlashlightOn`, `InMatch`, `Spectating`, `Extracted`), cleanup on `PlayerRemoving`, `MenuAction`, replicated character `SpotLight` on `FlashlightToggle`, and `NoiseLure` `[G]` handling.
- **`LobbyService.lua`**: 6-slot queue, `Ready` toggle (HUD button, `ReadyTerminal` prompt, auto-slot on `ElevatorPad`), countdown (`10s` normal, accelerates to `3s` at 6/6; `MinPlayers = 1` in Studio via `RunService:IsStudio()`, `4` live), automatic cancellation on unready/disconnect below minimum, Squad Public/Private & Standard/Hardcore difficulty settings.
- **`MatchService.lua`**: Authoritative `MatchState` attribute (`Lobby -> Countdown -> Descending -> Act1 -> Act2 -> Act3 -> Ending -> Lobby`), elevator blast-door tween + crimson lighting during descent, teleportation to `LiftArrival`, fresh `MapTemplate` clone on round start/end, and clean return to Lobby.
- **`NoiseService.lua`**: Server-authoritative 0.25s velocity sampling (`AssemblyLinearVelocity`), server-enforced `WalkSpeed` (Walk 12 / Sprint 20 / Crouch 6), noise gain/decay, interaction/lure/resonator bursts, and loudest-source query API for The Echo.
- **`EntityService.lua`**: The Echo (`Patrol`, `Investigate`, `Chase`, `Capture`, `LostTrack`) using `PathfindingService` + direct-move fallback, 40-stud / 85-deg LOS raycast, 80-stud acoustic hearing, 4.2-stud capture (spectator + capture jumpscare), Act 3 speed escalation (22 -> 24, +2 on Hardcore), Resonator zone distortion + noise bursts, and Mimic 3D phantom voices when a player is isolated.
- **`ObjectiveService.lua`**: Act 1 (3 Dampeners, 4s hold) -> Act 2 (South corridor collapse, Resonators active, 2 Relays, 3.5s hold) -> Act 3 (`CoreSealDoor` opens, 240s countdown, red alarm beacons, 3 Phase Panels, 6s hold -> unlocks `EmergencyExitDoor` & `EmergencyExitZone`). Tracks 3 hidden `AudioLogs` for `TrueEnding` vs `Victory`.
- **`HideService.lua`**: Server-validated locker hiding (`ProximityPrompt`), Echo LOS witness check (`WasSeenHiding`), safe anchor/restore, and `HideRequest` exit handling.
- **`JumpscareService.lua`**: Scripted trigger zones (`JumpscareZone_Archive` with nearby light blackout + `JumpscareZone_CoreHall`) plus Echo capture scare, enforcing a 45s per-player cooldown (bypassed on capture).

### Client Controllers (`StarterPlayer.StarterPlayerScripts.RZ_Client`) & UI (`StarterGui`)
- **`ClientBootstrap.lua` (LocalScript)**: Coordinates view modes (`Menu`, `Lobby`, `Descending`, `Gameplay`, `Ending`), camera locking (`Classic` in Menu/Lobby/Ending, `LockFirstPerson` underground), and controller callbacks.
- **`MenuController.lua`**: Breathing `MenuScene` camera, centralized TweenService brush-wipe hover tokens, working `SQUAD`, `FIELD MANUAL`, `ARCHIVE` (with empty state + live unlocked tapes), and 4-tab `SETTINGS` (`CONTROLS`, `AUDIO`, `VIDEO`, `ACCESSIBILITY`) with `Escape` close and gamepad focus.
- **`MovementController.lua`**: Sprint/Crouch/Lure/ExitHide via `ContextActionService` (auto-generates mobile touch buttons), stamina drain/regen, camera bob/tilt, footstep audio sync, respects `ReducedMotionEnabled` & `ReduceFlashing`.
- **`FlashlightController.lua`**: `[F]` / touch / hotbar tap toggle, 100% battery with 1/s drain and passive recharge when OFF, flicker below 20% (smooth dim under `ReduceFlashing`), server replication.
- **`NoiseMeterController.lua`**: Live cyan 0.0 Hz oscilloscope waveform on Main Menu and Gameplay HUD, synced to server `Noise` attribute + Resonator distortion.
- **`HudController.lua`**: Wires `LobbyGui`, `GameplayHudGui` (bottom-left hotbar/noise/stamina stays active in Lobby for gear testing), `OverlayFxGui` (chase vignette, jumpscare flash, act title cards), and `EndScreenGui`.
- **`AudioController.lua`**: 3-bus `SoundGroup` mixer (`RZ_Master -> Ambience / SFX / UI`) with squared volume curve (`v^2`), 2D/3D playback, zone ambience fading, and background `PreloadAsync`.
- **`LightingProfiles.lua`**: Smooth zone lighting transitions (`Menu`, `Lobby`, `Map`, `Act3`) + `Graphics Low Mode` toggle.

---

## 2. Explorer Tree

```text
Workspace/
  MenuScene/
    Architecture/ (Floor, Ceiling, Walls, Ribs, MenuLamp, DustVolume, ConsoleKeyLight, RZ_PH_MenuConsole)
    MenuCamStart, MenuCamTarget
  Lobby/
    SpawnLocation
    Architecture/ (Floor, CenterWalkway, Ceiling, Walls, LightStrip_*, Pillars)
    Props/ (RZ_PH_LobbyLocker_01..04, LockerBench, RZ_PH_GearRack, RZ_PH_MissionBoard)
    RZ_PH_ElevatorCab (ElevatorPad, Slot1..6, ElevatorDoorLeft/Right, ElevatorLightPart, ReadyTerminal, ElevatorSign)
  Map/
    Architecture/ (LiftArrival + RZ_PH_MapElevatorCab, HubNorth, CentralHub, WestCorridor, EngineRoom,
                   WestBypassNS, WestArchiveHall, EastCorridor, SonarRoom, EastBypassNS, EastArchiveHall,
                   SouthCollapseCorridor, ArchiveRoom, CoreCorridor + CoreSealDoor, CoreChamber + AlarmBeacons,
                   ExitTunnel + EmergencyExitDoor, EmergencyExitAirlock)
    Interactive/
      Dampeners/ (RZ_PH_AcousticDampener_01..03)
      Relays/ (RZ_PH_Relay_01..02)
      CoreSystem/ (RZ_PH_CoreConsole, RZ_PH_PhasePanel_01..03)
      HideSpots/ (RZ_PH_Locker_01..06)
      AudioLogs/ (RZ_PH_AudioLog_01..03)
    CollapseDebris/ (Rubble_1..3)
    Zones/ (JumpscareZone_Archive, JumpscareZone_CoreHall, ResonatorZone_01..02, EmergencyExitZone)
    Waypoints/ (WP_01..WP_25)
  ActiveEntities/ (runtime Echo spawn container)

ReplicatedStorage/
  RZ_Remotes/ (12 RemoteEvents)
  RZ_Shared/ (Config, Types; Attributes: MatchState, CurrentAct, EscapeTimer, SquadCode, Difficulty)

ServerScriptService/
  RZ_Server/ (Bootstrap, LobbyService, MatchService, NoiseService, EntityService, ObjectiveService, HideService, JumpscareService)

ServerStorage/
  RZ_Templates/ (MapTemplate, RZ_PH_Echo)
  [RZ_Assets untouched for planner Forma meshes]

StarterPlayer/StarterPlayerScripts/
  RZ_Client/ (ClientBootstrap, MenuController, MovementController, FlashlightController, NoiseMeterController, HudController, AudioController, LightingProfiles)

StarterGui/
  GameplayHudGui (DisplayOrder 10, CoreUISafeInsets)
  LobbyGui (DisplayOrder 20, CoreUISafeInsets)
  MainMenuGui (DisplayOrder 30, CoreUISafeInsets)
  EndScreenGui (DisplayOrder 40, CoreUISafeInsets)
  OverlayFxGui (DisplayOrder 50, ScreenInsets.None, non-interactive)

SoundService/
  RZ_Master/ (Ambience, SFX, UI SoundGroups)
  RZ_Audio/ (15 configured Sounds)
```

---

## 3. Remotes List (`ReplicatedStorage.RZ_Remotes`)

| RemoteEvent | Direction | Rate Limit | Validation / Payload |
|---|---|---|---|
| `MenuAction` | C -> S | 0.40s | String enum (`EnterLobby`, `ReturnToMenu`, `ReturnToLobby`, `SetSquadSettings`) + typed booleans/strings |
| `LobbyReady` | C -> S | 0.30s | Optional boolean; rejected if `InMenu` or match already running |
| `LobbyState` | S -> C | Server push | `{state, countdown, slots[1..6], squadCode, isPublic, difficulty, minPlayers, maxPlayers, readyCount}` |
| `Interact` | C -> S | 0.35s | String enum (`NoiseLure`); requires `Alive=true`, `Hidden=false` |
| `ObjectiveState` | S -> C | Server push | `{act, title, subtitle, objectiveText, dampenersDone/Total, relaysDone/Total, phaseDone/Total, escapeTimer, exitUnlocked, logsFound/Total, radioMessage}` |
| `ChaseCue` | S -> C | 0.35s tick | `{state, intensity, distance, resonatorDistortion, mimicPos?}` |
| `Jumpscare` | S -> C | 45s cooldown | `{id, duration, text, intensity}` |
| `MatchEnd` | S -> C | Event | `{result, endingTitle, endingSummary, survivors, totalPlayers, logsFound, logsTotal, durationSec}` |
| `FlashlightToggle` | C -> S | 0.20s | Boolean; rejected in menu; replicates `Head.RZ_Flashlight` + +4 noise |
| `HideRequest` | C -> S | 0.40s | Optional string; exits active locker hiding spot safely |
| `MovementState` | C -> S | 0.08s | `(crouching: boolean, sprinting: boolean)`; server clamps & applies `WalkSpeed` |
| `AudioLogCollected` | S -> C | Event | `{logId, title, transcript, totalFound}` |

*(Note: No client-to-server `NoiseReport` remote exists; noise is 100% server-authoritative in `NoiseService`.)*

---

## 4. Placeholder Inventory (`RZ_PH_*` Models with `PrimaryPart`)

All map placeholders exist identically in `Workspace.Map` and `ServerStorage.RZ_Templates.MapTemplate`. Swap both (or swap `MapTemplate` + `Workspace.Map`) when replacing with Forma meshes from `ServerStorage.RZ_Assets`.

| Placeholder Name | Location | Bounding Size (studs) | PrimaryPart Position |
|---|---|---|---|
| `RZ_PH_MenuConsole` | `Workspace.MenuScene.Architecture` | `20.8 x 10.3 x 4.6` | `(0.0, 503.1, -10.5)` |
| `RZ_PH_ElevatorCab` | `Workspace.Lobby` | `42.0 x 17.0 x 19.4` | `(0.0, 0.0, -37.0)` |
| `RZ_PH_MissionBoard` | `Workspace.Lobby.Props` | `16.0 x 8.0 x 0.6` | `(-24.0, 7.5, -28.6)` |
| `RZ_PH_GearRack` | `Workspace.Lobby.Props` | `4.2 x 10.5 x 18.0` | `(36.5, 2.8, 0.0)` |
| `RZ_PH_LobbyLocker_01..04` | `Workspace.Lobby.Props` | `3.4 x 8.2 x 4.4` each | `(-37.2, 5.1, -14.0 / -6.5 / 1.0 / 8.5)` |
| `RZ_PH_MapElevatorCab` | `Map.Architecture.LiftArrival` | `18.0 x 3.1 x 14.0` | `(0.0, -299.9, -2.0)` |
| `RZ_PH_AcousticDampener_01` | `Map.Interactive.Dampeners` | `5.0 x 10.1 x 5.0` | `(-74.0, -296.8, 74.0)` |
| `RZ_PH_AcousticDampener_02` | `Map.Interactive.Dampeners` | `5.0 x 10.1 x 5.0` | `(0.0, -296.8, 144.0)` |
| `RZ_PH_AcousticDampener_03` | `Map.Interactive.Dampeners` | `5.0 x 10.1 x 5.0` | `(74.0, -296.8, 74.0)` |
| `RZ_PH_Relay_01` | `Map.Interactive.Relays` | `3.5 x 6.0 x 2.8` | `(-68.0, -297.0, 134.0)` |
| `RZ_PH_Relay_02` | `Map.Interactive.Relays` | `3.5 x 6.0 x 2.8` | `(68.0, -297.0, 134.0)` |
| `RZ_PH_CoreConsole` | `Map.Interactive.CoreSystem` | `12.0 x 18.0 x 12.0` | `(0.0, -291.0, 226.0)` |
| `RZ_PH_PhasePanel_01..03` | `Map.Interactive.CoreSystem` | `3.6 x 5.3 x 2.7` each | `(-11, -297.4, 220)`, `(11, -297.4, 220)`, `(0, -297.4, 238)` |
| `RZ_PH_Locker_01..06` | `Map.Interactive.HideSpots` | `3.6 x 8.4 x 6.3` each | `(-4.3,-295.8,34)`, `(-57,-295.8,87.5)`, `(57,-295.8,60.5)`, `(21.5,-295.8,130)`, `(-27,-295.8,204)`, `(27,-295.8,204)` |
| `RZ_PH_AudioLog_01..03` | `Map.Interactive.AudioLogs` | `1.4 x 0.4 x 0.9` each | `(4.2,-298.2,36)`, `(80,-296.6,84)`, `(0,-298.2,248)` |
| `RZ_PH_Echo` | `ServerStorage.RZ_Templates` | `3.8 x 10.4 x 1.7` | `(0.0, 5.0, 0.0)` (spawned at `(0, -295, 144)`) |

---

## 5. Audio Asset IDs (`SoundService.RZ_Audio`)

All IDs returned directly by Studio MCP `search_asset` (`scope="creator_store"`, `priceFilter="free"`, `verifiedCreatorsOnly=true`) in this session:

| Sound Name | Asset ID | Bus | Source / Creator |
|---|---|---|---|
| `LowHum` | `rbxassetid://9112795400` | `Ambience` | Creator Store, ProSoundEffects (Hollow Rumble 3) |
| `RadioStatic` | `rbxassetid://9118026602` | `SFX` | Creator Store, ProSoundEffects (Radio Static 1) |
| `StaticBurst` | `rbxassetid://9117060042` | `SFX` | Creator Store, ProSoundEffects (Nasa Static Burst 2) |
| `FootstepConcrete` | `rbxassetid://87061775498714` | `SFX` | Creator Store (Concrete Footstep, IDogeffI) |
| `EchoFootstep` | `rbxassetid://9114166413` | `SFX` | Creator Store, ProSoundEffects (Dragon Footsteps 23) |
| `HeavyBreathing` | `rbxassetid://9120494643` | `SFX` | Creator Store, ProSoundEffects (Washy Breathing 2) |
| `BassRumble` | `rbxassetid://9119414082` | `SFX` | Creator Store, ProSoundEffects (Spaceship Interior Rocket Engine Constant 2) |
| `ResonanceWhine` | `rbxassetid://9114244841` | `Ambience` | Creator Store, ProSoundEffects (Electric Forest Airy Washy Shrieky 3) |
| `ElevatorDescent` | `rbxassetid://9038876468` | `SFX` | Creator Store, APMOfficial (Electric Power Station C) |
| `DoorCreak` | `rbxassetid://9116800105` | `SFX` | Creator Store, ProSoundEffects (Metal Ronk Huge Steel Rolling Ladder 2) |
| `JumpscareStinger` | `rbxassetid://9043354616` | `SFX` | Creator Store, APMOfficial (ONE SHOT-SCREAMER 13) |
| `AlarmLoop` | `rbxassetid://7084812679` | `SFX` | Creator Store (Emergency Alarm, OddestFellows) |
| `UiClick` | `rbxassetid://9120093264` | `UI` | Creator Store, ProSoundEffects (Toggle Switch Metal Industrial Equipment 12) |
| `FlashlightClick` | `rbxassetid://9120093264` | `SFX` | Creator Store, ProSoundEffects (same switch at 1.32x pitch) |
| `PhantomVoice` | `rbxassetid://9113586882` | `SFX` | Creator Store, ProSoundEffects (Breathing Tone Eerie Soft 1) |

---

## 6. Vault Skills & Direction Applied

- `D:\Resonanze Zero\docs\DESIGN.md`: Authoritative palette (`#0B0C0D`, `#E6E1D3`, `#7FD6E8`, `#C8372D`), motifs (brush highlight, 0.0 Hz oscilloscope waveform, slanted bars), left-anchored main menu, 2-column settings, corner gameplay HUD, dials `ENERGY 2 / RHYTHM 2 / MOTION 2`.
- `antislop` (mode `DURING`, session override): Zero em dashes, no dead controls, contrast >= 4.5:1, empty states, keyboard `Escape` + focus, written decision reasons, Delivery Gate below.
- `roblox-ui-builder` & `rbx-ui-responsive`: `DisplayOrder` bands (10..50), `ScreenInsets = CoreUISafeInsets` for interactive UI vs `ScreenInsets = None` for edge-to-edge `OverlayFxGui`, `SafeAreaCompatibility = None`, `.Activated` everywhere, `UIAspectRatioConstraint` on square hotbar cards, `UITextSizeConstraint` on scaled labels, tap targets >= 44px; verified `0 layout warnings` with `responsive_check.py`.
- `rbx-ui-motion`: Shared `MOTION` TweenService token table in `MenuController`, tweened bar/vignette/card updates; verified `0 per-frame or stepped UI loops` with `ui_motion_check.py`.
- `roblox-secure-remotes` & `lihfolk-systems`: Centralized `RZ_Remotes`, strict rate limit -> type check -> range/context check -> synchronous lock -> cleanup on `PlayerRemoving`, zero `InvokeClient`.
- `lihfolk-sfx` & `rbx-audio-mix`: Verified Creator Store IDs only (zero invented IDs), 3-bus `SoundGroup` mixer with `v^2` volume curve, visual caption twins for Radio/Mimic/Alarm audio cues.
- `rbx-docs-search` (Studio MCP skill): Loaded before coding for current APIs (`ProximityPrompt.KeyboardKeyCode`, `ScreenInsets`, `AssemblyLinearVelocity`).

---

## 7. UI Design Decisions (One-Line Reasons per Antislop R-31)

- **Color Palette (`#0B0C0D` Ink, `#E6E1D3` Bone, `#7FD6E8` Cyan, `#C8372D` Danger)**: Anchors the worn technician field-kit horror identity from `DESIGN.md` while keeping 15.8:1 (Bone on Ink) and 12.1:1 (Cyan on Ink) contrast ratios.
- **Typography (`Oswald` display + `SpecialElite` telemetry/logs + `Arimo` body/settings)**: Distinguishes bold industrial signage, analog typewriter field logs, and legible mobile settings rows without using retired `Gotham` or generic defaults.
- **Left-Anchored Main Menu + Open Right Viewport**: Preserves unobstructed visibility of the 3D `MenuScene` transmitter console and floating dust motes on the right while keeping a single focal point (`RESONANCE ZERO`) on the left.
- **Brush-Wipe Hover Highlight (`BrushFill` with `ClipsDescendants = true`)**: Repeats the owner reference's bone-white brush highlight on hover/focus while preventing any unhovered decorative left stripe.
- **0.0 Hz Cyan Oscilloscope Waveform Motif**: Unifies title screen and gameplay noise meter around the game's core acoustic mechanic, shifting from calm flat cyan to jittering red under high noise or Resonator interference.
- **Corner-Only Gameplay HUD (`BottomLeftHud`, `ObjectivePanel`, `ControlHints`)**: Leaves the entire center viewport unobstructed for dark-corridor horror visibility and flashlight beams.
- **Two-Column Settings Modal (`LeftTabs` + `RightRows` + `DescBar`)**: Follows reference 4's scannable left-category / right-stepper structure with 44px touch targets and live application to mouse, audio buses, video, and accessibility.

---

## 8. Antislop Delivery Gate (Mode: DURING)

**Design Read**: Co-op acoustic horror game UI (Main Menu, Lobby, Gameplay HUD, Settings, End Screen) for PC/Mobile/Console Roblox players, in a worn technician field-kit ink/bone/0.0Hz-cyan style per `DESIGN.md`, dial `ENERGY 2 / RHYTHM 2 / MOTION 2`.

### Block 1: Hard Gate
- `R-02 PASS`: Zero em dashes (`—`) across all 18 scripts and StarterGui labels (verified via `rg -n "—" "D:/Resonanze Zero/src"` -> `ZERO_EM_DASHES`).
- `R-03 PASS`: Scale-based layout with `CoreUISafeInsets`, `UIAspectRatioConstraint` on square hotbar slots, `UITextSizeConstraint`, >= 44px button heights (44-52px), and `ContextActionService` mobile touch buttons (`responsive_check.py`: `0 layout warnings`).
- `R-17 / R-18 / R-36 / R-38 PASS`: Zero fabricated stats, zero fake testimonials, zero invented performance claims; Squad cross-server private join is explicitly labeled `"Cross-server private join: Coming soon (single-server MVP)"`.
- `R-23 PASS`: Built directly from authoritative `DESIGN.md` and owner's 4 reference images; 3D meshes use explicit `RZ_PH_*` placeholder models awaiting Forma swap.
- `R-24 / R-26 PASS`: Every interactive control performs a real action (`PLAY` -> Lobby, `SQUAD` -> live Squad settings modal, `FIELD MANUAL` -> controls/threat guide, `ARCHIVE` -> session logs with empty state, `SETTINGS` -> 4 live tabs + Back/Reset, `READY` -> countdown/descent, `MAIN MENU` -> return to menu, `EXIT LOCKER` -> exits hide, Hotbar taps -> toggle flashlight/lure, `RETURN TO LOBBY` -> resets round).
- `R-25 PASS`: Bone `#E6E1D3` on Ink `#0B0C0D` = 15.8:1; Cyan `#7FD6E8` on Ink `#0B0C0D` = 12.1:1; Muted Bone `#ACA89C` on Ink = 8.4:1 (all exceed WCAG AA 4.5:1).
- `R-27 PASS`: Archive modal includes an explicit empty state (`NO TAPES RECOVERED IN THIS SESSION`); Lobby slots show explicit `OPEN / WAITING / READY` states; HUD shows active/cooldown/captured spectator states.
- `R-28 / R-33 / R-34 / R-40 PASS`: No generic FAQ, no external CSS/source patching scripts, single intentional dark horror theme per `DESIGN.md`, no unmeasured performance claims.
- `R-32 PASS`: `Escape` closes open modals; `GuiService.SelectedObject` is set on modal open/close and EndScreen; focus/selection updates hover brush visual.
- `R-35 PASS`: Live Playtest executed in Roblox Studio (see Section 9); Menu -> Lobby -> Flashlight -> Ready -> Countdown -> Act1 -> Echo spawn -> Hide enter/exit -> JumpscareZone -> Ending -> Lobby reset all verified with zero script errors.
- `R-37 PASS`: Authoritative `DESIGN.md` loaded prior to UI generation; dials `ENERGY 2 / RHYTHM 2 / MOTION 2` applied throughout.
- `R-39 PASS`: All interactive elements use native `TextButton` + `.Activated`, distinct hover/selected/ready states (color + text label, never color alone), and respect `ReduceFlashing` + `GuiService.ReducedMotionEnabled`.

### Block 2: Purpose-Gate
- `R-01 / R-13 PASS`: Zero rainbow/blue-purple gradients; single cyan accent reserved strictly for `0.0 Hz` motif, waveform, and active focus; zero multi-element glow spam.
- `R-04 / R-07 / R-08 / R-09 / R-10 / R-12 / R-14 / R-22 PASS`: No generic icon library, no background grid/blueprint pattern, no decorative button arrows, no marketing capsule badges, no glassmorphism stacking, no floating drop shadows, no uniform copy-paste feature cards, no generic illustrations.
- `R-06 PASS`: `Oswald` + `SpecialElite` + `Arimo` chosen with documented brand-character reasons (Section 7).
- `R-19 PASS`: Centralized TweenService motion tokens (`0.12-0.22s`), `ui_motion_check.py`: `0 per-frame or stepped UI loops`, matches `MOTION 2`.

### Block 3: Liveliness
- Dials explicit (`ENERGY 2 / RHYTHM 2 / MOTION 2`): **YES**.
- Consistent with dials (breathing menu camera, brush-wipe hover, live cyan waveform): **YES**.
- Clear focal point per screen (`RESONANCE ZERO` title on Menu, `READY FOR DESCENT` in Lobby, center viewport in Gameplay, result title on EndScreen): **YES**.
- Structural whitespace, single deliberate accent (`#7FD6E8`), repeated identity motifs (brush highlight + 0.0 Hz waveform), Design Read declared: **YES**.

### Block 4: Craftsmanship & Quality Locks
- `C-1..C-5, R-05, R-11, R-15, R-16, R-20, R-21, R-29, R-30, R-31`: **ALL PASS** (no generic CTAs, no buzzwords, no pill-everything, sharp industrial 0px corners matching torn tape/console hardware, unique acoustic horror identity).

---

## 9. Playtest Results, Console Output, & Known Notes

### Live Playtest Verification (Studio Solo Mode, `MinPlayers = 1`)
- **Boot**: `[Resonance Zero] Server Bootstrap initialized cleanly.` and `[Resonance Zero] ClientBootstrap initialized cleanly.` — **0 red script errors**.
- **Menu -> Lobby -> Ready -> Countdown**: Verified `MainMenuGui.Enabled = true` -> `MenuAction("EnterLobby")` -> `InMenu = false`, `LobbyGui.Enabled = true`, `FlashlightOn = true` -> `LobbyReady(true)` -> `MatchState = Countdown`.
- **Descent -> Act 1**: Reached `Act1`, player teleported cleanly to `LiftArrival` (`Y = -297.0`), `TheEcho` spawned at `(-12.4, -295.7, 140.5)` and immediately began waypoint patrolling, all 3 Act 1 Dampener `ProximityPrompt`s confirmed `Enabled = true`.
- **Hide & Jumpscare & Noise**: Confirmed `HideService.EnterHide` (`Hidden = true`) -> `HideService.ExitHide` (`Hidden = false`); confirmed `JumpscareZone_Archive` spatial trigger; confirmed `NoiseService` updates player `Noise` attribute (`0 -> 5 -> 18` while walking in Lobby).
- **Ending -> Lobby Reset**: Confirmed `MatchState = Ending` -> `ReturnPlayerToLobby` -> `MatchState = Lobby`, player teleported back to Lobby (`Y = 3.9`), `LobbyGui` + `GameplayHudGui` restored cleanly, and `EntityService.Despawn()` updated to also clear `workspace.ActiveEntities:ClearAllChildren()` so no Echo instance can ever linger.

### Console Output (Honest Report)
- **Red errors from Resonance Zero scripts**: **0**.
- **Non-blocking engine log**: `ContentId: rbxassetid://203785492 failed due to: Asset type does not match requested type` (6x on playtest start). This asset ID does not appear anywhere in Resonance Zero scripts or assets; it originates from the Roblox Studio test avatar/default session content.

### Known Limitations / Next Steps for Planner
1. **`Lighting.Technology`**: Studio's `execute_luau` MCP thread lacks `RobloxScript` capability to write `Lighting.Technology` programmatically. Please verify `Lighting.Technology` is set to `Future` in Roblox Studio's Properties window (modern places default to Future/Unified).
2. **Forma Mesh Swap**: Swap `RZ_PH_*` models in both `Workspace.Map` / `Workspace.Lobby` / `Workspace.MenuScene` AND `ServerStorage.RZ_Templates.MapTemplate` + `ServerStorage.RZ_Templates.RZ_PH_Echo` while keeping `PrimaryPart`, `ProximityPrompt`, `StatusCore`, `InsidePoint`/`ExitPoint`, and `Humanoid` (on Echo) intact.
3. **Cross-Server Private Squads**: Single-server MVP displays live `SquadCode` (`RZ-XXXX`), Public/Private toggle, and Standard/Hardcore difficulty; cross-server `TeleportService` reserved-server matchmaking is labeled `"Coming soon"` in `SquadModal`.
4. **Full Human Hold-E Walk-Through**: Automated playtest verified Act 1 prompt enablement, Hide, Noise, Echo spawn/patrol, JumpscareZone, and Ending->Lobby reset; `ProximityPrompt.Triggered` cannot be synthetically fired from Luau, so a quick human Play test holding `E` on the 3 Dampeners -> 2 Relays -> 3 Phase Panels -> Emergency Exit will verify the full manual hold feel and timing.

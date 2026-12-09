# Resonance Zero - Horror Overhaul Build Report (Mimic v2, Jumpscares v2, Atmosphere)

- **Place**: `101658951046389` (Team Create)
- **Saved Version**: **v71** (`save_place`, Team Create)
- **Source Mirror**: `D:\Resonanze Zero\src\` (100% byte-identical parity across all 15 modified/new scripts)
- **Playtest Safety Flags**: `Config.EchoChaseEnabled = false` and `Config.MimicAttackEnabled = false` (both preserved `false` until publish)
- **Flashlight Visibility Preserved**: `Config.FlashlightBrightness = 12`, `Config.FlashlightFillBrightness = 1.5`
- **Protected Assets Untouched**: `ServerStorage.RZ_Assets`, `ServerStorage.RZ_Templates.RZ_PH_Echo.RZ_Visual`, and `EchoClientController.stepEchoVisualLocomotion` were not modified.

---

## 1. Pillar 1: Mimic v2 (Server-Built Player Doppelganger)

Built in new server module [`MimicService.lua`](file:///D:/Resonanze%20Zero/src/ServerScriptService/RZ_Server/MimicService.lua) and wired into [`EntityService.lua`](file:///D:/Resonanze%20Zero/src/ServerScriptService/RZ_Server/EntityService.lua), [`CosmeticService.lua`](file:///D:/Resonanze%20Zero/src/ServerScriptService/RZ_Server/CosmeticService.lua), [`NoiseMeterController.lua`](file:///D:/Resonanze%20Zero/src/StarterPlayer/StarterPlayerScripts/RZ_Client/NoiseMeterController.lua), and [`HorrorAtmosphereController.lua`](file:///D:/Resonanze%20Zero/src/StarterPlayer/StarterPlayerScripts/RZ_Client/HorrorAtmosphereController.lua).

### How It Works
- **Full Avatar Cloning**: Picks an alive `InMatch` player (copies the solo player themselves in solo mode) and builds the doppelganger server-side via `targetHumanoid:GetAppliedDescription()` -> `Players:CreateHumanoidModelFromDescription(desc, targetHumanoid.RigType)` (with `GetHumanoidDescriptionFromUserId` fallback), preserving exact skin, clothes, accessories, body scale, and R6/R15 rig type.
- **Cosmetic Parity**: `CosmeticService.ApplyCosmeticsToModel(model, targetPlayer, true)` equips the exact same held flashlight skin and headgear Accessory (`HG_GasMask` / `HG_HardHat`).
- **Animations & Name Tag**: Copies the target's `Animate` idle/walk/run `AnimationId`s onto a server-owned `Animator` (`SetNetworkOwner(nil)`), sets `DisplayName = target.DisplayName` with `DisplayDistanceType = Viewer` and `HealthDisplayType = AlwaysOff`, and drives walk/run/crouch `HipHeight` transitions so all clients see an authentic operator.
- **10 Hz Ghost Trail + Player-Like Wandering**: Server samples alive players at `10 Hz` (`Config.MimicRecordInterval = 0.10`, ring buffer `120` samples = 12s). The Mimic replays delayed ghost trails (matching positions, crouch, sprint, and flashlight on/off) or pathfinds between doorways and lockers, pausing to sweep corners, crouching near lockers, and emitting `MimicWhisperHelp` in 3D to lure players.
- **Performance & Lifecycle**: Strictly at most **1 Mimic** alive at any time (`Workspace.ActiveEntities.TheMimic`), active in Act 2+, cleaned up automatically on Act/Match end or `EntityService.Despawn()`.
- **Reveal Sequence (`Freeze -> Twist -> Lunge -> Dissolve`)**:
  - Triggered server-side when any alive, non-hidden player gets within `8.5` studs (`Config.MimicRevealCloseDist`) with LOS, or stares directly at the Mimic within `28` studs for `2.4s` (`Config.MimicRevealStareHoldSec`).
  - **Freeze (0.45s)**: Dead stop, snaps to face victim, low static burst.
  - **Twist (0.80s)**: Skin darkens to pitch void, face decal hides, Neon slit eyes + stretched crimson-rimmed gaping mouth weld to `Head`, Neck `Motor6D` twists unnaturally `145°` with `36°` roll + twitch, dark void smoke erupts, and distorted `MimicWhisperHelp` (`pitch = 0.74`) plays in 3D.
  - **Lunge (0.42s)**: Rushes at `WalkSpeed = 34` with `EchoScreech`, firing the upgraded `Mimic` jumpscare (`IT WAS NEVER THEM`).
  - **Damage Gate**: While `Config.MimicAttackEnabled == false` (playtest mode), deals **0 life damage**. When flipped to `true` for publish, routes through `EntityService.CapturePlayerFromMimic(victim)` -> `capturePlayer(victim)` (existing lives/respawn/invulnerability pipeline).
  - **Dissolve (0.55s)**: Emits 44 cyan/dark/crimson glitch particles and destroys cleanly.

### Design Note: Subtle Tells for Observant Players

| # | Tell | Observable Behavior | Implementation |
|---|---|---|---|
| 1 | **No Shadow** | Every part of the Mimic has `CastShadow = false` (also hinted diegetically on EastCorridor wall: `"IT HAS NO SHADOW"`). | `MimicService.buildMimicModel` + `CosmeticService.ApplyCosmeticsToModel` |
| 2 | **Wrong Flashlight Beam Tint** | Flashlight beam is shifted toward a sickly pale green-cyan (`beamColor:Lerp(RGB(152,236,178), 0.44)`), dimmer (`0.82x`), with `Shadows = false`. | `CosmeticService.ApplyCosmeticsToModel` |
| 3 | **Uncanny Head Turn** | When observed from 10-38 studs, its Neck `Motor6D` turns unnaturally slowly (`dt * 1.15`) and rotates up to `+-102°` (past human comfort). | `HorrorAtmosphereController.stepMimicClientTells` |
| 4 | **Silent / Out-of-Sync Footsteps** | Skips footsteps ~48% of the time; when played, footsteps fire with a deliberate `0.28s` stride desync. | `HorrorAtmosphereController.stepMimicClientTells` |
| 5 | **Tuner Phase Drift** | Within `32` studs, the HUD Tuner displays impossible negative/glitched frequencies (`TUNER -2.5 Hz?`, `SIGNAL: PHASE DRIFT DETECTED (0.0 Hz?)`) in warning amber. | `NoiseMeterController` (`SetMimicDistance`) |
| 6 | **Phantom Noise Spikes** | Standing within `22` studs causes periodic `+8..14 dB` static bursts on your server-side Noise meter. | `MimicService` -> `NoiseService.AddBurst` |
| 7 | **Never Answers Chat** | Server-built NPC with player DisplayName; never speaks in proximity chat and only repeats eerie pre-recorded whispers. | Server NPC design |

---

## 2. Pillar 2: Jumpscares v2 + 4 New Earned Scares

Upgraded [`JumpscareService.lua`](file:///D:/Resonanze%20Zero/src/ServerScriptService/RZ_Server/JumpscareService.lua) and [`JumpscareController.lua`](file:///D:/Resonanze%20Zero/src/StarterPlayer/StarterPlayerScripts/RZ_Client/JumpscareController.lua).

### Universal Cadence & Visual Polish
- **Build-Up -> Silence Drop -> Hit -> Aftershock Tail**:
  - Ducks ambience to `0.04` (near-silence) for `0.22-0.95s` before the hit.
  - Layered hit audio (`EchoScreech` / `EchoCaptureRoar` + `CatastropheSting` + `StaticBurst` + `BassRumble`, capped at `<= 0.82` bus mix).
  - Screen-space distortion inside `OverlayFxGui.JumpscareOverlay`: **Chromatic Split** (`ChromaticCyan` + `ChromaticRed` offset `+-10..20px`), **10-bar CRT Static Noise tear overlay**, and brief crimson/ink impact frames.
  - Camera FOV punch (`+10..17 deg`) + trauma-squared shake + 3D `ScareModels.RZ_ENT_EchoFace` rush.
  - **Aftershock Tail**: High-pitched ear-ringing tinnitus (`ResonanceWhine` at `pitch 1.78`), pounding `Heartbeat`, `HeavyBreathing`, and instant Fear spike (`+0.26..0.55`).
- **Cooldowns & Anti-Repeat**: Big scares enforce a randomized **60-90s** per-player cooldown (`Config.JumpscareCooldownMin = 60`, `Config.JumpscareCooldownMax = 90`) with a per-player shuffled bag so dynamic scares never repeat back-to-back.
- **Accessibility (`ReduceFlashing` / `ReducedMotionEnabled`)**: Strictly disables chromatic splits, static strobes, red/black flashes, and heavy camera shake, falling back to a single smooth dark fade-in while keeping full audio dread.

### Upgraded Existing Scares
1. **`ArchiveGlass`**: Sequential corridor blackout -> 0.85s silence vacuum -> `HeavyThudOutside` glass slam + 3D `EchoFace` + 3-frame chromatic CCTV blitz + tinnitus tail.
2. **`LockerPeek`**: Slow locker creak -> silence -> heavy breathing & metallic scrape right outside -> two glowing cold slit eyes (`LockerEyes`) fade into view peering between the locker vents.
3. **`CoreHallLightsOut`**: Breaker pop + sequential lights-out -> 0.75s pitch silence -> dark `EchoFace` spawns at 24 studs and blinks suddenly closer to 9.5 studs on the stinger + chromatic blitz.
4. **`Mimic`**: Triggered at climax of Mimic v2 lunge -> 0.16s vacuum -> 3D face rush + `ScareMimic01`/`ScareEcho04` chromatic blitz (`IT WAS NEVER THEM`) + tinnitus tail.
5. **`EchoCapture`** (and Life-Lost capture): 0.22s silence drop -> 4-frame chromatic CCTV blitz + 3D `EchoFace` rush + `EchoCaptureRoar` + `CatastropheSting` + blackout veil into heart shatter.

### 4 New Earned Scares
1. **`CorridorBlackoutBreath`**: Ceiling lights die one-by-one moving *toward* the player (`towardOrigin = true`) with electrical snaps -> 0.95s silence -> wet `HeavyBreathing` + `EchoClicks` plays 3D `2.4` studs behind their head -> peripheral shadow flash.
2. **`HallwaySilhouette`**: Dark tall apparition with faint pinpoint eyes spawns down a clear corridor `16-34` studs ahead; the instant the player shines their flashlight at it (or walks within `13.5` studs), it bursts into black/cyan smoke particles with a static glitch and vanishes.
3. **`HudGlitchEcho`**: HUD corrupts for `3.4s` (Noise Meter flashes `"WARNING: 1 OPERATOR BEHIND YOU (2m)"`, Tuner reads `"OBJECTIVE: DO NOT TURN AROUND"`, subtitle types `[ANOMALY] WARNING: 1 OPERATOR BEHIND YOU`) while 3 accelerating 3D footsteps approach directly behind the player (`10 -> 5.5 -> 2.0` studs) ending in a whisper at their ear.
4. **`OpenLockerCreak`**: Tracks unoccupied lockers the player walked past (`<= 10.5` studs); once the player is `14-28` studs away facing away, the server slowly swings that locker door ajar (`28°`) with a rusty 3D `DoorCreak` and closes it again after 14s.

---

## 3. Pillar 3: 10x Scarier Horror Atmosphere

### Layered Audio & Reverb Zones (`AudioController.lua` + `SoundService.RZ_Audio`)
- Added **10 verified Roblox-licensed Creator Store sounds** (ProSoundEffects / APMOfficial) into `SoundService.RZ_Audio` and `Config.AudioAssets`:

| Key | Asset ID | Source (Creator Store, Free) | Role |
|---|---|---|---|
| `HorrorAirDrone` | `rbxassetid://9043358771` | APMOfficial - AIR DRONE 07 | Sub-bed horror ambience layer |
| `WaterDrips` | `rbxassetid://9120526794` | ProSoundEffects - Water Drip Single Drops 5 | Sonar / Archive damp bed |
| `FluorescentBuzz` | `rbxassetid://9112823813` | ProSoundEffects - Light Bulb Buzz 2 | 3D buzzing flickering ceiling tubes |
| `TransformerHum` | `rbxassetid://9112889082` | ProSoundEffects - Transformer Hum 1 | Engine Room industrial bed |
| `MetalGroan` | `rbxassetid://9126147789` | ProSoundEffects - Underwater Sheet Metal Creak | 3D one-shots / LockerPeek / Mimic Twist |
| `MetalDrag` | `rbxassetid://9114060961` | ProSoundEffects - Desk Drag On Hard Floor 19 | 3D distant dragging one-shots |
| `PipeClang` | `rbxassetid://9118600231` | ProSoundEffects - Rock Hit Metal 6 | 3D distant pipe impacts |
| `HollowBoom` | `rbxassetid://9116506527` | ProSoundEffects - Metal 50 Gallon Drum 11 | 3D hollow distant booms |
| `CatastropheSting` | `rbxassetid://9048212787` | APMOfficial - Catastrophe (sting a) | Layered jumpscare stinger |
| `EerieStrings` | `rbxassetid://9117323529` | ProSoundEffects - Piano Strings Brushed 2 | Rare distant ambient dread |

- **Per-Room Reverb/EQ Zones**: Automatically switches `SoundService.AmbientReverb` and `RZ_Master.SFX.ZoneReverb` per area (`Hallway` in Hub/corridors, `Hangar` with `2.55s` decay in Engine/Core, `StoneRoom` in Sonar/Archive).
- **Random 3D Horror One-Shots**: Every `12-22s`, spawns a positional sound `28-60` studs away in a dark corner.
- **Periodic Silence Drops**: Every `55-85s`, drops ambience to `0.05` for `3.6s` before humming back.

### Darker Contrasted Lighting & Dynamic Fixtures (`LightingProfiles.lua`, `HorrorAtmosphereController.lua`, `FlashlightController.lua`)
- Upgraded `Map` baseline lighting to darker, higher-contrast horror values (`Brightness = 0.24-0.32`, deep shadows, `Atmosphere.Density = 0.42-0.50`, `Haze = 0.68-0.80`) with **5 distinct per-area sub-profiles** (`Area_Hub`, `Area_Engine`, `Area_Sonar`, `Area_Archive`, `Area_Core`) plus enhanced `Act3` emergency crimson.
- **Volumetric Dust Motes**: Attached local-only `RZ_FlashlightDust` `ParticleEmitter` inside the flashlight cone (`FlashlightController.lua`) so turning on `[F]` illuminates drifting underground dust.
- **Flickering Fluorescents + Echo Light-Drain**: ~35% of facility ceiling lights stutter with 3D `FluorescentBuzz`; any ceiling light within `28` studs of `TheEcho` dynamically dies out until The Echo passes; Act 3 pulses corridor lights crimson (all flash-safe under `ReduceFlashing`).

### Player Fear / Tension System (`HorrorAtmosphereController.lua`)
- Continuous local `fear` (`0..1`, telemetry attribute `ClientFear`) rises in darkness (flashlight OFF), when isolated from teammates, near `TheEcho` (`< 42` studs) or `TheMimic` (`< 36` studs), during Act 3, and on scare spikes; decays with flashlight ON or near teammates (`< 26` studs).
- Drives: Fear heartbeat & heavy breathing (`AudioController.SetFearAudio`), cold dark peripheral `OverlayFxGui.FearVignette` (separate from `ChaseVignette`), subtle nervous camera sway (`<= 0.0038 rad`, `0` under `ReducedMotion`), and nervous flashlight flicker (`FlashlightController.SetFearAndEntityStress`).

### Environmental Storytelling (`Map.Architecture.EnvironmentalStorytelling` + Mirrored in `ServerStorage.RZ_Templates.MapTemplate.Architecture`)
- **113 anchored, non-colliding storytelling items** mirrored identically in both `Workspace.Map` and `MapTemplate`:
  - **6 Hand-Scrawled Wall Writings**: `"IT SOUNDS LIKE US"` (HubNorth), `"DON'T ANSWER / KEEP IT AT 0.0 Hz"` (CentralHub pillar), `"ZERO HERTZ IS NOT SILENCE"` (WestCorridor), `"IT HAS NO SHADOW / CHECK THE LIGHT BEAM"` (EastCorridor — diegetic Mimic tell hint!), `"COUNT YOUR TEAMMATES"` (ArchiveRoom), `"TURN BACK / TEST GROUP ALPHA NEVER LEFT"` (CoreCorridor).
  - **4 Dragged-Body Blood Trails** with origin pools along HubNorth, WestCorridor, ArchiveRoom, and CoreCorridor.
  - **4 Claw Scratch Clusters** on walls near lockers, Archive, Engine, and Core.
  - **4 Toppled Metal Filing Cabinets** with scattered field dossiers (wall-hugging, zero navmesh obstruction).
  - **3 Dangling Broken Fluorescent Fixtures** with intermittent electrical spark emitters.
  - **3 Ceiling Water Drip Emitters** in Engine, Archive, and Sonar.

### Stronger Narrative Beats (`Config.lua` & `LiftSceneController.lua`)
- Sharpened Opening Lift radio briefing subtitles, added arrival door-open system alert (`[SYSTEM ALERT] Sub-Level Zero breach doors unsealed. Unidentified footsteps detected ahead.`), and upgraded Act 1-3 narrator transition beats via the bottom-center `RZ_SubtitleGui` (zero em dashes).

---

## 4. Requested New ElevenLabs Audio Lines (for Claude to Generate)

Please generate & upload these optional ElevenLabs SFX/voice lines into `ReplicatedStorage.RZ_Shared.AudioIds` if desired (all current systems already work cleanly with existing `AudioIds` + verified Creator Store fallbacks):

| Suggested `AudioIds` Key | Type | Duration | Prompt / Description |
|---|---|---|---|
| `MimicRevealSnarl` | SFX / Vocal | ~1.5s | Wet bone-cracking neck twist layered with a distorted human-voice-turned-demonic shriek as the Mimic reveals its true face. |
| `MimicLureComeHere` | Voice | ~2.2s | Faint, uncanny, slightly phase-shifted human teammate whisper through radio static: *"Hey... over here... I found the panel, come look..."* (slightly flat/unnatural cadence). |
| `MimicLureWaitForMe` | Voice | ~2.0s | Urgent, slightly echoing teammate voice from down a hallway: *"Wait! Don't leave me in the dark!"* with a tiny digital glitch on the last word. |
| `TinnitusRingTail` | SFX | ~3.0s | Sharp high-frequency post-jumpscare ear ringing (around 3.5 kHz, soft organic decay with low muffled heartbeat underneath). |
| `BreakerSnapCascade` | SFX | ~1.2s | Heavy industrial electrical relay snap + glass bulb pop for the `CorridorBlackoutBreath` domino lights-out scare. |
| `BreathRightBehindNeck` | SFX | ~2.0s | Hyper-close binaural cold wet exhale right behind the listener's ear in dead silence, followed by a subtle click in the throat. |
| `LiftArrivalAlert` | Voice / PA | ~3.5s | Cold distressed automated facility PA voice: *"Sub-Level Zero breach doors unsealed. Warning: unidentified biosignature detected ahead."* |

---

## 5. Modified & Added Scripts (100% Byte-Identical Mirror Parity)

| Script Path (`D:\Resonanze Zero\src\...`) | Status | Studio Bytes | Disk Bytes | CRC32 | Parity |
|---|---|---:|---:|---|---|
| `ReplicatedStorage/RZ_Shared/Config.lua` | Modified | 18076 | 18076 | `f0924a71` | MATCH |
| `ServerScriptService/RZ_Server/Bootstrap.lua` | Modified | 14305 | 14305 | `8f2d6922` | MATCH |
| `ServerScriptService/RZ_Server/CosmeticService.lua` | Modified | 16730 | 16730 | `6be73b39` | MATCH |
| `ServerScriptService/RZ_Server/EntityService.lua` | Modified | 37388 | 37388 | `736192a5` | MATCH |
| `ServerScriptService/RZ_Server/JumpscareService.lua` | Modified | 16516 | 16516 | `fc0033de` | MATCH |
| `ServerScriptService/RZ_Server/MimicService.lua` | **NEW** | 28755 | 28755 | `3d39f652` | MATCH |
| `StarterPlayer/StarterPlayerScripts/RZ_Client/AudioController.lua` | Modified | 36216 | 36216 | `0a8e4d63` | MATCH |
| `StarterPlayer/StarterPlayerScripts/RZ_Client/ClientBootstrap.lua` | Modified | 9836 | 9836 | `e258ebc3` | MATCH |
| `StarterPlayer/StarterPlayerScripts/RZ_Client/FlashlightController.lua` | Modified | 7719 | 7719 | `b3990fd8` | MATCH |
| `StarterPlayer/StarterPlayerScripts/RZ_Client/HorrorAtmosphereController.lua` | **NEW** | 21257 | 21257 | `06109b87` | MATCH |
| `StarterPlayer/StarterPlayerScripts/RZ_Client/HudController.lua` | Modified | 59352 | 59352 | `4d361319` | MATCH |
| `StarterPlayer/StarterPlayerScripts/RZ_Client/JumpscareController.lua` | Modified | 37664 | 37664 | `49a420ac` | MATCH |
| `StarterPlayer/StarterPlayerScripts/RZ_Client/LiftSceneController.lua` | Modified | 20045 | 20045 | `ccaf117a` | MATCH |
| `StarterPlayer/StarterPlayerScripts/RZ_Client/LightingProfiles.lua` | Modified | 6033 | 6033 | `f4e488f1` | MATCH |
| `StarterPlayer/StarterPlayerScripts/RZ_Client/NoiseMeterController.lua` | Modified | 16225 | 16225 | `58c9e7b3` | MATCH |

---

## 6. Studio Playtest Results & Performance

Verified in live solo Studio Play mode (`start_stop_play`) with **0 script errors** in console output:

1. **Mimic v2 Avatar & Cosmetics Parity**: Spawned side-by-side with player `drex` (R15): confirmed identical propeller beanie, hair, face, striped shirt, denim overalls, held flashlight (`DisplayName=drex`, `Rig=R15`, `PlayingTracks=2`), `CastShadowParts=0`, subtly shifted greenish flashlight beam tint (`0.59, 0.92, 0.85` vs `0.59, 0.91, 0.96`), and Tuner warning `-2.5 Hz?` / `SIGNAL: PHASE DRIFT DETECTED (0.0 Hz?)`.
2. **Mimic v2 Reveal & Damage Gate**: Verified full `Freeze -> Twist -> Lunge -> Mimic Jumpscare -> Dissolve` sequence both manually and via proximity auto-reveal (`< 8.5` studs). Confirmed darkened skin, glowing slit eyes, stretched red-rimmed void mouth, particle dissolve, clean despawn (`MimicActive=false`), and `Lives=3/3` preserved (`Config.MimicAttackEnabled == false`).
3. **Jumpscares v2 & 4 New Scares**: Verified `ArchiveGlass`, `LockerPeek` (glowing eyes between vents), `CoreHallLightsOut`, `Mimic`, `EchoCapture`, `CorridorBlackoutBreath`, `HallwaySilhouette` (vanished cleanly on flashlight beam), `HudGlitchEcho` (HUD corrupted to `WARNING: 1 OPERATOR BEHIND YOU (2m)` + `OBJECTIVE: DO NOT TURN AROUND` + subtitle), and `OpenLockerCreak` (`doorMoved=true`).
4. **Atmosphere, Area Transitions & Fear System**: Traversed all 5 wings (`Hub`, `Engine`, `Sonar`, `Archive`, `Core`) — confirmed per-area lighting ambient shifts (`Area_Engine` warm dark `(22,16,12)`), reverb transitions (`Hallway` -> `Hangar` -> `StoneRoom`), layered audio loops (`LowHum`, `HorrorAirDrone`, `TransformerHum`, `HeavyBreathing`, `Heartbeat`), volumetric flashlight dust motes (`dustEnabled=true`, `spotBright=12`), and Fear rise/decay. Fixed an `Enum.ReverbType.Cavern` enum typo caught on first Engine Room test (switched to `Enum.ReverbType.Hangar`), then re-verified with **0 console errors**.
5. **Performance (120-frame live `RenderStepped` sample)**:
   - **Average frame time**: `16.67 ms` (`60 FPS` locked)
   - **Median (p50)**: `16.61 ms` | **p95**: `18.00 ms` | **Max**: `19.00 ms`

### Verification Screenshots (`docs/screenshots/horror/`)

| Screenshot | Verified Subject |
|---|---|
| [`01_atmosphere_hubnorth.jpg`](file:///D:/Resonanze%20Zero/docs/screenshots/horror/01_atmosphere_hubnorth.jpg) | Darker horror lighting, bright `12` flashlight beam, `"IT SOUNDS LIKE US"` wall writing, blood trail, toppled cabinet, HUD/Hearts/Crosshair intact |
| [`02_mimic_side_by_side_disguised.jpg`](file:///D:/Resonanze%20Zero/docs/screenshots/horror/02_mimic_side_by_side_disguised.jpg) | Disguised Mimic v2 standing side-by-side with player `drex` (exact avatar, clothes, beanie, held flashlight) with The Echo looming behind `"DON'T ANSWER"` |
| [`03_mimic_reveal_twist.jpg`](file:///D:/Resonanze%20Zero/docs/screenshots/horror/03_mimic_reveal_twist.jpg) | Mimic v2 mid-`Twist` reveal beside player (darkened skin, glowing slit eyes, stretched void mouth) + Tuner anomaly `TUNER -2.5 Hz?` / `PHASE DRIFT DETECTED` |
| [`04_jumpscare_mimic.jpg`](file:///D:/Resonanze%20Zero/docs/screenshots/horror/04_jumpscare_mimic.jpg) | Upgraded `Mimic` jumpscare (`IT WAS NEVER THEM`) with CRT static tear lines & chromatic distortion |
| [`05_jumpscare_lockerpeek.jpg`](file:///D:/Resonanze%20Zero/docs/screenshots/horror/05_jumpscare_lockerpeek.jpg) | Upgraded `LockerPeek` with eerie glowing slit eyes peering through locker vents |
| [`06_scare_hud_glitch.jpg`](file:///D:/Resonanze%20Zero/docs/screenshots/horror/06_scare_hud_glitch.jpg) | New `HudGlitchEcho` scare corrupting Noise Meter (`WARNING: 1 OPERATOR BEHIND YOU (2m)`), Tuner (`OBJECTIVE: DO NOT TURN AROUND`), and bottom subtitle |
| [`07_jumpscare_archiveglass.jpg`](file:///D:/Resonanze%20Zero/docs/screenshots/horror/07_jumpscare_archiveglass.jpg) | Upgraded `ArchiveGlass` jumpscare (`SIGNAL BEHIND ARCHIVE GLASS`) with CRT static tear lines |
| [`08_jumpscare_echocapture.jpg`](file:///D:/Resonanze%20Zero/docs/screenshots/horror/08_jumpscare_echocapture.jpg) | Upgraded `EchoCapture` jumpscare with 3D `EchoFace` rush, crimson impact flash, and CRT static lines |

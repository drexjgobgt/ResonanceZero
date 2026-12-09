# Resonance Zero — UX & Playtest Fixes Build Report

- **Place ID**: `101658951046389` (Team Create)
- **Saved Version**: **v66**
- **Constraints Preserved**:
  - `Config.EchoChaseEnabled = false` (unchanged)
  - `ServerStorage.RZ_Assets`, `ServerStorage.RZ_Templates.RZ_PH_Echo.RZ_Visual`, and `EchoClientController.stepEchoVisualLocomotion` untouched
  - Server-authoritative minigame validation in `ObjectiveService.HandleChallengeAction` unchanged (client hints are display-only)
  - All 10 created/updated scripts mirrored byte-identical between Roblox Studio and `src\`

---

## Summary of Fixes

### 1. Minigame Clarity, Live Feedback, Tutorial Cards & World Prompts
- **Goal headers & control hints** (`ChallengeController.lua`):
  - Added a cyan-accented `GOAL:` strip at the top of every challenge UI plus explicit control hints matching the exact controls implemented in code:
    - **Act 1 Frequency Tuning**: `[A]`/`[D]` or `-1.0`/`-0.2`/`+0.2`/`+1.0` buttons for Frequency (hold `Shift` for coarse step), `[W]`/`[S]` or `-45`/`-10`/`+10`/`+45` buttons for Phase, `[SPACE]`/`[ENTER]` or `LOCK FREQUENCY` button to lock, `[G]` / `THROW LURE [G]` to distract The Echo, `[ESC]`/`[Backspace]`/`[ButtonB]` to abort.
    - **Act 2 Pattern Panel A (Read)**: Explicit Solo vs Co-op next-step guide. Solo mode computes and shows the 3 visible tones' sum vs `VERIFIED SUM` and the exact missing Hz to deduce `[GLITCH]`. Co-op mode instructs relaying the 4 tones to a teammate at Console B (or walking there).
    - **Act 2 Routing Console B (Enter)**: Ordered `[1] LOW (1.4Hz)`, `[2] MID (4.2Hz)`, `[3] HIGH (7.8Hz)`, `[4] ZERO (0.0Hz)` buttons (clickable + `[1]`–`[4]` keys), `[X]` / `CLEAR`, `[SPACE]` / `TRANSMIT`, live `ENTERED: X/4 | CURRENT SUM: Y.Y Hz | CHECKSUM MATCH!` indicator, and explicit warning when Tuner Cache is empty.
    - **Act 3 Core Phase Alignment**: Labeled cyan `TARGET ZONE` band, live needle status (`NEEDLE: IN TARGET ZONE — PRESS [SPACE] OR CLICK LOCK NOW!` vs `OUTSIDE ZONE`), green highlight on lock button when aligned, plus Solo (`26s` hold) vs Co-op (`18s` hold) strategy guidance and Blast Door / `[G]` Lure tips.
- **Live feedback & visible tolerance zone**:
  - Act 1 Oscilloscope adds translucent tolerance halos around the cyan target wave, a live `MATCH METER (GREEN = LOCK)` bar with green lock zone, live `FREQ: TOO LOW / TOO HIGH / CLOSE / LOCKED` and `PHASE: OFF / CLOSE / LOCKED` status chips, and green button highlight when both axes are within tolerance.
- **First-time dismissable tutorial cards (session attribute)**:
  - Each minigame type (`Act1Tune`, `Act2Pattern`, `Act2Route`, `Act3Phase`) shows an opaque dismissable tutorial overlay on first open per session, remembered on `LocalPlayer` via `RZ_TutSeen_<kind>` (no DataStore writes). Pressing `[SPACE]` or clicking `GOT IT — START [SPACE]` dismisses without submitting a lock. Players can re-open it anytime via `[?] HELP`.
- **World-side ProximityPrompts** (`ObjectiveService.lua` + `ServerStorage.RZ_Templates.MapTemplate`):
  - Act 1 Dampeners: `Engine/Archive/Sonar Dampener #N — Tune frequency` / `Tune Frequency`
  - Act 2 Panel A: `West/East Routing Panel A — Read pattern` / `Read 4-Tone Pattern`
  - Act 2 Console B: `West/East Routing Console B — Enter pattern` / `Enter 4-Tone Pattern`
  - Act 3 Phase Panels: `Phase Panel Alpha/Beta/Gamma — Align phase` / `Align Phase`
  - Act 3 Blast Doors: `Core North / Exit Tunnel Blast Door — Stall Echo` / `Seal Blast Door (10s)`
  - Act 3 Lure Crate: `Noise Lure Crate — Distract Echo` / `Take Noise Lures (+2)`
- **Top-right Objective panel step hint** (`HudController.lua` + `StarterGui.GameplayHudGui`):
  - Expanded `ObjectivePanel` (and shifted `LivesPanel` to `Y = 0.03 + 134` for clean separation) with a contextual amber `StepHint` line for Act 1, Act 2 (Solo/Co-op + dynamic cached-pattern update), and Act 3 (priming vs extraction).
- **Quick Lure inside minigames** (`MovementController.lua` + `ClientBootstrap.lua`):
  - Added `allowWhilePaused` parameter to `MovementController.TriggerNoiseLure(true)` so the `THROW LURE [G]` button / `[G]` key works while a challenge modal is open.

### 2. Bottom-Center Subtitles & CoreUI Safe Area
- Created a dedicated `RZ_SubtitleGui` (`DisplayOrder = 45`, `ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets`, `IgnoreGuiInset = false`, `SafeAreaCompatibility = None`, scaled by `UiScaleController`).
- Updated `GameplayHudGui` and `ChallengeGui` to `ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets` and `IgnoreGuiInset = false`, retiring the legacy top-left `RadioCaptionBar`.
- Positioned `SubtitleCard` at bottom-center (`AnchorPoint = (0.5, 1)`, `Position = (0.5, 0, 0.94, 0)`, `UISizeConstraint Min = 280x52, Max = 560x156`) in the wide horizontal gap between `BottomLeftHud` and `ControlHintsPanel`, shifting cleanly to `Y = 0.77` when `Btn_ExitHide` or `SpectatorPanel` is visible.
- Styled with color-coded speaker tags (`OPERATOR:`, `NARRATOR:`, `DISPATCH:`, `ALERT:`, `RADIO STATIC:`, `DISTORTED VOICE:`), dark translucent backing (`BackgroundTransparency = 0.16`), left accent bar, `ArimoBold` 22pt body text with subtle black stroke (`>= 12.3px` drawn even on `844x390` phone), typewriter reveal (respecting `ReduceFlashing` / `ReducedMotionEnabled`), and interruption-safe fade in/out.
- Updated `Config.Acts[1..3].radio` prefixes to `[NARRATOR]` to match `NarratorAct1`–`NarratorAct3` voiceovers.

### 3. Centralized Cursor & Camera Lock (`RZ_Client.CursorController`)
- Created `StarterPlayerScripts.RZ_Client.CursorController` with reference-counted reason sets (`PushUnlock`, `PopUnlock`, `SetUnlockReason`, `ClearManualFreeCursor`, `SetFirstPersonMatch`).
- Migrated all scattered `MouseBehavior` and `CameraMode` writes out of `ClientBootstrap.lua` and `MenuController.lua`, and wired `ChallengeController.lua` (`"Minigame"`) and `StoreController.lua` (`"Store"`).
- Uses an on-screen 1x1 transparent `Modal = true` `TextButton` (`ModalUnlockBtn`) + post-camera `RenderStepped` enforcement so opening a minigame or freeing the cursor in first person unlocks the mouse (`MouseBehavior.Default`, `MouseIconEnabled = true`) and stops mouse-look camera rotation without snapping the camera to third person, and restores `LockFirstPerson` + `LockCenter` + hidden OS cursor + crosshair immediately on close (including abort, life lost, death, or match end).

### 4. First-Person Crosshair & Alt Free Cursor
- Built a subtle 4-tick + 2x2 center dot reticle in `RZ_CrosshairGui` (`DisplayOrder = 15`, `ScreenInsets = None` for exact viewport-center alignment). Visible only during active `Act1`–`Act3` first-person gameplay (hidden in Menu, Lobby, Descending, Spectating, Hidden, Minigames, Store, and while cursor is freed).
- Subtly expands (`1.0` -> `1.28` via `UIScale`, honoring `ReducedMotionEnabled`) and tints cyan when any `ProximityPrompt` is shown via `ProximityPromptService.PromptShown` / `PromptHidden`.
- **Free Cursor Controls**:
  - **Hold `LeftAlt`**: temporarily frees the cursor (`PushUnlock("AltHold")`); releasing re-locks immediately (processed regardless of `gameProcessed` and verified on `RenderStepped` so it can never stick).
  - **Press `RightAlt`**: accessibility toggle (`AltToggle`) to free/re-lock the cursor without holding a key.
  - Displays a top-center safe pill (`CURSOR FREE | RELEASE [L-ALT] TO RELOCK` / `PRESS [R-ALT] TO RELOCK`) below `GuiService.TopbarInset` while active.
  - Added `[ALT] FREE CURSOR` row to bottom-right `ControlHintsPanel` (runtime + `StarterGui`).
  - Handles Roblox Esc menu (`GuiService.MenuOpened`/`MenuClosed`), chat/TextBox focus (`TextBoxFocused`/`TextBoxFocusReleased`), and window focus loss (`WindowFocusReleased`/`WindowFocused`) without leaving the cursor stuck.
  - Touch-only devices skip OS cursor / `MouseBehavior` lock calls while keeping the subtle center crosshair.

---

## Modified & Added Files (Byte-Identical with Studio)

| File | Bytes | Action |
|---|---|---|
| `src/StarterPlayer/StarterPlayerScripts/RZ_Client/CursorController.lua` | 13,939 | Created (`ModuleScript`) |
| `src/StarterPlayer/StarterPlayerScripts/RZ_Client/ChallengeController.lua` | 57,942 | Updated |
| `src/StarterPlayer/StarterPlayerScripts/RZ_Client/HudController.lua` | 59,264 | Updated |
| `src/StarterPlayer/StarterPlayerScripts/RZ_Client/ClientBootstrap.lua` | 9,250 | Updated |
| `src/StarterPlayer/StarterPlayerScripts/RZ_Client/MenuController.lua` | 26,386 | Updated |
| `src/StarterPlayer/StarterPlayerScripts/RZ_Client/StoreController.lua` | 31,359 | Updated |
| `src/StarterPlayer/StarterPlayerScripts/RZ_Client/UiScaleController.lua` | 2,837 | Updated |
| `src/StarterPlayer/StarterPlayerScripts/RZ_Client/MovementController.lua` | 7,840 | Updated |
| `src/ServerScriptService/RZ_Server/ObjectiveService.lua` | 47,537 | Updated |
| `src/ReplicatedStorage/RZ_Shared/Config.lua` | 16,663 | Updated |
| `StarterGui.GameplayHudGui` | — | Updated (`CoreUISafeInsets`, `StepHint`, `Hint_FreeCursor`, retired `RadioCaptionBar`) |
| `ServerStorage.RZ_Templates.MapTemplate` | — | Updated 8 objective `ProximityPrompt` `ObjectText`/`ActionText` values |

---

## Playtest & Verification Results

- **Console Script Errors**: **0** (`Server Bootstrap` and `ClientBootstrap` initialized cleanly; 0 runtime Luau errors across full Act 1 -> Act 2 -> Act 3 playtest).
- **Cursor & Crosshair Verification (Live Studio Playtest)**:
  - Act 1 Gameplay FP: `CameraMode=LockFirstPerson`, `MouseBehavior=LockCenter`, `MouseIconEnabled=false`, `CrosshairRoot.Visible=true`, `ModalUnlockBtn.Visible=false`.
  - Hold `LeftAlt` / Toggle `RightAlt`: `CameraMode=LockFirstPerson`, `MouseBehavior=Default`, `MouseIconEnabled=true`, `CrosshairRoot.Visible=false`, `ModalUnlockBtn.Visible=true`, `FreeCursorPill.Visible=true`; release / second press relocks immediately to `LockCenter`, `Icon=false`, `Crosshair=true`.
  - Minigame Open (`Act1Tune`, `Act2Pattern`, `Act2Route`, `Act3Phase`): `MouseBehavior=Default`, `MouseIconEnabled=true`, `ModalUnlockBtn.Visible=true`, `CrosshairRoot.Visible=false`.
  - Minigame Close (success auto-close & `Backspace` abort): immediately restored `MouseBehavior=LockCenter`, `MouseIconEnabled=false`, `CrosshairRoot.Visible=true`, `ModalUnlockBtn.Visible=false`.
- **Objective Progression (Solo Playtest via `RZ_StudioTest`)**:
  - Act 1 Dampener #1 tuned via keyboard `[Shift+A/S]`, `[A/S]`, `[SPACE]` (first-time tutorial card appeared, dismissed cleanly on `[SPACE]` setting `RZ_TutSeen_Act1Tune = true` without false submit). All 3 Dampeners completed -> transitioned to Act 2.
  - Act 2 West Pattern Panel A (`ReadPattern`) & West Routing Console B (`StartRouting`) tested end-to-end with `[1]`–`[4]` keys and checksum match verification; both relays completed -> transitioned to Act 3.
  - Act 3 Phase Panel Alpha (`StartPhase`) opened, tutorial dismissed, sweeping needle + live zone feedback verified, aborted cleanly.
- **5-Viewport Layout & Overlap Verification (`CoreUISafeInsets`)**:

| Viewport | HUD UIScale | Subtitle X Range | Left Gap (`BottomLeftHud`) | Right Gap (`ControlHintsPanel`) | Subtitle Drawn Font | Challenge Y Margin | Result |
|---|---|---|---|---|---|---|---|
| `1920x1080` | `1.12` | `646..1274` | `288px` | `364px` | `24.6px` | `220px` | **PASS** |
| `1366x768` | `1.07` | `384..982` | `52px` | `124px` | `23.5px` | `78px` | **PASS** |
| `1280x720` | `1.00` | `360..920` | `48px` | `116px` | `22.0px` | `71px` | **PASS** |
| `1024x768` | `0.80` | `288..736` | `39px` | `93px` | `17.6px` | `147px` | **PASS** |
| `844x390` | `0.56` | `265..579` | `88px` | `126px` | `12.3px` | `22px` | **PASS** |

---

## Screenshots (`docs/screenshots/ux/`)

- `docs/screenshots/ux/01_act1_hud_subtitle_crosshair.jpg` — Act 1 first-person HUD, center crosshair, bottom-center `OPERATOR:` subtitle bar, top-right Objective step hint, and bottom-right `[ALT] FREE CURSOR` control row.
- `docs/screenshots/ux/02_alt_free_cursor.jpg` — Free-cursor mode via Alt (`CURSOR FREE` pill below TopbarInset, crosshair hidden, camera stayed in first-person).
- `docs/screenshots/ux/03_act1_tutorial_card.jpg` — First-time dismissable tutorial card for Act 1 Frequency Tuning.
- `docs/screenshots/ux/04_act1_tuning_ui.jpg` — Act 1 Tuning UI (unaligned state: goal strip, oscilloscope tolerance halo, match meter, red `FREQ`/`PHASE` status chips, `[A/D]` & `[W/S]` controls).
- `docs/screenshots/ux/05_act1_tuning_locked_ready.jpg` — Act 1 Tuning UI (green aligned & ready-to-lock state after keyboard tuning).
- `docs/screenshots/ux/06_act2_pattern_panel_a.jpg` — Act 2 Solo Pattern Panel A with explicit `[GLITCH]` deduction instructions and bottom-left Tuner cache readout.
- `docs/screenshots/ux/07_act2_routing_console_b.jpg` — Act 2 Routing Console B with ordered `[1]`–`[4]` buttons, live sum + `CHECKSUM MATCH!`, and green `TRANSMIT SEQUENCE [SPACE]`.
- `docs/screenshots/ux/08_act3_phase_alignment.jpg` — Act 3 Core Phase Alignment with labeled `TARGET ZONE`, live needle status, and Solo hold-window strategy card.

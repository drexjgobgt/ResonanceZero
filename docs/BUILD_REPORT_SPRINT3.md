# Resonance Zero - Sprint 3 Build Report

- **Place**: `Resonance Zero` (`placeId: 101658951046389`, `universeId: 10782349596`)
- **Saved State**: TeamCreate **Version 33** (Edit mode, verified clean)
- **Disk Mirror**: `D:\Resonanze Zero\src\` (25 scripts, 100% byte-for-byte & CRC32 identical to Roblox Studio)
- **Images Manifest**: `D:\Resonanze Zero\docs\IMAGES.md`
- **Ownership Respected**: Zero modifications to Claude's `ServerStorage.RZ_Assets`, `ReplicatedStorage.RZ_Shared.Cosmetics`, `ReplicatedStorage.RZ_Shared.ScareModels`, or `RZ_Dressing`. Only in-place `ColorMap` / `Texture` image ID swaps were made on `MaterialService` and `RZ_Decals` (zero moved/added/deleted parts).

---

## 1. Products, Game Passes & Live Pricing

All 4 items were created via Open Cloud (`POST /developer-products/v2/universes/10782349596/developer-products` and `POST /game-passes/v1/universes/10782349596/game-passes`) with custom 512px circular-safe emblems and written into `Config.Products` / `Config.Passes`.

| Key | Type | Roblox ID | Default Price (R$) | Live `GetProductInfoAsync` Observed in Studio | Grant / Benefit (Cosmetic Only) |
|---|---|---|---|---|---|
| `PhantomScare1` | Developer Product | `3741690273` | 25 R$ | 23 R$ (regional pricing active) | +1 Phantom Scare token (consumable) |
| `PhantomScare5` | Developer Product | `3741690288` | 99 R$ | 90 R$ (regional pricing active) | +5 Phantom Scare tokens (consumable) |
| `FlashlightSkins` | Game Pass | `2114075096` | 149 R$ | 135 R$ (regional pricing active) | Permanent unlock: `FL_Military`, `FL_Vintage`, `FL_EchoTouched` (beam tint only; identical brightness/range/angle) |
| `OperatorHeadgear` | Game Pass | `2114309145` | 99 R$ | 90 R$ (regional pricing active) | Permanent unlock: `HG_GasMask`, `HG_HardHat` (`Accessory` items) |

> **Creator Dashboard Comparison Note:** All 4 IDs above were freshly created on universe `10782349596` and verified via `MarketplaceService:GetProductInfoAsync` (`IsForSale = true`). Please review them on the Creator Dashboard (`Monetization -> Developer Products` and `Passes`) before publishing live. No prices are hard-coded in client UI.

---

## 2. Summary of Sprint 3 Deliverables

### A. Real Image Regeneration v2 (`docs/IMAGES.md`)
- Regenerated **9 of 17** Sprint 2 PIL-derived images via Antigravity `image-generator` (`gemini-3.1-flash-image`), checked seamless tiling (0.0 edge delta on 2x2 contact sheets) and visual clarity, uploaded to Open Cloud, and swapped in place in Studio (`MaterialVariants=5`, `Decals=19`, `GuiImages=4`, plus `Config.ImageAssets`):
  - `scare_echo_03` (`137117120518784` -> `109048642408811`)
  - `scare_echo_04` (`96097377870452` -> `88653208219977`)
  - `ui_hud_grunge_panel` (`139505156033384` -> `96306246462303`)
  - `tex_corroded_teal_metal` (`138324677041166` -> `82225295426488`)
  - `tex_lab_tiles` (`129603295313200` -> `120744809286255`)
  - `tex_acoustic_foam` (`86979949429195` -> `75215530872277`)
  - `tex_hazard_stripes` (`117583881463684` -> `128202223197866`)
  - `decal_footprints_dust` (`82144355084235` -> `108335024089702`)
  - `decal_safety_poster` (`117688639097486` -> `104663368971993`, regenerated text-free)
- **Pending (8 decals):** `decal_warn_no_noise`, `decal_sign_sector0`, `decal_sign_b7`, `decal_sign_engine`, `decal_sign_sonar`, `decal_sign_archive`, `decal_sign_core`, `decal_sign_exit`. Stopped generating immediately when `gemini-3.1-flash-image` returned `HTTP 429 RESOURCE_EXHAUSTED` (quota resets after ~4h54m); none were faked with PIL and their existing Sprint 2 asset IDs remain intact.

### B. Industrial Stencil Icon UI (`Config.Icons` + `StarterGui`)
- Authored **22 consistent 256x256 white-silhouette industrial stencil icons** as crisp SVGs and rasterized them to transparent PNGs via `rbx-ui-polish/tools/render_svg.py` (headless Edge), visually inspected on 24px and 48px contact sheets (caught and fixed `icon_flashlight_off` diagonal slash orientation so it crosses perpendicular to the torch), and uploaded all 22 via Open Cloud.
- Wired across:
  - **Gameplay HUD tiles**: `Slot_Flashlight` (dynamic `FlashlightOn`/`FlashlightOff` swap + Cyan/Bone/DangerRed tint), `Slot_Lure`, `Slot_Tuner` (turns DangerRed on Echo proximity), `StaminaBarBg` (`StaminaIcon`), `NoisePanel` (`NoiseIcon` ear), `ObjectivePanel` (`ObjectiveIcon` + `TapeIcon`), `Btn_ExitHide` (`Hide` locker icon), `SpectatorPanel` (`Spectate` eye + `Ghost` HAUNT button).
  - **Controls hint panel (`ControlHintsPanel`)**: 6 icon+label rows (`Sprint`, `Crouch`, `Flashlight`, `Tuner`, `Lure`, `Interact`).
  - **Main Menu (`MainMenuGui`)**: Added 6th torn-tape button `SHOP` and left-aligned stencil icons on all 6 buttons (`PLAY`, `SQUAD`, `FIELD MANUAL`, `ARCHIVE`, `SHOP`, `SETTINGS`), inverting Bone <-> Ink on hover/focus.
  - **Settings tabs**: Left-aligned stencil icons on `CONTROLS`, `AUDIO`, `VIDEO`, `ACCESSIBILITY`, plus `"Allow scares from players"` toggle (default ON, persisted in DataStore).
  - **Lobby quick-action bar (`LobbyTopBar`)**: `HAUNT (X)`, `LOADOUT`, `SHOP`, `MENU` with 44px tap targets and crisp `ApplyStrokeMode.Border` strokes.

### C. Robux Store, Cosmetics & Phantom Scare
- **`DataService` (Schema v2)**: Deterministic non-yielding `v1 -> v2` migration adding `phantomTokens`, `equipped = { flashlight, headgear }`, `receipts`, `receiptOrder` (bounded at 200), `purchaseLog` (bounded at 400), and settings `AllowPlayerScares` / `HideAvatarHeadgear`. Added `WaitForProfileAsync`, `IsWritable`, `SaveNowAsync`, atomic non-yielding `GrantProductReceipt`, and `SpendPhantomToken`. Zero `SetAsync` calls anywhere.
- **`MonetizationService`**: Single `MarketplaceService.ProcessReceipt` owner in the entire codebase with startup `assert` verifying every configured product has a pure grant function. Waits for profile readiness, writes grant + `PurchaseId` + purchase log in one document, calls `SaveNowAsync`, and returns `PurchaseGranted` ONLY after save succeeds (otherwise `NotProcessedYet`). Caches Game Pass ownership server-side on join with retries (never caching errors as `false`), updates on `PromptGamePassPurchaseFinished` confirmed by server `UserOwnsGamePassAsync` re-check, and runs fail-closed `PolicyService:GetPolicyInfoForPlayerAsync`.
- **`CosmeticService`**: Equips owned flashlight skin & headgear on every spawn and live on equip. Attaches `FL_*` models to `RightHand` via Claude's verified `WeldConstraint` recipe with `SpotLight` moved to `Handle.Lens` (`BeamColor` tint only; identical `Brightness = 3.2`, `Range = 54`, `Angle = 52`; Head fallback if model missing). Equips `HG_GasMask` / `HG_HardHat` `Accessory` clones via `Humanoid:AddAccessory` (converting cloned `WeldConstraint`s into explicit `C0` `Weld`s relative to `Handle` so all sub-meshes rigidly follow `Handle` onto the character's head, plus non-destructive optional hiding of conflicting avatar hats/face accessories). Bound `LoadoutPrompt` (`ProximityPrompt`) on all 4 Lobby lockers (`RZ_PH_LobbyLocker_01..04`).
- **`PhantomScareService` + `JumpscareController` (`Phantom` variant)**: Server-validated targeting (Spectator/Extracted -> living teammate in match, OR Lobby -> Lobby player). Enforces victim opt-out (`AllowPlayerScares`), 90s per-victim cooldown, max 3 player scares per round, atomic server-side token spend, zero gameplay impact (0 noise, 0 Echo aggro, 0 stamina/flashlight effect), full `ReduceFlashing` support (single calm fade-in still), and mandatory post-scare caption revealing sender's display name (`"A phantom haunted you (sent by <Name>). Disable player scares anytime in Settings."`).
- **`StoreController` + `StoreGui`**: Unified 3-tab modal (`STORE`, `LOADOUT`, `PHANTOM SCARE`) fetching all prices live from `MarketplaceService:GetProductInfoAsync` (`"Price unavailable"` + disabled button on error; `"OWNED"` state for owned passes; zero random items, zero fake timers/discounts).

---

## 3. Monetization Compliance Checklist (`roblox-monetization-compliance`, policy facts as of October 2026)

- [x] **One `ProcessReceipt`; startup assert covers every product**: Verified by grep (`MonetizationService.lua:253` is the sole assignment; startup loop asserts every `Config.Products` entry has a valid ID and grant function).
- [x] **Grant and `PurchaseId` saved together; `PurchaseGranted` after save**: `DataService.GrantProductReceipt` records tokens, `PurchaseId`, and `purchaseLog` synchronously in the same profile document; `MonetizationService` returns `PurchaseGranted` only after `DataService.SaveNowAsync` returns `true` (`NotProcessedYet` on failure or unreadable profile).
- [x] **Pass ownership cached server-side; errors retried**: `MonetizationService` populates `passOwned[player]` on join with 3 retries, never caches errors as `false` (schedules 30s re-check), updates via server-confirmed `PromptGamePassPurchaseFinished`, and reapplies cosmetics on every `CharacterAdded`.
- [x] **All prices from `GetProductInfoAsync`; dashboard comparison noted**: `StoreController` displays zero hard-coded prices; live localized prices (`R$ 23`, `R$ 90`, `R$ 135`, `R$ 90`) verified via `GetProductInfoAsync` in Studio; unavailable prices disable the buy button.
- [x] **Every paid random system disclosed / N/A**: Zero paid random items, zero crates, zero gacha, zero simulated gambling exist in Resonance Zero.
- [x] **Restricted players gated on server**: `PolicyService:GetPolicyInfoForPlayerAsync` runs on server with 3 retries, failing closed (`PolicyRandomRestricted = true`, `PolicyPaidTrading = false`) and replicating attributes to UI.
- [x] **Policy facts flagged as "as of October 2026"**: Explicitly noted in code comments and this report; re-check Roblox official monetization/policy pages before public shipping.

---

## 4. Antislop Delivery Gate Report (Mode: DURING)

Design Read: *Co-op acoustic horror HUD, diegetic menu, and Robux/loadout store for 4-6 player horror players, in a worn analog technician field-kit style (Ink `#0B0C0D`, Bone `#E6E1D3`, Resonance Cyan `#7FD6E8`, Danger Red `#C8372D`, Oswald / SpecialElite / Arimo), dial ENERGY 2 / RHYTHM 2 / MOTION 2.*

| Block | Status | Concrete Evidence |
|---|---|---|
| **Block 1 — Hard Gate** | **PASS** | `R-02`: 0 em dashes across all 25 scripts and all Studio `StarterGui` text objects (`emDashGuis: []`). `R-03`: `responsive_check.py` scan returned `0 layout warnings` (exit 0); all buttons >= 44px; `ScreenInsets = CoreUISafeInsets`, `SafeAreaCompatibility = None`. `R-17`/`R-18`/`R-36`/`R-38`: Zero fake stats, testimonials, timers, or discounts. `R-25`: Bone `#E6E1D3` / Cyan `#7FD6E8` on Ink `#0B0C0D` exceeds 4.5:1; fixed `UIStroke.ApplyStrokeMode = Border` after inspecting Loadout screenshot. `R-26`/`R-27`: Every button wired; Store has Loading -> Live -> `"Price unavailable"` states; Phantom Scare has empty state when solo. `R-32`/`R-39`: Escape/Backspace/ButtonB close modals, Gamepad selection focus, `ReduceFlashing` / `ReducedMotionEnabled` respected everywhere. `R-35`: Live Studio playtested (0 red errors) with verified click/remote execution across Main Menu, StoreGui Loadout, Lobby locker `LoadoutPrompt` (`InputHoldBegin/End`), all 4 Flashlights, both Headgear accessories, Phantom Scare trigger + caption, and Act 1 Gameplay HUD. |
| **Block 2 — Purpose-Gate** | **PASS** | `R-01`/`R-29`: Palette strictly locked to `DESIGN.md` Ink, Bone, Cyan (focus/signal), DangerRed (threat/Phantom Scare), WarnAmber (headgear/locked accent). `R-04`: Custom 256px chunky industrial stencil icons authored specifically for Resonance Zero (no generic Lucide/sparkle/star icons). `R-06`: `Oswald` condensed display headers, `SpecialElite` analog field-log labels, `Arimo` readable body copy. `R-12`/`R-13`: Zero unnecessary glow or floating drop shadows; clean 1-2px borders only for panel hierarchy. |
| **Block 3 — Liveliness** | **PASS** | Dials ENERGY 2 / RHYTHM 2 / MOTION 2 declared and honored; single focal point per screen (Title in Menu, Operator/Lift in Lobby, Store modal tabs); torn-tape slanted bars + 0.0 Hz cyan waveform motif carried consistently across Menu, HUD, and Store. |
| **Block 4 — Craftsmanship & Quality Locks** | **PASS** | `C-1..C-5` satisfied; `R-05`/`R-11`/`R-15`/`R-16`/`R-20`/`R-30`/`R-31` verified: domain-specific copy (`REQUISITION // SECTOR 0`, `HAUNT (1 TOKEN)`, `EQUIP`, `READY FOR DESCENT`), sharp industrial corners (no pill-everything), distinct product identity. |

---

## 5. Verification Results & Honest Caveats

- **Live Playtest Console**: **0 red errors** (only expected Studio avatar `ContentId: 203785492` warnings).
- **Screenshots Visually Verified**:
  1. Main Menu (6 slanted torn-tape bars with stencil icons including `SHOP`).
  2. StoreGui `LOADOUT` tab (caught & fixed `ApplyStrokeMode.Border` on `UIStroke`).
  3. Lobby Character wearing `HG_GasMask` + holding `FL_EchoTouched` (caught & fixed cloned Accessory sub-mesh `Weld` `C0` so Gas Mask sits flush on the face, `dist = 0.94` studs).
  4. Lobby Character wearing `HG_HardHat` + holding `FL_Vintage` (`dist = 0.32` studs).
  5. Act 1 Gameplay HUD (all stencil icons on HUD tiles, dynamic DangerRed Echo proximity tint, Objective + Tape icons, 6-row `ControlHintsPanel`).
- **Receipt & Phantom Scare Unit Tests (13/13 PASS)**:
  - Real Studio 403 failed DataStore profile -> `ProcessReceipt` returns `NotProcessedYet` and grants `0` tokens.
  - Unknown product ID -> `NotProcessedYet`.
  - Mock session save failure -> `NotProcessedYet`; retry with same `PurchaseId` after save succeeds -> `PurchaseGranted` with exactly 5 tokens (zero double-grant); 3rd duplicate call -> `PurchaseGranted` with still 5 tokens; 2nd distinct `PurchaseId` -> +1 token (total 6) and `purchaseLog` count == 2.
  - Phantom Scare rejects self-target, NaN, and non-numeric input; `TriggerPhantom` fires cosmetic scare with `0` noise and displays `"A phantom haunted you (sent by GhostTester). Disable player scares anytime in Settings."`.
- **Honest Caveats / Follow-ups**:
  1. **Studio DataStore API Access OFF (403)**: Production `ProcessReceipt` correctly returns `NotProcessedYet` when DataStore cannot save. Receipt grant + idempotency + save-failure retry was unit-tested via a Studio-only mock save function in `DataService`. To test real cross-session persistence in Studio, enable **Game Settings -> Security -> Enable Studio Access to API Services**.
  2. **2-Client Phantom Scare Live Flow**: Playtesting ran as a single Studio client, so multi-player Phantom Scare targeting (Spectator -> living teammate & Lobby -> Lobby opt-out/90s cooldown/3-per-round cap) was verified via server unit tests + single-client scare/caption playback. Run **Studio Test -> Clients & Servers (2 Players)** to visually observe a live 2-client haunt.
  3. **8 Pending Section A Decals**: Regenerate the 8 sign/warning decals listed in `docs/IMAGES.md` once the `gemini-3.1-flash-image` 5-hour quota window resets, then swap their IDs in place.

---

## 6. Sprint 3.1 — Echo chase

- **Saved State**: TeamCreate **Version 38** (Edit mode, 0 red console errors)
- **Disk Mirror**: 6 scripts (`5` modified + `1` new) verified **100% byte-for-byte & CRC32 identical** to Studio (`26` total scripts in `src\`). Zero world prop materials, colors, or `MaterialVariant`s modified.

### Changes Implemented
1. **Server Movement & Pathing ([EntityService.lua](file:///D:/Resonanze%20Zero/src/ServerScriptService/RZ_Server/EntityService.lua))**:
   - Decoupled brain tick (`0.10s`) from a dedicated `RunService.Heartbeat` mover so `PathfindingService:ComputeAsync` never blocks or stops the Humanoid.
   - Added async repathing (`task.spawn`, `AgentRadius = 2.2`, `AgentHeight = 8.0`, `WaypointSpacing = 4`, door/glass costs) triggered only when goal shifts `> 4` studs or every `0.50s`; Echo keeps walking its previous path while the new path computes and advances waypoints early at `<= 4.2` studs (XZ-only).
   - Added direct pursuit in `Chase` when line of sight is clear and distance `< 45` studs (`MoveTo` every `0.08s` with raycast-clamped velocity lead), plus `0.45s` pillar-occlusion hysteresis and a `0.60s` Chase lunge speed ramp (`EchoInvestigateSpeed -> chaseSpeed`) while keeping all `Config` speeds and capture range unchanged.
   - Fixed `hasLineOfSight` with `RespectCanCollide = true` so invisible Act 1 `CollapseDebris` no longer blocks sight, blacklisted unreachable Patrol waypoints behind locked doors temporarily, hardened Humanoid states (`Climbing/Swimming/FallingDown/Ragdoll = false`, `PlatformStand = false`, `AutoRotate = true`, `SetNetworkOwner(nil)`), and added 1.0s stuck detection with fresh repath and 3-strike raycast-safe nudge recovery.
2. **Client Procedural Locomotion & Chase Feel ([EchoClientController.lua](file:///D:/Resonanze%20Zero/src/StarterPlayer/StarterPlayerScripts/RZ_Client/EchoClientController.lua), wired in [ClientBootstrap.lua](file:///D:/Resonanze%20Zero/src/StarterPlayer/StarterPlayerScripts/RZ_Client/ClientBootstrap.lua), [AudioController.lua](file:///D:/Resonanze%20Zero/src/StarterPlayer/StarterPlayerScripts/RZ_Client/AudioController.lua), [HudController.lua](file:///D:/Resonanze%20Zero/src/StarterPlayer/StarterPlayerScripts/RZ_Client/HudController.lua), [JumpscareController.lua](file:///D:/Resonanze%20Zero/src/StarterPlayer/StarterPlayerScripts/RZ_Client/JumpscareController.lua))**:
   - Converts `TheEcho.RZ_Visual` (`echo_body`, `echo_core`, `echo_eyes`) `WeldConstraint`s to client-local `Motor6D`s driven on `RenderStepped`: speed-scaled forward lean (extra lunge lean in Chase), vertical stride bob + lateral sway + shoulder roll pivoted around feet, smooth visual facing, twitchy `echo_eyes` micro-noise + `EchoAura` pulse in Chase, and stride-synced 3D `EchoFootstep` SFX.
   - Added Chase feedback from `EchoState`/`ChaseIntensity` attributes + live proximity: spotted stinger (`EchoGroan` + `StaticBurst` + `BassRumble`) on Chase entry, looping chase drone (`BassRumble` + `EchoIdleDrone`) fading in on Chase and fading out over `~3.0s` after `LostTrack`/`Patrol`, real-time distance-scaled `Heartbeat`, `+7.5` sprint-chase camera FOV kick, subtle proximity + footstep-thump camera shake, dedicated `Lighting.RZ_ChaseColorCorrection` red/desat effect, and heartbeat-pulsing crimson edge vignette (`OverlayFxGui.ChaseVignette`).
   - Fully respects `ReduceFlashing` / `GuiService.ReducedMotionEnabled` (disables camera shake and vignette/light pulsing; caps FOV shift) and resets cleanly on Echo Despawn / capture / round end.

### Before vs. After Stall Metrics (Play Mode, East->South Corridor Chase, 10 Hz Sampling)

| Metric | BEFORE (`EntityService` sync pathing) | AFTER (Decoupled mover + direct pursuit) |
|---|---:|---:|
| Chase samples (`10 Hz`) | `53` (5.3s before capture) | `75 / 80` (8.0s sustained w/ 90° turns) |
| Stall samples (`vel < 2` or `step < 2` in Chase) | **`31 / 53` (58.5%)** | **`0 / 75` (0.0%)** |
| Stall events during Chase | **`5`** | **`0`** |
| Max stall duration / max gap between moves | **`1.00s`** | **`0.00s`** |
| Max LOS stall duration (target: `0` stalls `> 0.3s`) | **`1.00s`** | **`0.00s` (PASS)** |
| Distance covered during 8.0s sample | `54.7` studs | `185.2` studs (`chaseVel` `9.3..22.0`) |
| Console red errors | `0` | `0` |

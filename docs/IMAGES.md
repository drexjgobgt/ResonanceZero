# Resonance Zero - Image Assets Manifest (Sprint 3)

All PNG source files are stored in `D:\Resonanze Zero\assets\images\`, `D:\Resonanze Zero\assets\icons\`, and `D:\Resonanze Zero\assets\store_icons\`, and uploaded to Roblox via Open Cloud `POST /assets/v1/assets` (`assetType: "Image"`, creator `userId: 7765872429`). Every asset passed Roblox moderation (`Approved`, `Active`).

> **Sprint 3 Honest Provenance Accounting:**
> - **9 of the 17 Sprint 2 PIL-derived images** were regenerated from scratch via the Antigravity `image-generator` subagent (`gemini-3.1-flash-image`), checked for seamless tiling / zero garbled text / zero gore, uploaded as new Open Cloud Image assets, and swapped in place across Studio (`Config`, `StarterGui`, `Lobby.Props`, `MaterialService`, and `RZ_Decals` in `Map`, `MapTemplate`, `Lobby`, `MenuScene`):
>   `scare_echo_03`, `scare_echo_04`, `ui_hud_grunge_panel`, `tex_corroded_teal_metal`, `tex_lab_tiles`, `tex_acoustic_foam`, `tex_hazard_stripes`, `decal_footprints_dust`, `decal_safety_poster`.
> - **8 stencil/warning decals remain pending** (`decal_warn_no_noise`, `decal_sign_sector0`, `decal_sign_b7`, `decal_sign_engine`, `decal_sign_sonar`, `decal_sign_archive`, `decal_sign_core`, `decal_sign_exit`) because `gemini-3.1-flash-image` returned `HTTP 429 RESOURCE_EXHAUSTED` (quota window reset ~4h54m) after those 9 renders. Per Sprint 3 rules, generation stopped immediately, ZERO images were faked with PIL, and their verified Sprint 2 uploaded IDs remain active in Studio.
> - **22 UI stencil icons (256px)** and **4 Store circular emblems (512px)** were authored as crisp vector SVGs and rasterized to transparent PNGs via `rbx-ui-polish/tools/render_svg.py` (headless Edge SVG rasterizer), visually verified at 24px and 48px, and uploaded via Open Cloud.

---

## A. Jumpscare Images (Wired in `JumpscareController` + `OverlayFxGui`)

| File (`assets/images/`) | Display Name | Sprint 2 Old ID | Sprint 3 Active ID / URI | Size | Provenance |
|---|---|---|---|---|---|
| `scare_echo_01.png` | `RZ_Scare_Echo_01` | `83802878991149` | `83802878991149` / `rbxassetid://83802878991149` | 1376x768 | Sprint 2 Direct `image-generator` |
| `scare_echo_02.png` | `RZ_Scare_Echo_02` | `117024017619519` | `117024017619519` / `rbxassetid://117024017619519` | 1376x768 | Sprint 2 Direct `image-generator` |
| `scare_echo_03.png` | `RZ_Scare_Echo_03_v2` | `137117120518784` | **`109048642408811`** / `rbxassetid://109048642408811` | 1376x768 | **Sprint 3 Direct `image-generator`** (Echo peeking sideways from concrete doorway) |
| `scare_echo_04.png` | `RZ_Scare_Echo_04_v2` | `96097377870452` | **`88653208219977`** / `rbxassetid://88653208219977` | 1376x768 | **Sprint 3 Direct `image-generator`** (Point-blank Echo skull lunge, cyan fractures, radial motion blur) |
| `scare_mimic_01.png` | `RZ_Scare_Mimic_01` | `100391146188078` | `100391146188078` / `rbxassetid://100391146188078` | 1376x768 | Sprint 2 Direct `image-generator` |

---

## B. Diegetic Documents & Grunge UI Backgrounds

| File (`assets/images/`) | Display Name | Sprint 2 Old ID | Sprint 3 Active ID / URI | Size | Provenance |
|---|---|---|---|---|---|
| `doc_mission_dossier.png` | `RZ_Doc_MissionDossier` | `105569046056932` | `105569046056932` / `rbxassetid://105569046056932` | 1376x768 | Sprint 2 Direct `image-generator` |
| `doc_audiolog_card.png` | `RZ_Doc_AudioLogCard` | `101946643658033` | `101946643658033` / `rbxassetid://101946643658033` | 1376x768 | Sprint 2 Direct `image-generator` |
| `doc_case_file.png` | `RZ_Doc_CaseFile` | `101836654511276` | `101836654511276` / `rbxassetid://101836654511276` | 1376x768 | Sprint 2 Direct `image-generator` |
| `ui_hud_grunge_panel.png` | `RZ_UI_HudGrungePanel_v2` | `139505156033384` | **`96306246462303`** / `rbxassetid://96306246462303` | 1376x768 | **Sprint 3 Direct `image-generator`** (Brushed dark gunmetal plate with corner rivets & masking tape) |

---

## C. Seamless Tileable 1024x1024 Textures (`MaterialService` MaterialVariants)

All 7 world PBR textures are now 100% direct `image-generator` renders verified seamless (2x2 contact sheet checked, 0.0 edge delta).

| File (`assets/images/`) | Display Name | Sprint 2 Old ID | Sprint 3 Active ID / URI | MaterialVariant(s) | Provenance |
|---|---|---|---|---|---|
| `tex_concrete_wall.png` | `RZ_Tex_ConcreteWall` | `123905004800107` | `123905004800107` / `rbxassetid://123905004800107` | `RZ_ConcreteWall`, `RZ_CeilingConcrete` | Sprint 2 Direct `image-generator` |
| `tex_concrete_floor.png` | `RZ_Tex_ConcreteFloor` | `80791664744535` | `80791664744535` / `rbxassetid://80791664744535` | `RZ_ConcreteFloor` | Sprint 2 Direct `image-generator` |
| `tex_rusted_diamondplate.png` | `RZ_Tex_RustedDiamondPlate` | `121640975128241` | `121640975128241` / `rbxassetid://121640975128241` | `RZ_RustedDiamondPlate` | Sprint 2 Direct `image-generator` |
| `tex_corroded_teal_metal.png` | `RZ_Tex_CorrodedTealMetal_v2` | `138324677041166` | **`82225295426488`** / `rbxassetid://82225295426488` | `RZ_CorrodedTeal`, `RZ_CorrodedTealDoor` | **Sprint 3 Direct `image-generator`** + seamless edge blend |
| `tex_lab_tiles.png` | `RZ_Tex_LabTiles_v2` | `129603295313200` | **`120744809286255`** / `rbxassetid://120744809286255` | `RZ_LabTiles` | **Sprint 3 Direct `image-generator`** + seamless edge blend |
| `tex_acoustic_foam.png` | `RZ_Tex_AcousticFoam_v2` | `86979949429195` | **`75215530872277`** / `rbxassetid://75215530872277` | `RZ_AcousticFoam` | **Sprint 3 Direct `image-generator`** + seamless edge blend |
| `tex_hazard_stripes.png` | `RZ_Tex_HazardStripes_v2` | `117583881463684` | **`128202223197866`** / `rbxassetid://128202223197866` | `RZ_HazardStripes` | **Sprint 3 Direct `image-generator`** + periodic crop & seamless blend |

---

## D. Transparent PNG Decals (`RZ_Decals` across Map, MapTemplate, Lobby, MenuScene)

| File (`assets/images/`) | Display Name | Sprint 2 Old ID | Sprint 3 Active ID / URI | Status / Provenance |
|---|---|---|---|---|
| `decal_grime_streaks.png` | `RZ_Decal_GrimeStreaks` | `121881797867308` | `121881797867308` / `rbxassetid://121881797867308` | Sprint 2 Direct `image-generator` + alpha matte |
| `decal_claw_marks.png` | `RZ_Decal_ClawMarks` | `140277774030489` | `140277774030489` / `rbxassetid://140277774030489` | Sprint 2 Direct `image-generator` + alpha matte |
| `decal_footprints_dust.png` | `RZ_Decal_FootprintsDust_v2` | `82144355084235` | **`108335024089702`** / `rbxassetid://108335024089702` | **Sprint 3 Direct `image-generator`** + black-matte alpha extraction |
| `decal_safety_poster.png` | `RZ_Decal_SafetyPoster_v2` | `117688639097486` | **`104663368971993`** / `rbxassetid://104663368971993` | **Sprint 3 Direct `image-generator`** (text-free vintage poster + outer alpha extraction) |
| `decal_warn_no_noise.png` | `RZ_Decal_WarnNoNoise` | `71881513502145` | `71881513502145` (unchanged) | **Pending regeneration** (quota HTTP 429; kept Sprint 2 asset) |
| `decal_sign_sector0.png` | `RZ_Sign_Sector0` | `117173422318371` | `117173422318371` (unchanged) | **Pending regeneration** (quota HTTP 429; kept Sprint 2 asset) |
| `decal_sign_b7.png` | `RZ_Sign_B7` | `97236623680436` | `97236623680436` (unchanged) | **Pending regeneration** (quota HTTP 429; kept Sprint 2 asset) |
| `decal_sign_engine.png` | `RZ_Sign_EngineRoom` | `72025906266291` | `72025906266291` (unchanged) | **Pending regeneration** (quota HTTP 429; kept Sprint 2 asset) |
| `decal_sign_sonar.png` | `RZ_Sign_Sonar` | `90357291334003` | `90357291334003` (unchanged) | **Pending regeneration** (quota HTTP 429; kept Sprint 2 asset) |
| `decal_sign_archive.png` | `RZ_Sign_Archive` | `112643894901375` | `112643894901375` (unchanged) | **Pending regeneration** (quota HTTP 429; kept Sprint 2 asset) |
| `decal_sign_core.png` | `RZ_Sign_Core` | `138775169637126` | `138775169637126` (unchanged) | **Pending regeneration** (quota HTTP 429; kept Sprint 2 asset) |
| `decal_sign_exit.png` | `RZ_Sign_Exit` | `103716086867986` | `103716086867986` (unchanged) | **Pending regeneration** (quota HTTP 429; kept Sprint 2 asset) |

---

## E. Sprint 3 Industrial Stencil UI Icon Set (256x256 Transparent PNGs, SVG via `rbx-ui-polish`)

All 22 icons are crisp pure-white silhouettes on transparent background, recolored at runtime via `ImageColor3` (Bone `#E6E1D3`, Resonance Cyan `#7FD6E8`, Danger Red `#C8372D`, Ink `#0B0C0D`) and visually checked at 24px and 48px.

| Config Key (`Config.Icons`) | File (`assets/icons/`) | Asset ID / URI | UI Usage |
|---|---|---|---|
| `FlashlightOn` | `icon_flashlight_on.png` | `105241050918609` / `rbxassetid://105241050918609` | HUD Flashlight tile (ON), ControlHints, Loadout header & swatches |
| `FlashlightOff` | `icon_flashlight_off.png` | `119839173412928` / `rbxassetid://119839173412928` | HUD Flashlight tile (OFF) |
| `Lure` | `icon_lure.png` | `75588625616200` / `rbxassetid://75588625616200` | HUD Lure tile, ControlHints |
| `Tuner` | `icon_tuner.png` | `110443171294144` / `rbxassetid://110443171294144` | HUD Tuner tile, ControlHints |
| `Stamina` | `icon_stamina.png` | `125487731779358` / `rbxassetid://125487731779358` | HUD Stamina bar |
| `Noise` | `icon_noise.png` | `95788355868835` / `rbxassetid://95788355868835` | HUD NoisePanel, Settings Audio tab |
| `Crouch` | `icon_crouch.png` | `70810539902162` / `rbxassetid://70810539902162` | ControlHints `[C] CROUCH` |
| `Sprint` | `icon_sprint.png` | `71898046336076` / `rbxassetid://71898046336076` | ControlHints `[SHIFT] SPRINT` |
| `Interact` | `icon_interact.png` | `90320941906969` / `rbxassetid://90320941906969` | ControlHints `[E] INTERACT / HIDE`, Settings Controls tab |
| `Hide` | `icon_hide.png` | `105671784938257` / `rbxassetid://105671784938257` | HUD `Btn_ExitHide` locker exit button |
| `Tape` | `icon_tape.png` | `93633119098603` / `rbxassetid://93633119098603` | Main Menu `ARCHIVE`, HUD ObjectivePanel tape counter |
| `Objective` | `icon_objective.png` | `71990356880493` / `rbxassetid://71990356880493` | HUD ObjectivePanel header |
| `Spectate` | `icon_spectate.png` | `115221189327199` / `rbxassetid://115221189327199` | HUD SpectatorPanel header |
| `Shop` | `icon_shop.png` | `87015630894948` / `rbxassetid://87015630894948` | Main Menu `SHOP`, Lobby `SHOP`, StoreGui header & Store tab |
| `Settings` | `icon_settings.png` | `110688197731208` / `rbxassetid://110688197731208` | Main Menu `SETTINGS` |
| `Squad` | `icon_squad.png` | `86603089174470` / `rbxassetid://86603089174470` | Main Menu `SQUAD` |
| `Ghost` | `icon_ghost.png` | `83283272836558` / `rbxassetid://83283272836558` | Lobby `HAUNT`, Spectator `HAUNT`, StoreGui Phantom Scare tab |
| `Skins` | `icon_skins.png` | `78576097098121` / `rbxassetid://78576097098121` | Lobby `LOADOUT`, StoreGui Loadout tab & headgear items |
| `Play` | `icon_play.png` | `105945039256057` / `rbxassetid://105945039256057` | Main Menu `PLAY`, Lobby `MENU` |
| `Manual` | `icon_manual.png` | `119216954751905` / `rbxassetid://119216954751905` | Main Menu `FIELD MANUAL` |
| `Video` | `icon_video.png` | `80882807699897` / `rbxassetid://80882807699897` | Settings Video tab |
| `Accessibility` | `icon_accessibility.png` | `136995289814760` / `rbxassetid://136995289814760` | Settings Accessibility tab |

---

## F. Store Product & Game Pass Circular Emblems (512x512 PNGs, Uploaded with Products/Passes)

| Store Item | File (`assets/store_icons/`) | Roblox Icon Asset ID | Linked Product / Pass ID |
|---|---|---|---|
| `PhantomScare1` | `store_phantom_scare_1.png` | `96909074901410` | Product `3741690273` |
| `PhantomScare5` | `store_phantom_scare_5.png` | `133653633780263` | Product `3741690288` |
| `FlashlightSkins` | `store_pass_flashlights.png` | `70954766777680` | Game Pass `2114075096` |
| `OperatorHeadgear` | `store_pass_headgear.png` | `116980994484966` | Game Pass `2114309145` |

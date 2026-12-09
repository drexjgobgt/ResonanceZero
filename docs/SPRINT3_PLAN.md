# Sprint 3: Real images v2, icon UI, Robux store (Phantom Scare + skins)

Created 2026-12-08. User request: "udah gw ganti akun antigravity, coba pakai lagi generate imagenya, ui pakai logo senter dll, tambahin fitur robux untuk jumpscare pemain, skin dll".

## Ownership
- **Claude** owns these, and Gemini must not modify them:
  - Forma models: `ServerStorage.RZ_Assets`, `ReplicatedStorage.RZ_Shared.Cosmetics` (new) and `ScareModels`.
  - World dressing: `RZ_Dressing` and `RZ_Decals` (placement).
  - MaterialVariants in `MaterialService` (structure).
- **Gemini** owns everything else: scripts, GUIs, images, products/passes, SoundService, Lighting.
- **Exception:** Gemini may swap image ids in place. That covers `MaterialVariant.ColorMap` and `Decal.Texture` inside `RZ_Decals` when it regenerates an image. It must not move, add or delete parts.

## A. Regenerate images with the new Antigravity account
- Sprint 2 produced 17 images derived with PIL. Regenerate them for real with the image generator, keeping the same filenames:
  - scare_echo_03 and scare_echo_04
  - ui_hud_grunge_panel
  - all tex_* except concrete_wall, concrete_floor and rusted_diamondplate
  - all decal_*
- Upload each as a new Image asset and update `docs/IMAGES.md` with the old and new ids.
- Swap the ids everywhere they are used: the GUI, the MaterialVariant ColorMaps, and the Decal.Texture under `Map.RZ_Decals`, `ServerStorage.RZ_Templates.MapTemplate.RZ_Decals`, `Lobby.RZ_Decals` and `MenuScene.RZ_Decals`.
- Textures must tile seamlessly. Check the edges before uploading.
- Any lettering must be perfectly legible. If it is not, regenerate the image without text and keep it text-free.
- No gore and no blood.

## B. Icon UI
- Generate one consistent icon set at 256px:
  - white silhouette on transparent, chunky stencil or industrial style
  - recolored in Roblox with `ImageColor3` (Bone / accent cyan / danger red)
- Icons needed:
  - Gameplay: flashlight (on and off variants), noise lure, tuner, stamina (running figure), noise/ear, crouch, sprint, interact/hand, hide/locker, tape/audio log, objective/target, spectate/eye
  - Shop and settings: Robux shop bag, settings gear, squad, ghost (Phantom Scare), skins/hanger
- Check every icon at 24px and 48px. Reject icons that are blurry or slop-shaped (extra limbs, mushy edges).
- Put icons on the HUD tiles (FLASHLIGHT / LURE / TUNER / STAMINA / NOISE), the controls hint list, the menu buttons (left of the label) and the settings tabs.
- Keep the antislop rules: contrast ≥ 4.5:1, tap targets ≥ 44px, no em dash, and no icon without a text label where meaning matters.

## C. Robux store
Follow the `roblox-monetization-compliance` skill (`C:\Users\acer\.claude\skills\roblox-monetization-compliance\SKILL.md` plus its vault notes). Policy facts are as of October 2026.

### C1. Phantom Scare (developer products, consumable tokens)
- **Products:**
  - `PhantomScare1`: 1 token, default 25 R$
  - `PhantomScare5`: 5 tokens, default 99 R$
- **Who can send:**
  - Spectators (dead or extracted) during a match, targeting a living teammate. The fiction: a ghost haunting.
  - Players in the Lobby, targeting another Lobby player.
- **Victim protection (mandatory):**
  - A Settings toggle "Allow scares from players", default ON, saved in DataStore settings.
  - The victim's Reduce Flashing setting is always respected: single still fade, no strobe.
  - Cooldown of 90 s per victim. A victim receives at most 3 player scares per round.
  - Purely cosmetic: no noise added, no Echo aggro, no stamina or flashlight effects. No pay-to-win.
- **Flow:**
  - The buyer picks a target in the Phantom Scare panel. The server validates the target (rate limit, cooldown, opt-in, still valid).
  - The server spends 1 token and fires the scare (reuse JumpscareController with variant "Phantom").
  - The victim sees a small caption afterwards: "A phantom haunted you" plus the buyer's display name. This is for transparency, so the scare doesn't read as a game bug.
- **Grants:**
  - Tokens are granted only in the single `ProcessReceipt`, through DataService `UpdateAsync`, with the PurchaseId marker saved in the same write. Return `PurchaseGranted` only after the save succeeds.
  - If the profile is not ready or the save fails, return `NotProcessedYet`.
  - Add a startup assert that every product has a grant function.
  - Keep a purchase log.
  - Tokens are spent server-side only.

### C2. Cosmetic skins (game passes, permanent)
- **Passes:**
  - `FlashlightSkins`: default 149 R$. Unlocks the Military, Vintage and Echo-Touched flashlight skins. Standard is free.
  - `OperatorHeadgear`: default 99 R$. Unlocks the Gas Mask and Hard Hat.
- **Models:** Claude builds them in `ReplicatedStorage.RZ_Shared.Cosmetics`:
  - `Flashlights/FL_Standard`, `FL_Military`, `FL_Vintage`, `FL_EchoTouched`: handheld, welded to the RightHand. Each has a `Grip` attachment and a `Lens` attachment; the SpotLight goes on Lens. An attribute `BeamColor` (Color3) tints the beam.
  - `Headgear/HG_GasMask`, `HG_HardHat`: welded to the Head. Each has a `HeadAttach` attachment.
- **Gemini wires them up:**
  - Equip on every spawn. The server applies cosmetics.
  - The flashlight SpotLight moves from the Head to the held model's Lens attachment (or stays on the Head if the model is missing).
  - Same brightness, range and angle for every skin. Beam tint only.
- **Pass ownership:**
  - One server cache, filled on join with `UserOwnsGamePassAsync`, with retries. An error is never cached as false.
  - The cache updates on `PromptGamePassPurchaseFinished`, confirmed by a server re-check.
- **Persistence:** the equipped choice is saved in DataStore (`equipped = {flashlight, headgear}`).
- **Locker preview:** the 4 Lobby lockers open a "Loadout" panel. The player can preview and equip owned items; locked items show a buy button.

### C3. Store UI
- A SHOP entry in the main menu and a Loadout prompt on the Lobby lockers.
- Prices come only from `MarketplaceService:GetProductInfoAsync`, never hard-coded. If the fetch fails, show "Price unavailable" and disable the buy button.
- No paid random items: no crates and no gacha.
- No fake timers and no fake discounts.
- Create the products and passes through Open Cloud (`open_cloud_invoke`). Load the Studio skill `rbx-open-cloud-usage` first.
  - Universe id: get it from list_roblox_studios / get_studio_state.
  - If you get a 403 or a scope error, STOP and report which permission the user must grant. Do not work around it.
- Write every id into Config.

## Definition of Done
- 0 red errors.
- Phantom Scare tested on 2 clients if possible (Studio Test > 2 players). Otherwise, test the server validation paths in code and say so.
- All skins visible on the character in Play mode, in screenshots.
- src re-exported byte-identical.
- `docs/BUILD_REPORT_SPRINT3.md` including:
  - the compliance checklist from the skill
  - the antislop Delivery Gate
  - the image provenance table
  - the product/pass ids and prices
- Place saved.

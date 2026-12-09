# Sprint 2 — Polish: Menu identity, SFX, Jumpscares, Feature depth

Base: place TeamCreate v13. Read first: `docs/BUILD_PLAN.md`, `docs/DESIGN.md`, `docs/REVIEW.md`, `docs/ASSETS.md`, `docs/BUILD_REPORT.md`.

## Ownership (to avoid Studio write conflicts)
- **Claude (Forma):** `ServerStorage.RZ_Assets`, `Workspace.Lobby.RZ_Dressing`, `Workspace.MenuScene.RZ_Dressing`, `ReplicatedStorage.RZ_Shared.ScareModels`. Also replaces the lobby elevator greybox look and the menu-scene console visuals by adding meshes (no script changes).
- **Gemini:** all scripts, all GUIs, `SoundService`, Lighting, gameplay zones/triggers. Do not delete/move anything inside Claude's folders; reading/cloning is fine.

## A. Menu identity (Gemini, follow DESIGN.md + antislop DURING)
1. Menu list bars: slanted torn-tape bars (rotation 2-4 deg alternating, slight x offsets), idle state has a faint bone brush texture edge; hover = bone brush wipe with ink text (already exists, keep). Use an image only if it is a verified free Creator Store asset or generated via Studio `generate_texture`; otherwise build from Frames + UIGradient transparency.
2. Title block: put the 0.0 Hz waveform directly under the subtitle, left-aligned, same width as the list (it currently floats detached mid-screen). Waveform idle = flat line with rare small blips.
3. Fix Menu -> Lobby lighting transition flash (overexposure for ~1 s).
4. Settings must persist per player (DataStore, see C.5) and Reduce Flashing must gate every flash/strobe in the game.

## B. SFX (Gemini, use skills lihfolk-sfx + rbx-audio-mix; Creator Store free/licensed audio only, record ids)
1. Footsteps: per speed (crouch/walk/sprint volumes + pitch variance), per material (concrete, metal/DiamondPlate, grate), 3D so other players hear them.
2. Underground acoustics: `SoundService.AmbientReverb` or per-zone `ReverbSoundEffect`/`EqualizerSoundEffect` (Map = large concrete room; Lobby = small room; Menu = none).
3. The Echo audio kit (3D, RollOffMode InverseTapered): idle low drone loop on the entity, distant groan one-shots during Patrol, "resonance whine" that rises in pitch with chase intensity, footstep thuds, a capture stinger. Mute everything on the entity when it despawns.
4. Player state audio: heartbeat that speeds up with Echo proximity (2D, local), breathing when stamina < 30%, muffled lowpass (EqualizerSoundEffect) while hidden in a locker.
5. Objective audio: dampener hum that stops/changes when stabilized, relay power-up, phase panel clunk, Act 3 alarm loop + PA voice-less klaxon, exit door hydraulic.
6. Lift descent: cable rumble + metal creaks + radio briefing static burst.
7. UI: hover tick, click, error, countdown beep last 3 s.
8. Mixing: bus volumes from Settings; ducking of Ambience during jumpscares and radio captions; never exceed comfortable loudness (no clipping, stingers <= 0.8).

## C. Jumpscares (Gemini) — anticipation > trigger > fast release, cooldown 45 s per player kept
Design each with: build-up (silence drop / light flicker / audio cue), trigger, release (camera shake + FOV punch, brief vignette), and a Reduce Flashing variant (no white flash, no strobe, softer shake).
1. **Archive glass**: lights die in sequence down the corridor, 1.2 s silence, Echo face (`ReplicatedStorage.RZ_Shared.ScareModels.RZ_ENT_EchoFace`) appears behind the glass for 0.35 s with stinger, lights return.
2. **Locker peek**: while a player is hidden, Echo (server) walks past the locker; client gets heavy breathing + locker vents darken; if the player exits too early within 4 s and the Echo is < 15 studs, it's a chase.
3. **Lights-out corridor (Core hall)**: all lights off 3 s, only flashlight; Echo eyes glimpse at the end of the beam (client-local apparition, not the real entity).
4. **Mimic**: when a player is isolated (> 40 studs from all teammates) in Act 2+, a teammate-like silhouette (dark R15 dummy with no face) stands at a corridor end and calls with a phantom voice; vanishes when lit by the flashlight for 0.5 s.
5. **Capture scare**: Echo face rushes the camera (client-local, 0.6 s) then fade to spectator.
Apparitions are client-local clones of `ScareModels` (Claude provides them; fall back to a clone of the Echo visual if missing).

## D. Feature enhancements (Gemini)
1. **Tuner is useful**: Tuner reading points to the nearest unfinished objective (Hz grows as you face/approach it) and spikes red when the Echo is within 40 studs; a short "ping" key (T) costs +8 noise.
2. **Spectator**: captured players cycle teammates with left/right (mobile buttons too) and see a "CAPTURED" label.
3. **Audio Logs**: collecting a tape plays a short static + shows the transcript in a typewriter caption; Archive in the menu lists tapes unlocked across sessions.
4. **Act 2 twist**: the collapse splits the route; the Resonator zones visibly stutter lights and distort the HUD (already partly) and the Echo becomes faster when noise > 70.
5. **Persistence (DataStore, use roblox-datastore-safety)**: per player `{unlockedTapes, settings, bestTime, runs}`; session-safe load/save with retries, UpdateAsync, BindToClose; no data trusted from the client except settings values clamped server-side.
6. **Act 3 alarm**: red rotating beacons (Hinge-free: tween CFrame), light strobing respects Reduce Flashing.
7. **Noise lure** (G): throw a visible flare/noise maker that physically lands and pulls the Echo there for 6 s.

## Definition of Done
- Full loop playable with 0 red errors; each jumpscare fired at least once in a test with Reduce Flashing on and off; DataStore works in Studio (API access enabled check) or degrades gracefully with a warning.
- `src/` mirror re-exported from Studio so it is byte-identical (no stale copies).
- `docs/BUILD_REPORT_SPRINT2.md`: what changed, new audio ids (with creator), jumpscare specs, DataStore schema, antislop Delivery Gate PASS/FAIL with evidence, known issues.

## E. Image pass (user request, added 2026-12-08)
Owner of image generation is Gemini, using the Antigravity image tool. Source PNGs go in `assets/images/` and ids are recorded in `docs/IMAGES.md`.
- **Jumpscare stills:** Echo found-footage frames plus a Mimic silhouette, layered with the 3D EchoFace rush. Reduce Flashing shows a single fade, no strobe.
- **Diegetic documents:** briefing dossier, tape cards, notes, clipboard and case file. Garbled AI lettering is not accepted. If the lettering is not legible, use a text-free image with a real TextLabel overlay.
- **Textures and decals:** tileable concrete, metal, tiles, foam and hazard surfaces, plus grime, scratch, stencil, poster and footprint decals. Gemini generates and uploads them. **Claude applies them** as MaterialVariants and decals across Map, MapTemplate, Lobby and MenuScene.

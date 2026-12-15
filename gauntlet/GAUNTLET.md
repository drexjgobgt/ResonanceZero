# Resonance Zero Gauntlet Loop: contract

Read this whole file before you write anything. It is the only coordination mechanism between agents.

## The method

Lead (Claude) splits the game into pieces. Each piece has a **builder** (writes code) and a separate **blind critic**
(fresh context, never sees the builder's reasoning). The critic sees unlabeled frames in random order and must pick a
winner. Two gates per round:

1. **Ratchet gate:** candidate vs current best (both are our game, labels hidden). The candidate ships only if it wins.
2. **Bar gate:** our best vs a real reference frame from a shipped horror game. The loop keeps going until our frame
   wins or the owner stops it.

Only the lead touches Roblox Studio (there is ONE Studio instance; parallel writes corrupt it). The lead syncs your
change, plays the game, captures the same fixed shots, runs the critic, and ships winners (git commit + push + place save).

## The game (what you are improving)

Resonance Zero: Roblox co-op acoustic horror, 1-6 players, an underground low-frequency research facility
("SUB-LEVEL ZERO"). A blind monster, **the Echo**, hunts by sound; players keep noise low, calibrate acoustic
dampeners, carry fuse cells, solve panels and escape. A second threat, the **Mimic**, imitates teammates.
Mood: dread, silence, analog equipment, worn concrete and rust. Not sci-fi neon. See `D:\Resonanze Zero\docs\DESIGN.md`.

## Where things are

- Game code: `src/` (Rojo layout). Client: `src/StarterPlayer/StarterPlayerScripts/RZ_Client/`. Server:
  `src/ServerScriptService/RZ_Server/`. Shared: `src/ReplicatedStorage/RZ_Shared/` (Config, UiTheme, AudioIds).
- Reference frames (real shipped games, for genre bar only): `D:\Resonanze Zero\gauntlet\refs\_steam\*.jpg`
  (Amnesia: The Bunker, Alien: Isolation, Lethal Company, R.E.P.O., Content Warning, SCP: Secret Laboratory).
- Our current frames: `D:\Resonanze Zero\gauntlet\captures\<set>\NN_<shot>.png` and `<set>_sheet.jpg`.
  Shots: spawn_corridor, dampener_01, fuse_01, core_room, hall_vista, echo_close (first-person, 1536x640, HUD on).
- Status: `D:\Resonanze Zero\gauntlet\STATUS.md` (lead keeps it current).

## Ownership (edit ONLY your piece's files)

| Piece | Files you may edit |
|---|---|
| P1 atmosphere | `RZ_Client/LightingProfiles.lua`, `RZ_Client/HorrorAtmosphereController.lua` |
| P2 flashlight | `RZ_Client/FlashlightController.lua` |
| P3 echo presence | `RZ_Client/EchoClientController.lua` |
| P4 encounter / jumpscare | `RZ_Client/JumpscareController.lua` |

Need a change outside your files? Do not make it. Write it under "Requests" in your final report.

## Hard rules (a candidate that breaks one is rejected without judging)

- **No camera shake, camera sway, head bob, or FOV kicks.** The owner banned them. Do not add any camera motion.
- Keep `Config.EchoChaseEnabled` and `Config.MimicAttackEnabled` true. Do not touch monetization or prices.
- No new asset uploads and no external URLs. Use Roblox built-ins (Lighting effects, Beams, ParticleEmitters with
  existing texture ids already in the code, Light instances, Highlight, materials) or ids already present in `src/`.
- Respect the existing Reduce Flashing setting (`SetReduceFlashing`): anything that flickers or flashes must calm
  down when it is on.
- Mobile matters: no per-frame allocation storms, no shadows on dozens of lights at once, keep effects cheap.
- Strict Luau style already used in the file (`--!strict` if present, typed locals). Keep public function names and
  signatures; other modules call them.
- Do not use `git add -A`, do not push, do not rebase. Commit only your own files in your own worktree.
- No em dash characters in any player-facing text.
- Do not recreate any specific existing game's characters, art, sounds or look. References teach genre patterns
  (how light falls, how fog reads, how a monster is framed), never things to copy.

## What a builder hands back

1. A commit in your worktree touching only your files, message `gauntlet <piece> r<N>: <what changed>`.
2. A report: what you changed and why, which reference frames informed it (file names), the visible difference you
   expect in which shots, risks, and Requests.
3. Static checks you ran (at least: the file still parses as Luau if a checker is available, `rg` that every
   function you call exists).

## What a critic hands back

JSON only:
`{"ratchet": {"winner": "A"|"B", "margin": 1-5, "why": "..."}, "bar": {"winner": "X"|"Y", "margin": 1-5, "why": "..."}, "gaps": ["specific, visible, fixable differences, most important first"]}`

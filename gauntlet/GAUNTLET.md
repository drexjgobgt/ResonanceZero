# Resonance Zero Gauntlet Loop: contract

Read this whole file before you write anything. It is the only coordination mechanism between agents.

## The method

Lead (Claude) splits the game into pieces. Each piece has a **builder** (writes code) and a separate **blind critic**
(fresh context, never sees the builder's reasoning). The critic sees unlabeled frames in random order and must pick a
winner. Two gates per round:

1. **Ratchet gate:** candidate vs current best (both are our game, labels hidden). The candidate ships only if it wins.
2. **Bar gate:** our best vs a real reference frame from a shipped horror game. The loop keeps going until our frame
   wins or the owner stops it.

There is ONE Studio instance. Since wave 2 builders may use it themselves, but only while holding the lock (see "Playing
the game yourself"). The lead captures the judged shots, runs the critic, and ships winners (git commit + push + place save).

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

## Render path (wave 2, 2026-12-26): READ THIS

`Lighting.LightingStyle` was `Soft` for all of wave 1. It is now `Realistic`: per-pixel local lights, real specular,
real shadows. Every brightness, rim, fill and beam value in the code was tuned against the wrong renderer. Expect hot
spots, leaks on ceilings and crushed areas, and expect local lights to finally work. Older STATUS notes that say
"local lights barely render" no longer apply. Set QualityLevel to Level21 on the Client in each play session.

## Ownership (edit ONLY your piece's files)

| Piece | Files you may edit |
|---|---|
| L light | `RZ_Client/LightingProfiles.lua`, `HorrorAtmosphereController.lua`, `FlashlightController.lua` |
| E echo | `RZ_Client/EchoClientController.lua` (visuals and animation only) |
| J jumpscare | `RZ_Client/JumpscareController.lua`, `EchoLungeStage.lua` |
| H in-match HUD | `RZ_Client/HudController.lua`, `NoiseMeterController.lua`, `ChallengeController.lua` |
| M menu, lobby, queue | `RZ_Client/MenuController.lua`, `QueueController.lua`, `LiftSceneController.lua`, `StoreController.lua` |
| G gameplay, bugs, performance, audio | everything in `RZ_Server/`, `AudioController.lua`, `MovementController.lua`, `CutsceneController.lua`, `SpectateController.lua` |

Shared files (`Config.lua`, `UiTheme.lua`): ask the lead under "Requests". Instances in the place (map parts, meshes,
Lighting children) are the lead's; do not edit them.

## Playing the game yourself

You have the `mcp__Roblox_Studio__*` tools (load them with ToolSearch). `list_roblox_studios` gives the studio_id.
Write code first and look at the existing captures; go into Studio to check it. Sessions are short: 3 to 6 minutes.
**Your Studio session, every time:**

1. `py -3 "D:/Resonanze Zero/gauntlet/tools/studio_lock.py" acquire <piece>` (Bash timeout 600000). TIMEOUT means run
   it again; you keep your place. Touch nothing in Studio without it, not even reads of a running playtest.
2. Stage your file, sending only the diff:
   `py -3 ".../gauntlet/tools/patch.py" <old> <new> <ModuleName> <fromTag> <newTag> --install`
   prints a Luau chunk. Paste it verbatim into `execute_luau` (Edit). First time: `<old>` is the origin/main version,
   `<fromTag>` is `best`, `<newTag>` is your tag (piece plus round, `e1`). Later: patch from your own last tag, with
   `<old>` being the exact file you staged last (keep a copy). A hash mismatch writes nothing.
   Files over about 40 KB of changes: several smaller patches.
3. `start_stop_play` true. Client: Level21, and arm the camera hook in `gauntlet/tools/shots_client.lua`. Server:
   `return require(game.ServerStorage.RZ_Gauntlet.EnterMatch)()` puts you in a match in about 15 s (y about -296).
   `game.ServerStorage.RZ_StudioTest:Invoke(player, cmd, ...)` has more test commands: read `handleStudioTest` in
   `Bootstrap.lua`. `player:SetAttribute("Invulnerable", true)` keeps the Echo from ending your test.
   Set the player attribute `RZ_Shot` = "camX,camY,camZ|lookX,lookY,lookZ" to lock a view, "" to let go.
4. Look with `screen_capture` (Client) and check `get_console_output`. For motion or timing use
   `gauntlet/tools/capture_timed.ps1 -Set <piece>_wip -Seconds N` in the background, then read frames.
   Never use a plain desktop screenshot: the owner's screen is private.
5. Tune live on the Client (set properties, look, repeat) before you write numbers back into the file. That is the
   fast way to good values.
6. ALWAYS finish: stop play, `return require(game.ServerStorage.RZ_Gauntlet.Use:Clone()).install("best")` (Edit), then
   `studio_lock.py release <piece>`. Never call save_place, never publish, never upload.

## Hard rules (a candidate that breaks one is rejected without judging)

- **No camera shake, camera sway, head bob, or FOV kicks.** The owner banned them in gameplay. The jumpscare cinematic (piece J) may move the camera if it restores it exactly.
- Keep `Config.EchoChaseEnabled` and `Config.MimicAttackEnabled` true. Do not touch monetization or prices.
- No new asset uploads and no external URLs. Use Roblox built-ins (Lighting effects, Beams, ParticleEmitters with
  existing texture ids already in the code, Light instances, Highlight, materials) or ids already present in `src/`.
- Respect the existing Reduce Flashing setting (`SetReduceFlashing`): anything that flickers or flashes must calm
  down when it is on.
- Mobile matters: no per-frame allocation storms, no shadows on dozens of lights at once, keep effects cheap.
- Strict Luau style already used in the file (`--!strict` if present, typed locals). Keep public function names and
  signatures; other modules call them.
- Small, targeted changes won far more often than rewrites in wave 1. Keep what already reads well.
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

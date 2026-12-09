# Review #1 (Claude, planner/reviewer) — 2026-12-08

Place saved: TeamCreate version 13.

## Verified in Play (solo Studio, MinPlayers=1)
- Menu boots, Field Manual modal opens. Server + client bootstrap with 0 script errors.
- Enter Lobby -> Ready -> 10 s countdown -> Descending -> Act1 at ~15 s, player in LiftArrival, first-person camera.
- 3 Dampeners -> Act2 (collapse) -> 2 Relays -> Act3 (240 s timer) -> 3 Phase Panels -> exit unlocks -> extraction -> `MatchEnd Victory` end screen.
- Return to Lobby works; second round starts with exactly one Echo (no leaked entity).
- Echo patrols and chases (red chase vignette and tuner distortion observed).
- One earlier run ended in Defeat while the tester stood still near the Core in Act 3: consistent with an Echo capture, not reproduced as a bug.

## Test-harness artifacts (NOT game bugs)
- Studio Assistant `execute_luau` resets `Camera.CameraType` to its pre-call value, leaving the camera Scriptable/frozen. Prompts then measure distance from that frozen camera, so prompts looked "broken" during automated tests.
- `user_mouse_input` / keyboard injection did not reach the client after the first click (no InputBegan at all).

## Fixed in this review
1. RadioCaptionBar overlapped ObjectivePanel (top). Moved to bottom-center (anchor 0.5,1 at y=0.8). Verified by screenshot.
2. Engine selection outline (thick blue glow) appeared on mouse users when modals / end screen opened. `GuiService.SelectedObject` now only set when last input is a gamepad (MenuController x2, HudController x1).
3. Modal close relied on Escape, which the Roblox core menu reserves. Now Backspace / gamepad B, labels changed from "CLOSE [ESC]" to "CLOSE" (4 labels).
4. Forma meshes swapped in (see ASSETS.md): 3 dampeners (StatusCore moved onto the mesh screen so amber -> cyan progress still shows), 6 map lockers + 4 lobby lockers, Core Chamber (orb light moved onto mesh orb), Echo (welded mesh, old box parts hidden, particles + core light kept), lift gate at LiftArrival, 24 acoustic wall panels in Engine/Sonar/Archive/Core rooms. Applied to both `Workspace.Map` and `ServerStorage.RZ_Templates.MapTemplate`.

## Open items (next sprint)
- Human playtest with real keyboard: hold E timings, crouch/sprint noise feel, hide in locker.
- Menu identity: list bars are plain rectangles; DESIGN.md asks for slanted torn-tape bars + brush texture at rest. The floating dashed waveform under the title sits detached mid-screen.
- Menu 3D scene reads as black void + cyan slabs; needs the Forma Core/console dressing and a key light.
- Lobby: brief overexposure flash during Menu -> Lobby lighting transition; elevator in lobby still greybox (Forma gate too tall for 18-stud ceiling at that width).
- Multi-client test (4-6 players) via Studio Test > Clients.
- `Lighting.Technology` must be checked by hand (MCP cannot read it).
- `src/` mirror was not byte-identical to Studio before this review (line offsets); the 3 fixes above were applied to both.

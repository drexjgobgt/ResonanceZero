# Gauntlet status (lead updates this every round)

Baseline: `captures/base_r1` (commit cc0371e, flashlight ON). `base_r0` had the flashlight OFF and is not used for judging. Lead's own notes on baseline, not a critic verdict:
- Corridors already read well (grime, signage, practical lamps).
- Dampener room nearly black; flashlight beam barely registers on walls.
- Core room shows an overblown white bloom disk filling a quarter of the frame.

| Piece | Round | Builder | Ratchet (cand vs best) | Bar (best vs ref) | Shipped |
|---|---|---|---|---|---|
| P1 atmosphere | r1 | Gemini Neon, acct 2 (27bf4f5) | LOST, margin 3 (haze and fill washed frames flat) | lost 5 | no |
| P1 atmosphere | r2 | same (75c15d0) | LOST, margin 3 (overcorrected: crushed black, neon killed) | lost 5 | no |
| P1 atmosphere | r3 | same (e4f27ac) | WON, margin 2 (cooler grade, deeper shadows, still readable) | lost 5 vs Alien: Isolation | yes: 75127fd |
| P1 atmosphere | r12 | same (055e30d) | WON, margin 3 (03 red/cyan practicals bloom again, deeper shadows, cool-vs-warm grade; strongest in 03/04) | lost 5 vs Alien: Isolation (no volumetric shafts, flat 01/02) | yes: see git log |
| P1 atmosphere | r11 | same (492e9a7) | WON, margin 1 (00/01/04 more readable, fuller practical glow; 03 red console panels went flat and unlit) | lost 5 vs Alien: Isolation (no volumetric haze, muddy ambient) | yes: see git log |
| P1 atmosphere | r10 | same (f06b033) | LOST, margin 3 (overcorrected r9 into crushed black: 00 corner, 04 mid-ground void, 01 lamps dead) | lost 5 | no |
| P1 atmosphere | r9 | same (2ed9190) | LOST, margin 3 (global ambient lift washed walls and corridors into flat midtones, worst in 00/03/04) | lost 5 | no |
| P1 atmosphere | r8 | same (3012718) | WON, margin 3 (keeps walls, shelving and corridor readable where r7 crushed 03/04 to black; 00 black in both) | lost 5 vs Alien: Isolation (flat fill in 02, floating fixtures) | yes: 9019640 |
| P1 atmosphere | r7 | same (3475445) | WON, margin 3 (warm pools carve the hall vista out of black; signs no longer sticker-white; 02/03 ties; beam shafts never rendered) | lost 5 vs Alien: Isolation (no haze) | yes: 71318b7 |
| P1 atmosphere | r6 | same (8cf3f46) | WON, margin 2 (sconce bloom in 01, red/cyan bounce in core 03; 00/02/04 near ties) | lost 5 vs Alien: Isolation (no haze, blown slabs) | yes: 7c18830 |
| P1 atmosphere | r5 | same (e1b8ff9) | WON, margin 3 (less flat fill, warm amber pendants vs cool fluorescents, fuse lantern pool) | lost 5 vs Alien: Isolation (no haze or light shafts) | yes: 862091b |
| P1 atmosphere | r4 | same (7a52815) | LOST, margin 3 (crushed the dampener room to black; other shots only barely ahead; shot 05 not comparable) | lost 5 | no |
| P2 flashlight | r1 | Gemini Neon, acct 3 (f93cc54) | WON, margin 1 | lost 5 | yes: 3bf7552 |
| P2 flashlight | r2 | same (0984823) | WON, margin 4 (BasePart host, core room readable) | lost 5 | yes: e9b5148 |
| P2 flashlight | r3 | same (8393527) | LOST, margin 2 (18 deg disc read weaker at range) | n/a | no |
| P2 flashlight | r6 | same (39017df) | LOST, margin 1 (indistinguishable; see render note) | lost 5 | no |
| P2 flashlight | r5 | same (a89fa17) | LOST, margin 1 (indistinguishable: SpotLight Brightness clamps at 40) | lost 5 | no |
| P2 flashlight | r4 | same (aa3ee18) | WON, margin 2 (brighter defined hot spot, better material reveal, darker edges) | lost 5 vs Amnesia: The Bunker | yes: 3f45b88 |
| P3 echo presence | r1 | Gemini Neon, acct 2 (863ede1) | LOST, margin 3 (outline and rings read as debug UI) | lost 5 | no |
| P3 echo presence | r2 | same (803ab4b) | WON, margin 2 (glowing face, bloom, darker contrast) | lost 4 vs SCP: SL | yes: 81f6af6 |
| P1 lighting | r15 | same (8e99732, r13 plus r14's dampener sconce pools and body keys only) | WON, margin 2 (01 dampener lit and readable; other shots tie r13) | lost 5 vs Alien: Isolation | yes: see git log |
| P1 lighting | r14 | same (7074265, sconce pools restored, workshop re-keyed dark) | LOST, margin 1 (01 dampener now lit and readable, but 02 workshop crushed black with a flat grey bench) | lost 5 vs Alien: Isolation | no |
| P1 lighting | r13 | same (0e5eeb5, soft-glow volumetric beams, warm dampener key, teal shadow base, grazing rims) | WON, margin 2 (legible steel-blue shadows and depth in 00/03/04; sconce pools lost in 01, workbench over-lifted in 02) | lost 5 vs Alien: Isolation | yes: see git log |
| P3 echo presence | r15 | same (d7d95f9, surgical: softer elbows, curled tapered claws, foot contact shadows) | WON, margin 2 (canted head, asymmetric crooked clawed arms read alive in 00/01; side shot turned away) | lost 5 vs SCP: SL | yes: see git log |
| P3 echo presence | r14 | same (dc86f27, r12 value range, gill slits replace waveform, thicker legs) | LOST, margin 4 (stiff 90 degree arm bends, blocky puppet face with square cutouts, flat bright grey; critic now praises r12's cyan waveform and mist) | lost 5 vs SCP: SL | no |
| P3 echo presence | r13 | same (38de47f, warm charred flesh, cyan removed, curved limbs, low crouch) | LOST, margin 4 (warm-dark body vanished into crushed black in all 3 shots) | lost 5 vs SCP: SL | no |
| P3 echo presence | r12 | same (92ff416, geometry round: sculpted skull, tapered limbs, jointed fingers) | WON, margin 3 (hollow eyeless face cavity and craggy silhouette beat the oval head and zigzag grin; slab torso, plank fingers, cyan LED spine dots remain) | lost 4 vs SCP: SL | yes: see git log |
| P3 echo presence | r11 | same (fcf6c56) | LOST, margin 3 (new striped/blotchy wrap read as camo ragdoll; legs vanish into black) | lost 4 vs SCP: SL (mannequin limbs, oval head, paddle hands) | no |
| P3 echo presence | r10 | same (35d0be6) | LOST, margin 4 (pale self-lit albedo read as a white plaster mannequin; ball joints and cylinder limbs exposed) | lost 5 vs SCP: SL (cylinder limbs, egg head, zigzag slit) | no |
| P3 echo presence | r9 | same (3b373eb) | LOST, margin 4 (dark matte leather vanished into crushed black; unreadable grey smudge) | lost 5 | no |
| P3 echo presence | r8 | same (babed2a) | WON, margin 3 (recessed emissives, darker body, organic stalking pose; 90 degree elbow and bright claws still rigid) | lost 4 vs SCP: SL (neon decals, mist halo, marbled wrap) | yes: 958a38e |
| P3 echo presence | r7 | same (f3acfd8) | LOST, margin 4 (new anatomy parts floated loose: horseshoe head, scattered spheres) | lost 5 | no |
| P3 echo presence | r6 | same (4e01caa) | WON, margin 4 (r3 look with r5 pose reads in the dark; shipped Echo vanished to black in 00/01) | lost 4 vs SCP: SL (neon decals, stiff stance) | yes: bf9a702 |
| P3 echo presence | r5 | same (61c2957) | LOST, margin 3 (pose now shows, but plain Leather read as smooth clay mannequin; r3's mottled ribs and claws won) | lost 5 vs SCP: SL | no |
| P3 echo presence | r4 | same (0152ef7) | LOST, margin 2 (dark flesh read as grey clay, face slit lost its menace, hunch pose never showed) | lost 5 | no |
| P3 echo presence | r3 | same (453aae3) | WON, margin 2 (light sculpts the body; albedo now too pale) | lost 5 vs SCP: SL | yes: 39dd803 |
| P4 encounter | r1 | Gemini Neon, acct 3 (23e97ca) | WON, margin 4 | lost 5 vs Alien: Isolation | yes: 68edca7 |
| P4 encounter | r2 | same (d86c5a6) | LOST, margin 4 (3D head read as a toy in the dark) | lost 5 | no |
| P4 encounter | r13 | acct 1 (3913adc, r7 base + jaw snap/lunge, irregular flicker, collapse aftermath) | LOST, margin 3 (stayed monotonously cyan in 00-03 without r7's crimson beat-01 strobe; red bottom-center overlay obscured teeth and clipped at bottom border; smear banding in 04-05) | lost 5 vs Alien: Isolation | no |
| E Echo | W2 r2 | Opus 5.6 (2a7089d, organic 16-part model, asset 127527101878363, rig v4) | WON, margin 5 (next: mouth and jaw read, taller, chase lean, rim light, sound cue) | lost 4 vs Amnesia: The Bunker | yes: place v327 |
| G gameplay/bugs | W2 r2 | Opus 5.6 (136226b, tested with 2 clients) + lead fixes for the second review (no prompt without a writable profile, longer lease wait, revive unavailable state) | second review: all fixes confirmed, SHIP AFTER FIXES, fixes applied; solo capture x3, elimination and mock revive pass | n/a | yes: place v327 |
| G gameplay/bugs | W2 r1 | Opus 5.6 (b770d30, 10 modules; full solo run played) | code review: SHIP AFTER FIXES (final save lost after 5 s, extracted decoy, teammate body blocks capture, 5 lower), sent back as r2 | n/a | no |
| H HUD/calibration | W2 r2 | Opus 5.6 (3736214, countable lives, danger trace, fuse row, phone sizes) + lead: quiet shield tag, status line, full dimmer | WON, margin 3, all 6 shots (next: phone tool keys and hint placement, physical character) | lost 2 vs Lethal Company | yes: place v330 |
| E Echo | W2 r4 | Opus 5.6 (29375e2, sprint at the player, lit face in chase and grab, fixed rest poses so the body can no longer detach from its root) | WON, margin 2, 3/5 shots (next: arms reach at the camera, near and side views too dark, metallic skin) | lost 4 vs Alien: Isolation | yes: place v371 |
| M Menu/lift | W2 r4 | Opus 5.6 (cbf458c, dry-skinned Echo in the ride, floor sign and SIGNAL LOST monitor in view, lobby shadows off during the ride) | WON, margin 4, 5/6 shots (next: creature over-bright at impact, subtitle over the noise gauge, off-centre lobby spawn camera) | lost 5 | yes: place v379 |
| J Jumpscare | W2 r3 | Opus 5.6 (e15a669, j12: no tooth covers, wetter lit face, both hands) | WON, margin 4, 8/8 frames (next: finer head mesh, bite past the frame, separate skin and tooth shine) | lost 4 | yes: place v379 |
| L Lighting | W2 r3 | Opus 5.6 (501f9f1, l3rf: wall lamps for depth, housed tubes, soft core halo, dampener panel lights) | WON, margin 7, 5/5 shots (next: green fuse spill too saturated, dim core exit, crushed blacks, warm glows with no fixture) | lost 9 vs Still Wakes the Deep | yes: place v385 |
| E Echo skin | W2 r5a | matte roughness map 129344908322562 on the hunting and lift Echo (owner approved; not blind judged, checked side by side in game) | n/a | n/a | yes: place v385 |
| L Lighting | W2 r4 | Opus 5.6 (8bcfb6e, l4e: warm route layering, matched fuse glow, fixes retired lights coming back after the lift ride since v379) | WON, margin 5, 4/5 shots against r3 as designed (next: tube housing in 04, detached blobs in 00, crushed blacks in 03) | lost 8 vs Amnesia: The Bunker | yes: place v401 |
| H HUD | W2 r3 | Opus 5.6 (5fa7c93, r3h6: analogue noise meter, lamp and fuse icons, bigger phone slots) + lead fix 870572778 (interaction card stuck on screen after a capture) | WON, margin 7, 7/7 shots | lost 7 vs Amnesia: The Bunker | yes: place v401 |
| E Echo | W2 r5e | Opus 5.6 (f608bcd, r5e2: hands held low in the chase, matte skin) | WON, margin 6, 5/5 shots (next: blunt thick fingers, stiff upright pose at distance) | lost 8 | yes: place v418 |
| J Jumpscare | W2 r4b | Opus 5.6 (bf28d70, j18: matte skin) + lead fix 574810614 (act title drew over the scare; hide by Visible, owners hide after a wait) | WON, margin 6, 7/8 frames (next: new head mesh waiting for owner OK, throat depth) | lost 9 | yes: place v418 |
| H HUD | W2 r4 | Opus 5.6 (ffae7c6, r4h3) + lead fix (SIGNAL LOST at 0 lives) | WON, margin 5, 8/8 shots | WON 3 vs Lethal Company (field note card frame only) | yes: place v418 |
| H HUD | W2 r4b | Opus 5.6 (ad67d4e, r4b2: flat lock bar until matched, fuse icons, framed match dial, larger phone meter) | WON, margin 4, 5/5 shots (next: panel as hardware, empty fuses clearly empty, ABORT apart; band lock not replayed yet) | lost 7 vs Amnesia: The Bunker | yes: place v418 |
| M Menu/lift | W2 r5 | Opus 5.6 (8d95669, ride only switches off lobby lamps, even barrier bands, larger console text, lobby framing) | LOST, margin 2 (won 02, 07, 08; lost the menu shadow, impact face, blue window sill), sent back as r6 | lost 9 vs Still Wakes the Deep (lift hall, flat glowing blocks) | no |
| H HUD | W2 r5 | Opus 5.6 (be58201, r5c: scope bezel and glass, cream match dial, hollow empty fuses, ABORT apart, larger phone labels) | WON, margin 6, 6/6 shots (next: keycaps with depth, stronger matched moment, larger small text) | WON 2 vs Lethal Company (idle frame only) | yes: place v423 |
| M Menu/lift | W2 r6 | Opus 5.6 (824d1a8 with M6.lua: housed lamps and call panels in the lift hall, wide menu shadow, black shaft, 44 px console keys) | WON, margin 6, 5 shots and 4 ties (next: sign in frame from every spawn, sparks and shards, shaft detail, panel covers the player on phone) | lost 8 vs Still Wakes the Deep | yes: place v431 |
| H HUD | W2 r6 | Opus 5.6 (9e3dea4, r6h3: raised keycaps, LOWER/RAISE plates, clear matched state) + fix: tuning keys no longer walk the player | WON, margin 6, 4 shots and 2 ties (next: dead NOT MATCHED bar, light the right keys, ESC also opens the Roblox menu) | lost 2 vs Lethal Company | yes: place v431 |
| M Menu/lift | W2 r7 | Opus 5.6 (2f1ac4d with M7.lua: painted lane and floor lamps to the lifts, lobby clears the view, new phone lift panel) | WON, margin 3, but the new ride scene regressed and is held at r6 (next: lower body, window edges, facing) | lost 3 vs Content Warning | partly: place v441, LiftSceneController stays r6 |
| H HUD/calibration | W2 r7 | Opus 5.6 (58620c1: dead NOT MATCHED slot, advised keys lit, hardware look for Act 2 and 3 panels, gamepad X fix in the Act 2 panels) | WON, margin 3 (next: tone keys darkest although they are the next action, blocker text dim, LOCK HIT accent) | lost 2 vs R.E.P.O. | yes: place v441 |
| L Lighting | W2 r5 | Opus 5.6 (c6d873d with L5.lua: dampener service panels, archive boxes, housed lamps, lamp over the junction sign) | WON, margin 3 (next: flat concrete slab in 00, no focal point at the corridor end, blank consoles, core walls crushed) | lost 5 vs Alien: Isolation | yes: place v441 |
| E Echo | W2 r6 | Opus 5.6 (2facbe2: hunched patrol and listening pose), judged on the old meshes; new hips and slim hands (ECHO_V04.lua) added on install | WON, margin 3 (next: head merges with chest at distance, elbows, knee cap opens in a deep bend) | lost 4 vs SOMA | yes: place v441 |
| J Jumpscare | W2 r5 | Opus 5.6 (new scare head and jaw, own maps, ECHO_V04.lua) | WON, margin 4, all 4 frames, judged after the save (next: throat depth, mouth hotspots, palate, eye area) | WON 2 vs Lethal Company, one frame each, ours was the bite against a quiet frame | yes: place v441 |
| E Echo | W2 r5 | Opus 5.6 (57c8618, r5d) | won by 2, 3/5 shots, HELD: chase pose reads as waving; r5e in progress | lost 8 vs Alien: Isolation | no |
| M menu/lobby/lift | W2 r3 | Opus 5.6 (153f4ce, lit Echo at the glass, lift reacts, solid gate bars, bigger warning) plus lead fix: menu and lift pick the full body by name | WON, margin 4, 6/6 shots (next: frame rate, one joined fracture, less glossy skin, menu shadow) | lost 4 vs Still Wakes the Deep | yes: place v362 |
| J jumpscare | W2 r2 | Opus 5.6 (a207350, lit first frame, lunge, red bite, forearms, corridor hint, tooth covers) | LOST, margin 2 (tooth covers look like plastic pegs, peak hidden by the card; r1 keeps frames 2 to 5) | lost 4 vs Amnesia: The Bunker | no |
| E Echo | W2 r3 | Opus 5.6 (1b47929, taller stance, chase lean and reach, listening claw, streaming re-rig fix) | WON, margin 3, 4/5 shots (next: run at the player, bent knees, head tilt at distance, less glossy skin) | lost 4 vs Amnesia: The Bunker | yes: place v354 |
| M menu/lobby/lift | W2 r2 | Opus 5.6 (28ff813, real Echo in menu doorway and at the lift window, moving shaft, filled START) | WON, margin 5, 6/6 shots (next: cracks read as a web, Echo needs key and rim at the glass, lift must react to the hit) | lost 4 vs Still Wakes the Deep | yes: place v344 |
| L light | W2 r2 | Opus 5.6 (74e629a, sourced lamps, haze, dampener key and rim; 229 to 193 lights on) | WON, margin 3, 5/5 shots (next: walls and exits too dark, unsourced cyan spot, orb reads as UI) | lost 4 vs Alien: Isolation | yes: place v344 |
| J jumpscare | W2 r1 | Opus 5.6 (0a70ce2, sculpted 3D Echo with jaw, neck snap and claws on a dark stage) | WON, margin 4 (next: face lit by 120 ms, real lunge and bite past the frame, detached hands, empty black) | lost 3 vs Amnesia: The Bunker | yes: place v340 |
| H HUD/calibration | W2 r1 | Opus 5.6 (281a7cc, needle gauge, heartbeat trace, boxless HUD, scope panel, 44 px keys) | WON, margin 4 (next: lives not readable, no danger cue at high noise, fuse row confusing, small phone text) | lost 2 vs Lethal Company | yes: place v316 |
| L light | W2 r1 | Opus 5.6 (f3f2501, retune for Realistic: fakes removed, 405 to 363 lights, map shadow casters 19 to 3) | WON, margin 2 (walls and props read, no floating blobs; next: tighter pools, emissive lamps, machine shadow, haze) | lost 5 vs Alien: Isolation | yes: place v316 |
| M menu/lobby/lift | W2 r1 | Opus 5.6 (c7f22c9, corridor menu with figure, one filled PLAY, lift windows and impact silhouette) | WON, margin 4 (next: real Echo model for the figure, lobby overexposed, START weak, subtitles cut off) | lost 5 vs Still Wakes the Deep | yes: place v316 |
| P1 render | W2 | lead: LightingStyle Soft to Realistic (place property, not in src) | WON, margin 2 (real pools, falloff, specular; loses on crushed blacks and detached blobs, retune is W2 L r1) | lost 4 vs Alien: Isolation | yes: place v296 |
| P4 encounter | r12 | acct 1 (deda622, dark 3D silhouette 0-250 ms, opaque cut, no radial lines) | LOST, margin 3 (200 ms beat whiffs: dark wall, tiny eye dots; 01-05 tie r7) | lost 5 vs Alien: Isolation | no |
| P4 encounter | r11 | acct 1 (e453268, hybrid: 3D lunge 0-250 ms into r7 2D skull) | LOST, margin 4 (3D opening over-exposed: white blocky head, red square mouth; alpha-bleed speckles, 1px radial lines, rotated seam at 950 ms) | lost 5 vs Alien: Isolation | no |
| P4 encounter | r10 | acct 1 (db09258, sculpted head, chiaroscuro, crimson strobe, bite recoil) | LOST, margin 5 (stacked grey slabs, no readable eyes, frames mostly black, empty aftermath; next: hybrid 3D lunge into the 2D skull) | lost 5 vs Alien: Isolation | no |
| P4 encounter | r9 | acct 1 (9638a5d, 3D lunge + jaw, close lights, scare camera) | LOST, margin 4 (escalation and jaw now read; primitive oval head, flat black eye/mouth discs, flat frontal light, wall screen steals focus) | lost 5 vs Alien: Isolation | no |
| P4 encounter | r8 | Gemini Neon, acct 1 (6fffbec, NEW 3D approach: real Echo clone lunges in-world) | LOST, margin 5 (head small, static and crushed black; flat white zigzag mouth; hard cut to empty black) | lost 5 vs Alien: Isolation | no |
| P4 encounter | r7 | same (dbc0173, hook 6ce2a73) | WON, margin 3 (both eyes stay framed at 950 ms, clean ember-eye aftermath card; first captured at 5x time scale) | lost 5 vs Alien: Isolation (flat 2D skull, neon veins) | yes: see git log |
| P4 encounter | r6 | same (6b1db2d) | LOST, margin 3 (zoom cap froze the motion 02-04; first trigger rendered no skull) | lost 5 | no |
| P4 encounter | r5 | same (9b1804f) | WON, margin 3 (face lands at 200 ms, tighter canted peak; static hold 200-350 ms, over-zoom crops an eye at 950+) | lost 4 vs Alien: Isolation (flat 2D skull) | yes: d967898 |
| P4 encounter | r4 | same (f0d6580) | LOST, margin 4 (flat geometric face overlays read as cartoon; r3's red/cyan bloom kept) | lost 5 | no |
| P4 encounter | r3 | same (9c0c436) | WON, margin 4 (red lunge flash, full bleed, closer push, clean aftermath) | lost 4 vs Alien: Isolation (reads as 2D overlay) | yes: 2e05e86 |

Render note (2026-12-15): in Studio play, local lights barely render. A Brightness 10 SpotLight 3 studs in front of the camera adds under 1 luma to a wall 10 studs away, and disabling all three flashlight lights changes nothing. Lighting carries RBX_LightingTechnologyUnifiedMigration; MCP cannot read Lighting.Technology. Flashlight rounds are paused until the render path is confirmed.

Capture switch (2026-12-15): Studio was reopened maximised, so frames from base8 / p3_best8 on are 1550x654 via PrintWindow (works when Studio is covered). Do not mix with older sets.

Render quality: Studio resets QualityLevel to Automatic on restart (no bloom, weak local lights). Set Level21 on Edit and on Client each session before capturing. Sets base8, p1_r8, p3_best9, p3_r7, p4_best6, p4_r6 were taken at Automatic (fair within each round).

Scare capture (2026-12-15): PrintWindow gets about 2 fps of Studio at Level 21, so it cannot resolve the 200 to 950 ms scare beats. P4 r6 lost on "frozen motion 02-04", which was most likely this artifact. Fix: a Studio-only `RZ_ScareTimeScale` attribute on the LocalPlayer slows the whole sequence (r5 hook 64c60b1, r7 hook 6ce2a73); capture at scale 5 and pick at 5x offsets. `capture_timed.ps1 -Fast` (screen copy) only keeps frames while Studio is the foreground window and saves nothing otherwise.

Shot 05 (echo_close) frames the Echo wherever it roams, so it is not comparable between sessions; drop it from P1/P2 packets.

Capture method since P1 r2: `tools/capture_timed.ps1` records timestamped frames while the Studio rig
(`ServerStorage.RZ_Gauntlet.ShotsServer` / `ShotsEcho`) logs when each shot goes live; `tools/pick_timed.py`
and `tools/pick_scare.py` pick the matching frames. Each arm is captured in a fresh Play session with a full
flashlight battery, after the act title card fades. Best and candidate always differ only in the piece judged.

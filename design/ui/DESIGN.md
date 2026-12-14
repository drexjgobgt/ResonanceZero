# Resonance Zero: UI direction v3 (horror pass)

Owner direction (2026-12-14, transcribed, not invented): the v2 "Refined" UI reads as cartoonish and generic, and
the horror mood is lost. Combine three horror styles (damaged facility terminal, analog found-footage, paper archive)
without it looking strange. No UI may collapse or overlap. Never show too much UI at once. Simplify anything busy.

This file supersedes the look sections of `IMPLEMENTATION_SPEC.md` (v2). The v2 hard rules, file ownership and
API names in that file still apply unless this file says otherwise.

## Design Read
Reading this as: in-game UI of a co-op stealth horror game, for players who must read it under stress, in a
"damaged Sector 0 facility terminal" language with analog-tape and paper-archive layers. Dial ENERGY 1 / RHYTHM 2 / MOTION 1.

- ENERGY 1: quiet, sparse, dark. Fear comes from what is missing, not from decoration.
- RHYTHM 2: one consistent terminal system, broken only by the two context layers below.
- MOTION 1: almost static. Motion is reserved for danger (short glitch, 0.15 to 0.4 s) and state changes (fades).
  Nothing loops for decoration. Every glitch honours the existing reduce-flashing setting and GuiService.ReducedMotionEnabled.

## The three styles, each with its own place (this is what keeps the mix from looking strange)
Never mix two layers inside one panel. A screen uses the base layer, plus at most one context layer.

1. **Base: facility terminal.** Everything by default: HUD, minigames, lobby, queue, store, menu, settings.
   Flat near-black panels, sharp corners (radius 2 px; 0 on full-screen bars), 1 px hairline stroke, no gradients,
   no drop shadows, no raised "button housing", no glossy highlight strips, no grunge textures on panels.
   Text: pale bone. Data and labels: RobotoMono. Headings: one condensed heading face (see Type).
2. **Analog layer: found footage.** Only when the game is in a bad state: Echo in danger radius, downed / SIGNAL LOST,
   spectating a teammate, cutscenes, jumpscares, end screen intro. Looks like a camcorder feed: thin white
   corner brackets, a small `REC` dot + timecode (mono), one short tracking-line glitch when the state starts,
   faint scanlines on the overlay only (never on panels). Disappears when the state ends.
3. **Paper layer: archive.** Only on reading surfaces the player opens on purpose: notes/tapes, archive, field manual
   and the one-time minigame tutorial card, the post-match report. Aged off-white paper card, dark ink text in a
   typewriter face, one red stamp (CLASSIFIED / RECOVERED / FAILED) where the content warrants it. No paper in the HUD.

## Palette (2 core + 2 functional accents; R-29)
| Token | Hex | Use |
|---|---|---|
| Bg | #0A0B0C | backdrops, recessed tracks |
| Panel | #111315 at 0.12 transparency | every panel and button body |
| PanelHi | #1A1D20 | hover / selected fill |
| Stroke | #2B3035 | hairlines |
| Bone | #D8D3C8 | primary text, icons |
| Muted | #858B91 | secondary text (>= 4.5:1 on Panel) |
| Signal | #8CCFD2 | the identity accent: 0.0 Hz, your progress, objective direction, "locked/ok". Sparse. |
| Danger | #B8222F | strokes, fills, bars: lives lost, Echo near, high noise, fail, abort, close. Only when something is wrong. |
| DangerText | #E0525E | any red TEXT (AA 4.65:1 on Panel). Never put #B8222F text on a panel. `Palette.Crimson` is an alias of this. |
| Paper | #CFC6B2, Ink #24211C, Stamp #9C1F24 | paper layer only |

Retire: teal gradients, DeepTeal fills, amber (mimic drift uses Signal with a flicker instead), violet/moss.
Primary buttons are NOT filled with colour. Primary = Panel fill + Bone 1 px stroke + Bone text; hover = PanelHi.
Danger button = Panel fill + Danger stroke + Danger text. Selected state = 2 px Signal bar on the left edge is FORBIDDEN
(slop pattern); use a full 1 px Signal stroke instead.

## Type
- Heading: `Oswald` (Roblox family, SemiBold), uppercase, letter spacing default. Reason: condensed stencil-like
  signage of an industrial facility. Fallback Enum.Font.Oswald.
- Data / labels / keycaps / timers / prices: `RobotoMono` Medium. Reason: terminal readouts.
- Body copy (tutorial lines, descriptions): `BuilderSans` Regular, sentence case.
- Paper layer only: `SpecialElite` (typewriter).
- Title of the game on the main menu: SpecialElite or Oswald, decided by the menu agent, not Merriweather.
- No em dash (U+2014) anywhere in UI text (R-02). Use a colon, comma, period or parentheses.
- Minimum text 14 px at phone size, 12 px desktop. Contrast AA (R-25).

## Icons
Replace the Intelfy "Refined" pack icons (gradients, outlines, chunky shapes = the cartoon look).
New set: flat single-colour white line icons, 1.5 px stroke at 24 px design size, square caps, no fills except
where needed for meaning (heartFull), exported PNG 128x128 transparent, tinted in-engine with ImageColor3 (Bone /
Muted / Danger / Signal). Same 23 keys as v2 so callers keep working. Flashlight skins can stay distinct by
silhouette only. If an icon adds nothing next to its text label, drop the icon (R-04).

## Composition rules: less on screen
- One focal point per screen. At most ONE modal at a time; opening a modal hides HUD hints and toasts.
- HUD at rest shows only: lives (top-left, compact), one-line objective (top-centre, mono, max 2 lines), noise meter
  (bottom-left), hotbar (bottom-centre). Everything else is conditional:
  - stamina: only while not full, fades out 1.5 s after it refills;
  - act timer: folded into the objective line as `ACT I  04:12`, no separate panel;
  - controls hint panel: first 20 s of a player's first match, or while the player holds the hint key; never permanent;
  - tip banners, radio captions, toasts: a single queue, one visible at a time, bottom-centre above the hotbar.
- Minigame card: header (title + ABORT), one goal line, the instrument, one primary action. Remove the duplicate
  status strip text, the second instruction line and the footer hint row; put keycaps on the buttons they trigger.
  The tutorial is a paper card shown once per minigame kind per session (HELP reopens it).
- Store / menus: one column of choices, no decorative header icon tiles, no "RARE" capsule unless it changes the price.
- No collapse: no text clipping, no overlaps, no element outside the safe area, at 1280x720, 1920x1080 and phone
  landscape (UiScale min 0.64). Long strings shrink (UITextSizeConstraint min) then truncate; they never overflow.

## Antislop checklist for every agent (subset of the Delivery Gate that applies to Roblox UI)
- No gradients, glow, drop shadows or pill shapes without a written reason in a code comment (R-01, R-11, R-12, R-13).
- No coloured left stripe on cards/rows/banners (slop pattern). Banner = hairline box + text.
- No badge capsules without a real status (R-09). No generic sparkle/star icons (R-04).
- No uppercase wide-tracking labels as decoration; uppercase only for headings and keycaps (R-06).
- Every button does something; no dead controls (R-26). Gamepad selectable with a visible selection
  (GuiService SelectionImageObject = 1 px Bone stroke frame) (R-32). Touch targets >= 44 px (R-03).
- Every data view has empty / loading / error text where data can be missing (R-27): store prices loading,
  queue empty, spectate with no teammates.
- No invented numbers or claims in UI copy (R-17, R-36).

# Resonance Zero — UI Direction (from the owner's 4 reference images)

Source: owner-supplied references (gameplay HUD screenshot, grunge PAUSE menu, sunset main menu with brush-highlighted PLAY, dark settings panel with left tabs). This file transcribes that direction; it is data, not a style invented by the agent.

## Identity
- Product: co-op acoustic horror, 4-6 players, underground low-frequency research facility. The UI is a technician's worn field kit: ink, paper tape, stencil, scratched metal.
- Mood: dread, silence, analog equipment. Not sci-fi neon.

## Palette (2 core + 1 accent)
- Ink: near-black `#0B0C0D` panels at 70-85% opacity (dark translucent like the settings reference).
- Bone: off-white `#E6E1D3` for text and brush-stroke highlights (the white brush behind PLAY / BACK TO WINDOWS).
- Accent (single, sparing): resonance cyan `#7FD6E8`, used ONLY for the `0.0 Hz` motif, the noise/tuner waveform, and the focused/selected item. Danger red `#C8372D` is reserved for Act 3 alarm / capture state, not general UI.

## Typography
- Display / menu items: a condensed, slightly distressed serif-or-stencil feel (references use grunge caps). Roblox built-ins: try `Enum.Font.SpecialElite` (typewriter, field-log character) for logs/labels and a bold condensed face (e.g. `Enum.Font.Oswald` / `Bangers` NO) for menu items. Pick and write the reason.
- Body/settings rows: clean readable sans at >= 18px on phone.

## Motifs (identity, repeat everywhere)
1. **Brush stroke highlight**: hovered/selected list item gets a rough bone-white brush-stroke image behind it, text flips to ink (from reference 2 and 3).
2. **Waveform line**: thin cyan oscilloscope line, flat at `0.0 Hz`, jitters with noise/entity proximity. Appears in title, noise meter, lobby ready slots.
3. **Torn tape / slanted bars**: menu list items on slanted dark bars (reference 2), slight rotation 2-4 degrees, not perfectly aligned.

## Layout
- Main menu: title + list anchored LEFT (reference 3), 3D menu scene visible on the right. One focal point: the title "RESONANCE ZERO".
- Settings: left tab column (Controls / Audio / Video / Accessibility) + right rows with left/right arrow value pickers and sliders (reference 4). Bottom-left: Back, Reset.
- Gameplay HUD: minimal, corners only (reference 1): bottom-left tool hotbar with number keys + stamina bar, noise meter above it, bottom-right small control hints, top-right objective.

## Dials
ENERGY 2 / RHYTHM 2 / MOTION 2 (subtle breathing camera, brush wipe on hover, waveform jitter; respect Reduce Flashing setting).

## Rules
- No em dash in UI text. No fake stats. Every button must work (or be removed / labeled "Coming soon").
- Mobile: no overlap, tap targets >= 44px, safe area respected.

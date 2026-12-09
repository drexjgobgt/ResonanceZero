# Map audit — expansion pass (Claude, place v91)

Scope: `Workspace.Map` and `ServerStorage.RZ_Templates.MapTemplate`. Every fix below was applied to both.

## Z-fighting
- An automated audit checked all axis-aligned Block parts (325) for coplanar overlapping faces.
- It found 113 pairs. 62 of them were the hidden tops of wall corners inside the ceiling slab, so they are not visible.
- The visible ones:
  - New floors and ceilings overlapping old ones at the joins (hub, engine room, sonar, core corridor), and new rooms overlapping their own link corridors.
  - Walls from different rooms sharing the same plane (MaintCorridor/Workshop, OfficeCorridor/AdminOffices).
  - Vent walls and ceilings coplanar with corridor walls and lintels.
- Fixes:
  - Overlapping wall pairs: the wall from the expansion is 0.06 thinner.
  - Floor and ceiling slabs: shifted by graph colouring plus iteration so that no two touching slabs share a plane. Floors move up 0.03–0.11 and ceilings move down. This does not open any gaps at walls.
- Result: **0 visible z-fight pairs** in both Map and MapTemplate.
- Pairs still left by design:
  - Hidden corner tops.
  - Floor edges flush with the outer faces of walls, which is building exterior and never seen.

## Intersections and floating objects
- **Lockers 01–14:**
  - They were sunk into walls by 0.4–1.3 studs, enough that some poked out the far side.
  - They are now flush, with 0.04 clearance.
  - The new-room lockers were also lifted onto the raised floors.
- **Props in expanded rooms:** 37 items (desks, racks, crates, audio logs, decals and so on) were lifted by their room's floor offset, so nothing is sunk.
- **Scratch_HubLocker_1–4:** these scratch decals now follow Locker 01, which had moved away from them.
- **NW_BoilerRoom tanks:**
  - They were floating. Roblox draws a cylinder with diameter = min(Y,Z), so the bounding box was misleading.
  - They are now 6×6 cylinders on two steel saddles each.
- Checked and confirmed fine:
  - The broken-light wires reach 0.2 into the ceiling.
  - The toppled cabinets and the catwalk over the flood water are intentional.

## Textures for the expansion
- Before this pass, no part in the 19 new areas had a MaterialVariant. 20 old walls had none either.
- Variants now applied:

| Part | Material variant |
|---|---|
| Walls | `RZ_ConcreteWall` (`RZ_LabTiles` in the Specimen wing) |
| Metal walls | `RZ_CorrodedTeal` |
| Ceilings | `RZ_CeilingConcrete` |
| Concrete floors | `RZ_ConcreteFloor` |
| Diamond-plate floors | `RZ_RustedDiamondPlate` |
| Corroded floors | `RZ_CorrodedTealDoor` |
| Vent floors | `RZ_PropDirtySteel` |
| Props | `RZ_PropDirtySteel`, `RZ_PropPaintedSteel`, `RZ_CorrodedTeal`, `RZ_PropWornWood` |
| Cubicle walls | `RZ_AcousticFoam` |

- Colour pass so the new areas match the old ones:
  - Rust-red, bright wood and white props were darkened.
  - The lab tiles were dimmed.
- New `Map.RZ_DecalsExpansion` holds 64 decals using the existing grime, claw, warning and poster textures on interior walls, plus 14 bloody footprints. Each decal sits on its own carrier part offset 0.06 from the wall, so there is no z-fighting.

## Pathfinding
- 39 of 47 waypoints are reachable from the Central Hub.
- The other 8 are in the sealed Core region. Inside that region they are all connected, including the new WestCoreCorridor and WestSubstationRoom.
- The Exit tunnel is locked until the escape phase. This is by design.

Screenshots are in `docs/screenshots/map_audit/`.

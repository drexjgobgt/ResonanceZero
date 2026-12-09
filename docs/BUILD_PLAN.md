# Resonance Zero — Build Plan (MVP, Opsi A: Single-Place)

Studio: place `Resonance Zero` (placeId 101658951046389), studio_id `a03cd30f-d4cc-46d1-9d4a-98f2665816ae`.

## Roles
- **Planner / Reviewer / Model maker / World-building art (Forma):** Claude (Opus). Forma assets -> `D:\Resonanze Zero\assets\forma\*.glb` -> import ke `ServerStorage.RZ_Assets`.
- **Scripter / Builder (greybox + lighting) / UI maker:** Gemini 4 Neon (Antigravity, thought high). Semua tulis ke Studio via Roblox Studio MCP.
- Aturan tulis: Gemini memiliki semua folder KECUALI `ServerStorage.RZ_Assets` (punya Claude). Saat aset Forma siap, Claude yang menukar placeholder `RZ_PH_*` dengan mesh.

## Layout dunia (satu place, terpisah spasial)
| Zona | Origin (studs) | Isi |
|---|---|---|
| `Workspace.MenuScene` | (0, 500, 0) | Ruang konsol pemancar kecil, kamera menu orbit pelan, partikel debu, layar waveform. |
| `Workspace.Lobby` | (0, 0, 0) | Surface Staging Bay ~80x60: loker, Mission Board, gear rack, `ElevatorPad` 6 slot, spawn. Lampu dingin putih-biru. |
| `Workspace.Map` | (0, -300, 0) | Fasilitas bawah tanah: LiftArrival -> Hub corridor -> 3 ruang Dampener (Engine, Archive, Sonar) -> Collapse section (Babak 2) -> Core Chamber -> Emergency Exit. Gelap, lorong 12 stud lebar, 14 tinggi. |
Hapus `Baseplate`. SpawnLocation dipindah ke Lobby.

## Explorer
```
ReplicatedStorage/
  RZ_Remotes/ (Folder)  RemoteEvents: MenuAction, LobbyReady, LobbyState, Interact, NoiseReport(unused-client->server dilarang), ObjectiveState, ChaseCue, Jumpscare, MatchEnd, FlashlightToggle, HideRequest
  RZ_Shared/ Config (ModuleScript: semua angka tuning), Types
ServerScriptService/
  RZ_Server/ Bootstrap, LobbyService, MatchService, NoiseService, EntityService(Echo), ObjectiveService, HideService, JumpscareService
StarterPlayer/StarterPlayerScripts/RZ_Client/
  ClientBootstrap, MenuController, MovementController (walk/sprint/crouch, stamina, bob/tilt), FlashlightController, NoiseMeterController, HudController, AudioController, LightingProfiles
StarterGui/ MainMenuGui, LobbyGui, GameplayHudGui, EndScreenGui   (ResetOnSpawn=false, IgnoreGuiInset=true)
ServerStorage/ RZ_Assets/ (Forma meshes, Claude)  RZ_Templates/ (Echo rig placeholder, dll)
```

## State machine (server, attribute di `ReplicatedStorage.RZ_Shared` atau `workspace:SetAttribute`)
`MatchState`: `Lobby` -> `Countdown` -> `Descending` -> `Act1` -> `Act2` -> `Act3` -> `Ending` -> `Lobby`.
- Player attribute: `InMenu`, `Ready`, `Noise` (0-100, dihitung server dari kecepatan HumanoidRootPart + aksi), `Alive`, `Hidden`, `Stamina` (client-owned, hanya visual).
- Ready: min players = `Config.MinPlayers` (4; **di Studio test pakai 1** via `RunService:IsStudio()`), max 6. Countdown 10s, 3s jika 6/6. Batal Ready -> countdown batal jika di bawah min. Disconnect ditangani.
- Descend: pintu lift tutup, lampu merah, suara turun, radio briefing (teks), teleport semua pemain Ready ke `Map.LiftArrival` slot.

## Gameplay
- **Noise (server-authoritative):** server sample tiap 0.25s: speed>20 (sprint)=+, walk=kecil, crouch (attribute `Crouching` divalidasi via WalkSpeed server) = hampir 0, interaksi = burst +25, decay per detik. Client hanya menampilkan.
- **Movement:** walk 12, sprint 20 (stamina 100, drain 20/s, regen 15/s setelah 1s), crouch 6 (C), camera bob + tilt. Kontrol: Shift sprint, C crouch, F senter, E interact.
- **Senter:** SpotLight di kepala/tangan, baterai 100 drain 1/s, flicker di bawah 20, `FlashlightToggle` remote supaya terlihat pemain lain.
- **Noise Meter / Tuner HUD:** bar + waveform kecil; bergetar saat Resonator/Echo dekat.
- **Hide:** loker `HideSpot` ProximityPrompt -> server set `Hidden`, pindah ke dalam, Echo abaikan kecuali melihat masuk.
- **Echo AI (server):** state Patrol (waypoints) -> Investigate (titik noise tertinggi > threshold dalam radius 80) -> Chase (LOS raycast + jarak < 40 atau noise sangat tinggi) -> Capture (jarak < 4: pemain `Alive=false`, jadi spectator, jumpscare ke korban) -> LostTrack (8s) -> Patrol. PathfindingService, speed patrol 10 / chase 22 (Act3 24). Placeholder rig: model tinggi ramping hitam + Neon biru inti sampai mesh Forma siap.
- **Mimic (ringan, MVP+):** suara "rekan" palsu (Sound 3D) di area gelap saat pemain sendirian. **Resonator:** area zone yang mengacak HUD meter + burst noise.
- **Objektif:** Act1: stabilkan 3 Dampener (hold E 4s, ProximityPrompt HoldDuration). Dampener ke-3 -> Act2: collapse (bagian lorong runtuh, jalur alternatif lewat Archive bawah), Resonator aktif. Act2 objektif: aktifkan 2 Relay ke Core. Act3: Phase Reset di Core Chamber (hold 6s, 3 panel, butuh minimal 2 pemain bersamaan opsional), countdown 240s, alarm merah, Echo agresif, lari ke `EmergencyExit` zone. Secret: 3 kaset (`AudioLog`) -> True Ending text.
- **Ending:** semua yang Alive masuk Exit atau timer habis -> `MatchEnd` {result, survivors, logs}. EndScreen: Return to Lobby. Server reset map (clone ulang dari ServerStorage template), teleport ke Lobby, bersihkan connections.
- **Jumpscare:** min 2 trigger (lorong Archive: kaca/lampu mati + Echo muncul sesaat; Capture). Cooldown 45s per pemain. Respect setting `ReduceFlashing`.

## UI (style referensi: grunge brush-stroke, tinta hitam, teks putih tulang, aksen sian 0.0 Hz)
- MainMenuGui: judul "RESONANCE ZERO" + sub "0.0 Hz", list kiri: PLAY, SQUAD (Public/Private code — MVP: tampilkan kode server, private = Studio stub), FIELD MANUAL, ARCHIVE, SETTINGS. Hover = brush stroke putih di belakang teks + click SFX. Settings: sensitivitas, volume SFX/Ambient, graphics low, Reduce Flashing.
- LobbyGui: slot 1-6 nama + status ready, tombol READY, countdown besar, hint gear test.
- GameplayHudGui: kiri bawah hotbar Flashlight/Tuner, stamina bar, noise meter, objektif kanan atas, hint kontrol kanan bawah, act title card.
- EndScreenGui: hasil, survivors, logs, tombol RETURN TO LOBBY.
- Responsive: UIScale/AspectRatio, aman di mobile (tombol sprint/crouch/flashlight via ContextActionService).

## Lighting profiles (client-side, switch per zona)
Menu: Ambient gelap, ColorCorrection Tint biru dingin, Bloom ringan, Atmosphere density tinggi. Lobby: dingin aman, Brightness 1. Map: `Lighting.Technology=Future`, ClockTime 0, Ambient ~ (5,5,8), OutdoorAmbient hitam, ExposureCompensation -0.5, Atmosphere density 0.4 abu-hijau, ColorCorrection saturation -0.3. Act3: tint merah + alarm.

## Audio
Pakai Toolbox/Creator Store audio (search_asset/insert_asset) untuk: low hum ambient, radio static, footsteps, heavy breathing, bass rumble, high-pitch resonance, elevator descent, door creak, jumpscare stinger, alarm. Simpan di `SoundService.RZ_Audio` + catat asset id di `Config`.

## Definition of Done (dicek reviewer)
Main Menu -> Lobby -> Ready -> Descend -> Act1 -> Act2 -> Act3 -> Ending -> Lobby berjalan di Play solo tanpa error merah di Output; Echo patrol/investigate/chase/capture; hide berfungsi; noise meter berubah walk vs sprint vs crouch.

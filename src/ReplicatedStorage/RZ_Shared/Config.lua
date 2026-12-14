--!strict
-- ReplicatedStorage.RZ_Shared.Config
-- Centralized tuning values and constants for Resonance Zero (Sprint 4)

local RunService = game:GetService("RunService")

local Config = {}

-- Match & Lobby
Config.MinPlayers = if RunService:IsStudio() then 1 else 4
Config.MaxPlayers = 6
Config.CountdownNormal = 10
Config.CountdownFull = 3
Config.QueueCountdownNormal = 20
Config.QueueCountdownFull = 5
Config.QueueCountdownSolo = 3
Config.QueueLockDuration = 3
Config.QueueStudioTransitionDelay = 2.5
Config.QueueDeniedDuration = 6.0
Config.QueuePartyInviteDuration = 10.0
Config.QueuePartyInviteRange = 40.0
Config.QueuePollInterval = 0.2
-- All six lifts are identical. A host walks up to the barrier, picks squad size (1-6),
-- mode (Standard/Hardcore) and friends-only, opens the lift, invites people and starts manually.
Config.QueueRooms = {
	[1] = { Mode = "Public", Difficulty = "Standard", MaxPlayers = 6 },
	[2] = { Mode = "Public", Difficulty = "Standard", MaxPlayers = 6 },
	[3] = { Mode = "Public", Difficulty = "Standard", MaxPlayers = 6 },
	[4] = { Mode = "Public", Difficulty = "Standard", MaxPlayers = 6 },
	[5] = { Mode = "Public", Difficulty = "Standard", MaxPlayers = 6 },
	[6] = { Mode = "Public", Difficulty = "Standard", MaxPlayers = 6 },
}
Config.LiftHostRange = 14 -- studs from the lift barrier where the host/join console appears (server allows +4)
Config.QueueHostInviteDuration = 30.0
Config.MatchSquadWaitTimeout = 25
Config.DescentDuration = 29.0
Config.EndScreenReturnDelay = 20

-- Player Lives (Hearts)
Config.LivesStandard = 3
Config.LivesHardcore = 2
Config.LifeLostRespawnDelay = 1.8
Config.LifeLostInvulnDuration = 4.0

-- Per-player revive offer when a player loses their LAST life ("Second Wind" developer product) & spectator
Config.ReviveOfferDuration = 20        -- seconds the revive offer stays open (real timer)
Config.RevivesPerPlayerPerMatch = 1    -- enforced at prompt time AND at consume time
Config.SpectateZoomMin = 7
Config.SpectateZoomMax = 16

-- Opening Lift Scene Timeline (seconds from Descent start)
Config.LiftTimeline = {
	DoorCloseAt = 0.0,
	LightsCutAt = 1.6,
	FloorSteps = {
		{ t = 0.8, label = "B1" },
		{ t = 3.0, label = "B2" },
		{ t = 5.4, label = "B3" },
		{ t = 7.4, label = "SUB-LEVEL ZERO" },
	},
	RadioStartAt = 8.0,
	RadioCutAt = 19.2,
	JoltAt = 20.5,
	BlackoutAt = 21.5,
	TeleportAt = 21.9,
	OutsideThreatAt = 22.4,
	NoiseTeaserAt = 23.4,
	EmergencyRestoreAt = 25.0,
	ArrivalDoorsOpenAt = 25.5,
	Act1StartAt = 28.8,
}

-- Accessible Subtitles for the Opening Lift Radio Briefing (no em dashes per antislop R-02)
Config.LiftBriefingSubtitles = {
	{
		t = 8.0,
		dur = 4.3,
		text = "[OPERATOR] Team, the sub-level transmitter locked on zero point zero hertz. Test Group Alpha stopped answering at 03:12.",
	},
	{
		t = 12.5,
		dur = 4.2,
		text = "[OPERATOR] Restore power and calibrate all five Acoustic Dampeners before the bulkhead seals you inside with whatever is down there.",
	},
	{
		t = 16.9,
		dur = 2.4,
		text = "[OPERATOR] Keep your voices down. If you hear one of your own calling from the dark, do not answer...",
	},
	{
		t = 19.3,
		dur = 2.6,
		text = "[RADIO STATIC] ...0.0 Hz carrier override... extra biosignature detected in Sector 0... signal lost.",
	},
}

-- Movement & Stamina
Config.WalkSpeed = 12
Config.SprintSpeed = 20
Config.CrouchSpeed = 5
Config.StaminaMax = 100
Config.StaminaDrainPerSec = 20
Config.StaminaRegenPerSec = 15
Config.StaminaRegenDelay = 1.0
Config.StaminaLowBreathThreshold = 30
Config.CameraBobFrequencyWalk = 0
Config.CameraBobFrequencySprint = 0
Config.CameraBobAmplitudeWalk = 0
Config.CameraBobAmplitudeSprint = 0
Config.CameraTiltMaxDeg = 0
Config.CrouchCameraOffsetY = -1.6

-- Noise (Server-Authoritative) & Noise Lure
Config.NoiseSampleInterval = 0.25
Config.NoiseMax = 100
Config.NoiseDecayPerSec = 12
Config.NoiseSprintGainPerSec = 42
Config.NoiseWalkGainPerSec = 10
Config.NoiseWalkCap = 42
Config.NoiseCrouchGainPerSec = 0.5
Config.NoiseLandingBurst = 28
Config.NoiseInteractBurst = 25
Config.NoiseResonatorBurst = 30
Config.NoiseFlashlightClick = 4
Config.NoiseTunerPingBurst = 8
Config.NoiseLureBurst = 82
Config.NoiseLureDuration = 7.0
Config.NoiseLureCooldown = 8.0
Config.NoiseLureMaxRange = 42
Config.LureStockSolo = 5
Config.LureStockCoop = 3
Config.LureAct2Bonus = 1
Config.LureAct3Bonus = 2
Config.TunerPingCooldown = 2.5

-- Flashlight (identical gameplay stats for every cosmetic skin; beam tint only)
Config.FlashlightMaxBattery = 100
Config.FlashlightDrainPerSec = 1.0
Config.FlashlightRegenPerSec = 2.5
Config.FlashlightFlickerThreshold = 20
Config.FlashlightBrightness = 12
Config.FlashlightRange = 60 -- engine max for SpotLight
Config.FlashlightAngle = 62
Config.FlashlightFillBrightness = 1.5 -- local-only soft spill around the player while the beam is on
Config.FlashlightFillRange = 20

-- Entity: The Echo
-- Live: Echo chases/captures (enabled on publish 2026-12-14). Set false for objective-only playtests.
Config.EchoChaseEnabled = true
Config.EchoPatrolSpeed = 10
Config.EchoInvestigateSpeed = 14
Config.EchoChaseSpeed = 22
Config.EchoAct3ChaseSpeed = 24
Config.EchoHighNoiseBoostThreshold = 70
Config.EchoHighNoiseSpeedBonus = 4
Config.EchoHearRadius = 80
Config.EchoLureHearRadius = 140
Config.EchoHearThreshold = 22
Config.EchoHighNoiseChaseThreshold = 72
Config.EchoSightRange = 40
Config.EchoAct3SightRange = 56
Config.EchoDangerRadius = 40
Config.EchoSightAngleDeg = 85
Config.EchoAct3SightAngleDeg = 120
Config.EchoBlindCollisionAlertNoise = 10
Config.EchoCaptureRange = 4.2
Config.EchoResumeSafeDist = 30 -- after a cutscene the Echo never resumes closer than this to a player
Config.EchoLostTrackDuration = 8.0
Config.EchoRepathInterval = 0.45

-- Locker Peek & Mimic & Resonator
Config.LockerPeekTriggerDistance = 24
Config.LockerPeekEarlyExitWindow = 4.0
Config.LockerPeekChaseDistance = 15
-- Live: Mimic attack takes a life (enabled on publish 2026-12-14). Set false for scare-only playtests.
Config.MimicAttackEnabled = true
Config.MimicIntervalMin = 22
Config.MimicIntervalMax = 38
Config.MimicAloneDistance = 40
Config.MimicDispelHoldSec = 0.5
Config.MimicRecordInterval = 0.10
Config.MimicRecordMaxSamples = 120
Config.MimicRevealCloseDist = 8.5
Config.MimicRevealStareDist = 28.0
Config.MimicRevealStareHoldSec = 2.4
Config.MimicMaxLifetime = 55.0
Config.MimicTunerDistortRadius = 32.0
Config.ResonatorRadius = 22

-- Objectives (Expanded Multi-Stage 40-60 min Campaign)
Config.DampenersTotal = 5
Config.DampenerBandsPerStation = 3
Config.DampenerFuseRequired = {
	RZ_PH_AcousticDampener_02 = true,
	RZ_PH_AcousticDampener_04 = true,
	RZ_PH_AcousticDampener_05 = true,
}
Config.FuseCellsTotal = 3
Config.DampenerHoldDuration = 0.35
Config.TuneWindowCoop = 26.0
Config.TuneWindowSolo = 34.0
Config.TuneMinSolveSec = 0.45
Config.TuneFreqMin = 1.0
Config.TuneFreqMax = 9.0
Config.TuneFreqTol = 0.45
Config.TunePhaseTol = 24
Config.TuneBandNames = { "SUB-BASS BAND", "CARRIER BAND", "HARMONIC LOCK" }
Config.TuneBandRanges = {
	{ 1.4, 3.8 },
	{ 4.0, 6.6 },
	{ 6.2, 8.6 },
}
Config.TuneBandFreqTol = { 0.48, 0.44, 0.40 }
Config.TuneBandPhaseTol = { 26, 23, 21 }
Config.TuneDriftFreqAmp = { 0.0, 0.55, 0.75 }
Config.TuneDriftPhaseAmp = { 0, 0, 26 }
Config.TuneDriftRateCoop = { 0.0, 0.68, 0.85 }
Config.TuneDriftRateSolo = { 0.0, 0.48, 0.60 }
Config.TuneFailNoiseBurst = 68
Config.TuneAbortNoiseBurst = 12
Config.TuneInteractMaxDist = 20

Config.RelaysTotal = 3
Config.RelayHoldDuration = 0.35
Config.RoutePatternLength = 5
Config.RoutePatternLengthByKey = {
	West = 5,
	East = 5,
	Archive = 6,
}
Config.RouteHandshakePulsesByKey = {
	West = 3,
	East = 3,
	Archive = 4,
}
Config.RouteTones = { "LOW", "MID", "HIGH", "ZERO" }
Config.RouteToneHz = {
	LOW = 1.4,
	MID = 4.2,
	HIGH = 7.8,
	ZERO = 0.0,
}
-- UI v3: tones are told apart by their printed name (and pitch), not by hue. A lightness ramp keeps them on the
-- 2-colour palette instead of a rainbow; ZERO keeps the Signal accent because 0.0 Hz is the game's identity.
Config.RouteToneColors = {
	LOW = Color3.fromRGB(154, 149, 139),  -- dim bone #9A958B
	MID = Color3.fromRGB(216, 211, 200),  -- bone #D8D3C8
	HIGH = Color3.fromRGB(244, 241, 234), -- bright bone #F4F1EA
	ZERO = Color3.fromRGB(140, 207, 210), -- Signal #8CCFD2
}
Config.RouteTonePitch = {
	LOW = 0.78,
	MID = 1.05,
	HIGH = 1.40,
	ZERO = 0.56,
}
Config.RouteSoloCacheDuration = 60.0
Config.RouteFailNoiseBurst = 58
Config.RouteMimicRejectNoiseBurst = 38
Config.RouteHandshakeFailNoiseBurst = 44
Config.RouteInteractMaxDist = 20

Config.SubBreakersTotal = 2
Config.SubBreakerHitsRequired = 2
Config.SubBreakerTol = 18
Config.PhaseCluesTotal = 4
Config.PhasePanelsTotal = 4
Config.PhaseHoldDuration = 0.35
Config.PhaseHitsRequired = 3
Config.PhaseAlignTol = 18
Config.PhaseAlignTolByHit = { 19, 16, 14 }
Config.PhaseNeedleSpeedByHit = { 62, 72, 82 }
Config.PhaseHoldWindowCoop = 110.0
Config.PhaseHoldWindowSolo = 180.0
Config.PhaseHoldRefreshBonus = 45.0
Config.PhaseMinSolveSec = 0.30
Config.PhaseFailNoiseBurst = 60
Config.CorePurgeHitsRequired = 3
Config.CorePurgeTol = 15
Config.Act3EscapeDuration = 1080
Config.PhaseStationLabels = {
	RZ_PH_PhasePanel_01 = "ALPHA (NW Core)",
	RZ_PH_PhasePanel_02 = "BETA (NE Core)",
	RZ_PH_PhasePanel_03 = "GAMMA (South Core)",
	RZ_PH_PhasePanel_04 = "DELTA (West Substation)",
}
Config.PhaseStationShortLabels = {
	RZ_PH_PhasePanel_01 = "ALPHA",
	RZ_PH_PhasePanel_02 = "BETA",
	RZ_PH_PhasePanel_03 = "GAMMA",
	RZ_PH_PhasePanel_04 = "DELTA",
}

Config.BlastDoorSealDuration = 10.0
Config.BlastDoorCooldown = 20.0
Config.BlastDoorInteractMaxDist = 20

Config.AudioLogsTotal = 3

-- Jumpscare & Phantom Scare
Config.JumpscareCooldown = 60.0
Config.JumpscareCooldownMin = 60.0
Config.JumpscareCooldownMax = 90.0
Config.AmbientScareIntervalMin = 28.0
Config.AmbientScareIntervalMax = 48.0
Config.PhantomScareVictimCooldown = 90.0
Config.PhantomScareMaxPerRound = 3
Config.PhantomScareSenderCooldown = 3.0

-- Security / Rate Limits (seconds)
Config.RemoteRateLimits = {
	MenuAction = 0.4,
	LobbyReady = 0.3,
	QueueLeave = 0.4,
	QueueJoinCode = 0.5,
	QueueSetDifficulty = 0.4,
	QueueAcceptInvite = 0.5,
	QueueHost = 0.25,
	Interact = 0.35,
	FlashlightToggle = 0.2,
	HideRequest = 0.4,
	MovementState = 0.08,
	UpdateSettings = 0.4,
	StoreAction = 0.6,
	ReviveAction = 0.5,
	EquipCosmetic = 0.3,
	PhantomScare = 1.0,
	ObjectiveChallenge = 0.25,
	BlastDoor = 0.5,
}

-- Fresh per-player default settings factory (never share one mutable table)
function Config.GetDefaultSettings()
	return {
		Sensitivity = 1.0,
		MasterVolume = 0.85,
		SfxVolume = 0.85,
		AmbienceVolume = 0.80,
		GraphicsLow = false,
		ReduceFlashing = false,
		AllowPlayerScares = true,
		HideAvatarHeadgear = true,
	}
end

-- Fresh per-player default equipped cosmetics factory
function Config.GetDefaultEquipped()
	return {
		flashlight = "FL_Standard",
		headgear = "None",
	}
end

-- Act Metadata (no em dashes per antislop R-02)
Config.Acts = {
	[1] = {
		title = "RESONANCE ZERO // ACT I: THE QUIET HUM",
		subtitle = "Restore blown fuses and calibrate all 5 Acoustic Dampeners across the wings.",
		radio = "[NARRATOR] 0.0 Hz carrier detected. Three Dampeners blew their fuses; recover Harmonic Fuse Cells from the side wings and calibrate all 3 frequency bands on each of the 5 Dampeners.",
	},
	[2] = {
		title = "ACT II // SIGNAL ROUTING",
		subtitle = "South hall collapsed. Purge Mimic spoofs and route all 3 Bypass Relays.",
		radio = "[NARRATOR] Central South collapsed. Intercept each Panel A across the wings, purge the Mimic spoof channel, and route the West, East, and Archive Relays. Find the Override Keycard in Records Annex for the Archive Relay.",
	},
	[3] = {
		title = "ACT III // ZERO POINT",
		subtitle = "Reset Substation Breakers, uncover the Clue Sequence, prime all 4 Phase Consoles in order, and purge the Core.",
		radio = "[NARRATOR] Containment breach. Evacuation lock in 18 minutes. Restore both West Substation Breakers, read the 4 Sequence Clue Terminals, align all 4 Phase Consoles in exact order, then trigger the Central Core Purge.",
	},
}

-- Hidden Audio Logs (for True Ending; no em dashes)
Config.AudioLogs = {
	{
		id = "LOG_01",
		title = "TAPE #01: DR. VANCE (INTAKE)",
		transcript = "Day 14. The sub-bass array hit 0.0 Hz at 03:12. It is not silence; it is an inverse standing wave. Something inside the chamber answered back.",
	},
	{
		id = "LOG_02",
		title = "TAPE #02: TECH KIRA (SONAR)",
		transcript = "It copies our footsteps. It copied Marcus's voice from the dark hall. Do not run. If you stay still and crouch, the Echo passes right by.",
	},
	{
		id = "LOG_03",
		title = "TAPE #03: DIRECTOR ORLOV (CORE)",
		transcript = "We did not summon a creature. The facility recorded every scream of Test Group Alpha and condensed them into acoustic mass. Phase Reset is the only way to erase it.",
	},
}

-- Fallback Audio Asset IDs (verified Creator Store IDs stored in SoundService.RZ_Audio)
Config.AudioAssets = {
	LowHum = "rbxassetid://9112795400",
	RadioStatic = "rbxassetid://9118026602",
	StaticBurst = "rbxassetid://9117060042",
	FootstepConcrete = "rbxassetid://87061775498714",
	FootstepMetal = "rbxassetid://9125818616",
	FootstepGrate = "rbxassetid://140728903346385",
	EchoFootstep = "rbxassetid://9114166413",
	EchoGroan = "rbxassetid://9114628620",
	EchoGroan2 = "rbxassetid://9114628818",
	EchoIdleDrone = "rbxassetid://1843821319",
	Heartbeat = "rbxassetid://9043365842",
	HeavyBreathing = "rbxassetid://9120494643",
	BassRumble = "rbxassetid://9119414082",
	ResonanceWhine = "rbxassetid://9114244841",
	ElevatorDescent = "rbxassetid://9038876468",
	LiftCreak = "rbxassetid://9116770610",
	DoorCreak = "rbxassetid://9116800105",
	DoorHydraulic = "rbxassetid://9125925576",
	DampenerHum = "rbxassetid://9119414082",
	DampenerStabilized = "rbxassetid://9125925375",
	RelayPowerUp = "rbxassetid://9125925349",
	PhasePanelClunk = "rbxassetid://9119727134",
	JumpscareStinger = "rbxassetid://9043354616",
	AlarmLoop = "rbxassetid://7084812679",
	Act3Klaxon = "rbxassetid://9114024787",
	UiClick = "rbxassetid://9120093264",
	UiHover = "rbxassetid://9119717523",
	UiError = "rbxassetid://87047730068459",
	CountdownBeep = "rbxassetid://89182888669872",
	TunerPing = "rbxassetid://3027984748",
	FlashlightClick = "rbxassetid://9120093264",
	PhantomVoice = "rbxassetid://9113586882",
	-- Horror Atmosphere & Jumpscares v2 (verified Creator Store: ProSoundEffects / APMOfficial)
	HorrorAirDrone = "rbxassetid://9043358771",
	WaterDrips = "rbxassetid://9120526794",
	FluorescentBuzz = "rbxassetid://9112823813",
	TransformerHum = "rbxassetid://9112889082",
	MetalGroan = "rbxassetid://9126147789",
	MetalDrag = "rbxassetid://9114060961",
	PipeClang = "rbxassetid://9118600231",
	HollowBoom = "rbxassetid://9116506527",
	CatastropheSting = "rbxassetid://9048212787",
	EerieStrings = "rbxassetid://9117323529",
}

-- Maps every ReplicatedStorage.RZ_Shared.AudioIds key to its fallback + SoundGroup mix profile
Config.AudioKeyProfiles = {
	LiftDoorClank = { fallback = "DoorHydraulic", group = "SFX", volume = 0.72, pitch = 0.84, looped = false },
	LiftWinchLoop = { fallback = "ElevatorDescent", group = "Ambience", volume = 0.56, pitch = 0.92, looped = true },
	RadioBriefing = { fallback = "RadioStatic", group = "Voice", volume = 0.76, pitch = 1.0, looped = false },
	RadioStaticCut = { fallback = "StaticBurst", group = "Voice", volume = 0.70, pitch = 0.96, looped = false },
	LiftJolt = { fallback = "BassRumble", group = "SFX", volume = 0.78, pitch = 0.76, looped = false },
	MetalScrapeOutside = { fallback = "LiftCreak", group = "SFX", volume = 0.72, pitch = 0.72, looped = false },
	HeavyThudOutside = { fallback = "BassRumble", group = "SFX", volume = 0.78, pitch = 0.62, looped = false },
	LiftDoorCreak = { fallback = "DoorCreak", group = "SFX", volume = 0.70, pitch = 0.85, looped = false },
	EchoScreech = { fallback = "EchoGroan", group = "SFX", volume = 0.78, pitch = 1.18, looped = false },
	EchoBreathLoop = { fallback = "EchoIdleDrone", group = "SFX", volume = 0.44, pitch = 0.95, looped = true },
	EchoClicks = { fallback = "EchoGroan2", group = "SFX", volume = 0.66, pitch = 1.12, looped = false },
	EchoCaptureRoar = { fallback = "JumpscareStinger", group = "SFX", volume = 0.78, pitch = 0.95, looped = false },
	MimicWhisperHelp = { fallback = "PhantomVoice", group = "Voice", volume = 0.74, pitch = 0.94, looped = false },
	MimicLureComeHere = { fallback = "PhantomVoice", group = "Voice", volume = 0.72, pitch = 1.0, looped = false },
	MimicLureWaitForMe = { fallback = "PhantomVoice", group = "Voice", volume = 0.72, pitch = 1.0, looped = false },
	MimicRevealSnarl = { fallback = "JumpscareStinger", group = "SFX", volume = 0.80, pitch = 1.0, looped = false },
	TinnitusRingTail = { fallback = "ResonanceWhine", group = "SFX", volume = 0.50, pitch = 1.0, looped = false },
	BreakerSnapCascade = { fallback = "StaticBurst", group = "SFX", volume = 0.78, pitch = 1.0, looped = false },
	BreathRightBehindNeck = { fallback = "HeavyBreathing", group = "SFX", volume = 0.80, pitch = 1.0, looped = false },
	LiftArrivalAlert = { fallback = "RadioStatic", group = "Voice", volume = 0.74, pitch = 1.0, looped = false },
	TuneLock = { fallback = "DampenerStabilized", group = "SFX", volume = 0.72, pitch = 1.05, looped = false },
	TuneFailSpike = { fallback = "UiError", group = "SFX", volume = 0.76, pitch = 0.78, looped = false },
	LureBeepLoop = { fallback = "TunerPing", group = "SFX", volume = 0.68, pitch = 0.96, looped = true },
	LureThrow = { fallback = "StaticBurst", group = "SFX", volume = 0.62, pitch = 1.20, looped = false },
	CoreAlarmLoop = { fallback = "AlarmLoop", group = "Music", volume = 0.56, pitch = 1.0, looped = true },
	BlastDoorSlam = { fallback = "PhasePanelClunk", group = "SFX", volume = 0.78, pitch = 0.70, looped = false },
	SoundproofDoorUnlock = { fallback = "DoorHydraulic", group = "SFX", volume = 0.74, pitch = 1.04, looped = false },
	NarratorAct1 = { fallback = "RadioStatic", group = "Voice", volume = 0.75, pitch = 1.0, looped = false },
	NarratorAct2 = { fallback = "RadioStatic", group = "Voice", volume = 0.75, pitch = 1.0, looped = false },
	NarratorAct3 = { fallback = "RadioStatic", group = "Voice", volume = 0.75, pitch = 1.0, looped = false },
	EchoSightAwaken = { fallback = "CatastropheSting", group = "SFX", volume = 0.78, pitch = 0.92, looped = false },
	NarratorEchoCanSee = { fallback = "RadioStatic", group = "Voice", volume = 0.76, pitch = 1.0, looped = false },
	NarratorEchoFullSight = { fallback = "RadioStatic", group = "Voice", volume = 0.78, pitch = 0.96, looped = false },
	NarratorEchoBlindTip = { fallback = "RadioStatic", group = "Voice", volume = 0.74, pitch = 1.0, looped = false },
	EchoBlindListen = { fallback = "EchoClicks", group = "SFX", volume = 0.7, pitch = 1.0, looped = false },
	EchoJumpscareShriek = { fallback = "CatastropheSting", group = "SFX", volume = 0.95, pitch = 1.0, looped = false },
	MimicJumpscareScream = { fallback = "CatastropheSting", group = "SFX", volume = 0.95, pitch = 1.0, looped = false },
}

-- World Anchors (canonical coordinates)
Config.WorldOrigins = {
	MenuScene = Vector3.new(0, 500, 0),
	Lobby = Vector3.new(0, 0, 0),
	Map = Vector3.new(0, -300, 0),
}

-- Visual Palette (authoritative DESIGN.md: Ink #0B0C0D, Bone #E6E1D3, Cyan #7FD6E8, Danger #C8372D)
Config.Colors = {
	InkDark = Color3.fromRGB(11, 12, 13),
	InkPanel = Color3.fromRGB(18, 20, 23),
	BoneWhite = Color3.fromRGB(230, 225, 211),
	BoneMuted = Color3.fromRGB(162, 158, 146),
	CyanZero = Color3.fromRGB(127, 214, 232),
	DangerRed = Color3.fromRGB(200, 55, 45),
	WarnAmber = Color3.fromRGB(224, 168, 68),
}

-- Dark Textured UI Overlay Asset IDs (used by RZ_Shared.UiTheme)
Config.UiTextures = {
	GrungePanel = "rbxassetid://124970393216573",
	Scratches = "rbxassetid://102447856777966",
	Scanlines = "rbxassetid://72825412104595",
	FramePanel9 = "rbxassetid://78374966246924",
	Vignette = "rbxassetid://129551346413845",
}

-- Blender-rendered Jumpscare Flipbook Hooks (populated with rbxassetid strings when ready)
Config.JumpscareFlipbooks = {
	Echo = {
		-- Blender render (tools/blender/jumpscare_echo.py): far stare, blackout flickers, lunge into the lens
		frames = {
			"rbxassetid://117682908857095",
			"rbxassetid://102072207962468",
			"rbxassetid://114592747901776",
			"rbxassetid://112585713725402",
			"rbxassetid://109970547637482",
			"rbxassetid://106281193911958",
			"rbxassetid://134022755080823",
			"rbxassetid://131311634019715",
			"rbxassetid://113941711740246",
			"rbxassetid://71312370767759",
			"rbxassetid://117615030869961",
			"rbxassetid://90122102294053",
		},
		fps = 16,
		holdLast = 0.55,
	},
	Mimic = {
		-- Blender render (tools/blender/jumpscare_mimic.py): copied player turns its head 180, blackout, infected lunge
		frames = {
			"rbxassetid://121471218062147",
			"rbxassetid://114740849366723",
			"rbxassetid://90992008964680",
			"rbxassetid://132463463953151",
			"rbxassetid://132551745437766",
			"rbxassetid://113891764131630",
			"rbxassetid://91897098931193",
			"rbxassetid://105463798517476",
			"rbxassetid://134378538890290",
			"rbxassetid://127028376968804",
			"rbxassetid://74828801046123",
			"rbxassetid://76584077216375",
		},
		fps = 16,
		holdLast = 0.5,
	},
}

-- Uploaded Image Asset IDs (Open Cloud Image assets, see docs/IMAGES.md)
Config.ImageAssets = {
	ScareEcho01 = "rbxassetid://83802878991149",
	ScareEcho02 = "rbxassetid://117024017619519",
	ScareEcho03 = "rbxassetid://109048642408811",
	ScareEcho04 = "rbxassetid://88653208219977",
	ScareMimic01 = "rbxassetid://100391146188078",
	DocMissionDossier = "rbxassetid://105569046056932",
	DocAudioLogCard = "rbxassetid://101946643658033",
	DocCaseFile = "rbxassetid://101836654511276",
	UiHudGrungePanel = "rbxassetid://96306246462303",
}

-- 128px UI Icon Set (v3 flat white line icons mirrored from UiTheme.Icons; legacy white stencils kept where no replacement exists)
Config.Icons = {
	FlashlightOn = "rbxassetid://126645187832462",
	FlashlightOff = "rbxassetid://119839173412928",
	Lure = "rbxassetid://75588625616200",
	Tuner = "rbxassetid://81234311099617",
	Stamina = "rbxassetid://125487731779358",
	Noise = "rbxassetid://95788355868835",
	Crouch = "rbxassetid://110770093028476",
	Sprint = "rbxassetid://71898046336076",
	Interact = "rbxassetid://90320941906969",
	Hide = "rbxassetid://105671784938257",
	Tape = "rbxassetid://93633119098603",
	Objective = "rbxassetid://71990356880493",
	Spectate = "rbxassetid://137206558507151",
	Shop = "rbxassetid://73562767677831",
	Settings = "rbxassetid://72760395020487",
	Squad = "rbxassetid://93848421469609",
	Ghost = "rbxassetid://83283272836558",
	Skins = "rbxassetid://78576097098121",
	Play = "rbxassetid://75530951362522",
	Manual = "rbxassetid://85708432526705",
	Video = "rbxassetid://80882807699897",
	Accessibility = "rbxassetid://136995289814760",
	-- v3 flat line icon additions
	HeartFull = "rbxassetid://132782831998717",
	HeartEmpty = "rbxassetid://107667550750638",
	FlashlightStandard = "rbxassetid://126645187832462",
	FlashlightVintage = "rbxassetid://133707006595763",
	FlashlightMilitary = "rbxassetid://89741527521011",
	FlashlightEcho = "rbxassetid://91138179484429",
	Keycard = "rbxassetid://126736897784761",
	Inventory = "rbxassetid://104002359041229",
	Archive = "rbxassetid://87011954944559",
	Reticle = "rbxassetid://109277724881199",
	Timer = "rbxassetid://97652516338723",
	Credit = "rbxassetid://70471702754892",
	Rare = "rbxassetid://84341089005127",
	Close = "rbxassetid://137727362150935",
}

-- Monetization: Developer Products (live prices are ALWAYS fetched via GetProductInfoAsync on client)
Config.Products = {
	PhantomScare1 = {
		id = 3741690273,
		name = "Phantom Scare (1 Token)",
		tokens = 1,
		description = "Grants 1 cosmetic Phantom Scare token. Haunt a living teammate while spectating, or another player in the Lobby.",
		icon = "rbxassetid://96909074901410",
		order = 1,
	},
	PhantomScare5 = {
		id = 3741690288,
		name = "Phantom Scare Pack (5 Tokens)",
		tokens = 5,
		description = "Grants 5 cosmetic Phantom Scare tokens. Respects Reduce Flashing, victim opt-out, and 90s cooldown.",
		icon = "rbxassetid://133653633780263",
		order = 2,
	},
	-- Last-life revive (not listed in the Store; prompted only from the revive offer when eligible)
	ReviveLife = {
		id = 3742257421,
		name = "Second Wind (Revive 1 Life)",
		reviveCredits = 1,
		description = "Revives you with 1 life after you lose your last life. Usable once per match.",
		icon = "rbxassetid://88963008124478",
		order = 3,
		hiddenInStore = true,
	},
}

-- Monetization: Game Passes (permanent cosmetic unlocks; live prices fetched via GetProductInfoAsync on client)
Config.Passes = {
	FlashlightSkins = {
		id = 2114075096,
		name = "Flashlight Skins Pack",
		description = "Permanently unlocks Military, Vintage, and Echo-Touched flashlight skins with custom beam tints. Cosmetic only.",
		icon = "rbxassetid://70954766777680",
		order = 1,
	},
	OperatorHeadgear = {
		id = 2114309145,
		name = "Operator Headgear Pack",
		description = "Permanently unlocks Gas Mask and Hard Hat cosmetic headgear. Equip anytime from Lobby lockers or Store.",
		icon = "rbxassetid://116980994484966",
		order = 2,
	},
}

-- Cosmetic Loadout Catalog (all cosmetic-only; zero gameplay stat differences)
Config.Cosmetics = {
	Flashlights = {
		{
			id = "FL_Standard",
			displayName = "Standard Issue",
			note = "Neutral white facility torch (Free)",
			passKey = nil,
			beamPreview = Color3.fromRGB(232, 238, 245),
		},
		{
			id = "FL_Military",
			displayName = "Military Tactical",
			note = "Warm amber beam tint",
			passKey = "FlashlightSkins",
			beamPreview = Color3.fromRGB(255, 228, 180),
		},
		{
			id = "FL_Vintage",
			displayName = "Vintage Brass",
			note = "Aged golden filament tint",
			passKey = "FlashlightSkins",
			beamPreview = Color3.fromRGB(255, 206, 140),
		},
		{
			id = "FL_EchoTouched",
			displayName = "Echo-Touched",
			note = "0.0 Hz cyan resonance tint",
			passKey = "FlashlightSkins",
			beamPreview = Color3.fromRGB(150, 232, 245),
		},
	},
	Headgear = {
		{
			id = "None",
			displayName = "None",
			note = "Standard operator head (Free)",
			passKey = nil,
		},
		{
			id = "HG_GasMask",
			displayName = "Respirator Gas Mask",
			note = "Sealed subterranean face mask",
			passKey = "OperatorHeadgear",
		},
		{
			id = "HG_HardHat",
			displayName = "Sector 0 Hard Hat",
			note = "Reinforced technician helmet",
			passKey = "OperatorHeadgear",
		},
	},
}

return Config

--!strict
-- ReplicatedStorage.RZ_Shared.Types
-- Shared Luau type definitions for Resonance Zero (Sprint 4)

export type MatchState =
	"Lobby"
	| "Countdown"
	| "Descending"
	| "Act1"
	| "Act2"
	| "Act3"
	| "Ending"

export type EchoState =
	"Patrol"
	| "Investigate"
	| "Chase"
	| "Capture"
	| "LostTrack"

export type PlayerSettings = {
	Sensitivity: number,
	MasterVolume: number,
	SfxVolume: number,
	AmbienceVolume: number,
	GraphicsLow: boolean,
	ReduceFlashing: boolean,
	AllowPlayerScares: boolean,
	HideAvatarHeadgear: boolean,
}

export type EquippedCosmetics = {
	flashlight: string,
	headgear: string,
}

export type PlayerDataPayload = {
	status: "ready" | "loading" | "locked" | "failed" | "newer",
	settings: PlayerSettings,
	unlockedTapes: { string },
	bestTime: number?,
	runs: number,
	phantomTokens: number,
	equipped: EquippedCosmetics,
}

export type LobbySlotInfo = {
	slotIndex: number,
	userId: number?,
	displayName: string?,
	ready: boolean,
}

export type LobbyStatePayload = {
	state: MatchState,
	countdown: number,
	slots: { LobbySlotInfo },
	squadCode: string,
	isPublic: boolean,
	difficulty: string,
	minPlayers: number,
	maxPlayers: number,
	readyCount: number,
}

export type ObjectiveStatePayload = {
	act: number,
	title: string,
	subtitle: string,
	objectiveText: string,
	dampenersDone: number,
	dampenersTotal: number,
	relaysDone: number,
	relaysTotal: number,
	phaseDone: number,
	phaseTotal: number,
	phasePrimedRemaining: { [string]: number }?,
	blastDoorCooldowns: { [string]: number }?,
	escapeTimer: number,
	exitUnlocked: boolean,
	logsFound: number,
	logsTotal: number,
	radioMessage: string?,
}

export type ChaseCuePayload = {
	state: EchoState,
	intensity: number, -- 0..1
	distance: number,
	resonatorDistortion: number, -- 0..1
	mimicPos: Vector3?,
}

export type JumpscarePayload = {
	id: string,
	duration: number,
	text: string,
	intensity: number,
	originPos: Vector3?,
	lookAtPos: Vector3?,
	senderName: string?,
}

export type WorldSfxPayload = {
	soundName: string,
	position: Vector3?,
	maxDist: number?,
	volume: number?,
	pitch: number?,
}

export type AudioCuePayload = {
	key: string,
	position: Vector3?,
	maxDist: number?,
	volume: number?,
	pitch: number?,
	looped: boolean?,
	stop: boolean?,
}

export type LiftSequencePayload = {
	phase: "DoorsClose" | "FloorUpdate" | "BriefingLine" | "RadioCut" | "Jolt" | "Blackout" | "OutsideThreat" | "NoiseTeaser" | "EmergencyRestore" | "DoorsOpen" | "Complete",
	floorLabel: string?,
	subtitle: string?,
	duration: number?,
	threatPos: Vector3?,
}

export type ObjectiveChallengePayload = {
	kind: "Act1TuneStart" | "Act1TuneResult" | "Act2PatternRead" | "Act2RouteStart" | "Act2RouteResult" | "Act3PhaseStart" | "Act3PhaseResult" | "Close" | "MimicDeception",
	attemptId: number?,
	stationId: string?,
	stationName: string?,
	isSolo: boolean?,
	targetFreq: number?,
	targetPhase: number?,
	tolFreq: number?,
	tolPhase: number?,
	windowSec: number?,
	pattern: { string }?,
	corruptedIndex: number?,
	checksumHz: number?,
	cacheDuration: number?,
	targetZoneCenter: number?,
	targetZoneTol: number?,
	ok: boolean?,
	softReset: boolean?,
	message: string?,
}

export type MatchEndPayload = {
	result: "Victory" | "TrueEnding" | "Defeat",
	endingTitle: string,
	endingSummary: string,
	survivors: { string },
	totalPlayers: number,
	logsFound: number,
	logsTotal: number,
	durationSec: number,
}

return {}

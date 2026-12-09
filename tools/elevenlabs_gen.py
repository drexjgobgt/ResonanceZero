"""Generate Resonance Zero audio with ElevenLabs.
Usage: python -I tools/elevenlabs_gen.py <api_key_file> <out_dir> [only_name ...]
The key is read from a file and never printed.
"""
import json, os, sys, urllib.request, urllib.error

KEY = open(sys.argv[1], encoding="utf-8").read().strip()
OUT = sys.argv[2]
ONLY = set(sys.argv[3:])
os.makedirs(OUT, exist_ok=True)

SFX = [
    ("LiftDoorClank", "Heavy steel elevator doors slamming shut and a massive industrial lock bolt clanking into place, reverberant concrete shaft", 2.5, False),
    ("LiftWinchLoop", "Old industrial elevator winch motor droning steadily while descending, deep mechanical hum with faint cable creaks", 8, True),
    ("RadioStaticCut", "Radio transmission breaking into harsh static and a deep low bass hum, then cutting off abruptly to silence", 3, False),
    ("LiftJolt", "Elevator violently jolting and grinding to an emergency stop, metal brake screech and heavy shudder", 3, False),
    ("MetalScrapeOutside", "A long slow metal scrape dragged across a steel elevator door from outside, creepy and muffled", 4, False),
    ("HeavyThudOutside", "One single heavy impact pounding a steel door from outside, deep muffled boom, horror", 1.5, False),
    ("LiftDoorCreak", "Heavy elevator doors grinding open slowly, stuttering and jamming with a high metallic squeal", 4, False),
    ("EchoScreech", "Inhuman distorted screech of a creature made of sound, glitchy resonant shriek with electrical crackle, horror monster scream", 2.5, False),
    ("EchoBreathLoop", "Low distorted rasping creature breathing layered with a resonant electrical hum, eerie", 6, True),
    ("EchoClicks", "Rapid wet clicking and sonar-like chattering from a creature hunting in the dark, horror", 3, False),
    ("EchoCaptureRoar", "Monstrous distorted roar right in your face with an electrical static burst and a bass impact, jumpscare", 2.5, False),
    ("TuneLock", "Analog radio dial locking onto a clear frequency, clean chime with a soft confirming tone", 1.5, False),
    ("TuneFailSpike", "Harsh speaker feedback squeal and a loud distorted noise spike, error", 1.5, False),
    ("LureBeepLoop", "Small electronic noise lure device chirping rhythmic high pitched beeps", 4, True),
    ("LureThrow", "Small metal device thrown and clattering across a concrete floor", 1.5, False),
    ("CoreAlarmLoop", "Industrial facility emergency alarm klaxon wailing in a large concrete chamber", 5, True),
    ("BlastDoorSlam", "Massive blast door slamming shut with a deep hydraulic boom and metallic reverb", 3, False),
    ("SoundproofDoorUnlock", "Heavy airtight door seal releasing with a pressurized hiss and a mechanical latch clunk", 2.5, False),
    # Horror sprint (Mimic v2 / jumpscares v2)
    ("MimicRevealSnarl", "Wet bone cracking neck twist layered with a distorted human voice morphing into a demonic shriek, horror creature reveal", 1.8, False),
    ("TinnitusRingTail", "High pitched ear ringing tinnitus after an explosion, soft decay, muffled slow heartbeat underneath", 3, False),
    ("BreakerSnapCascade", "Heavy industrial electrical relay snapping off followed by a glass light bulb popping, lights dying in a corridor", 1.5, False),
    ("BreathRightBehindNeck", "Very close cold wet exhale right behind the listener's ear in dead silence, followed by a subtle click in the throat, binaural, creepy", 2, False),
    # Blind Act 1 / sight-return cutscenes / Blender flipbook jumpscares
    ("EchoSightAwaken", "Wet tearing flesh as sealed eyelids rip open, then a rising electrical resonance whine and a deep inhuman inhale, horror creature awakening", 4, False),
    ("EchoJumpscareShriek", "Sudden extremely loud inhuman distorted shriek with metallic resonance and wet gurgle, horror jumpscare sting", 1.6, False),
    ("MimicJumpscareScream", "Sudden distorted human scream warping into a glitched demonic screech with bones cracking, horror jumpscare sting", 1.6, False),
    ("EchoBlindListen", "Blind creature in a dark concrete corridor making slow wet clicking sounds and sniffing, listening carefully, quiet and tense", 3.5, False),
]

TTS = [
    # name, voice_id, text, stability, style
    ("RadioBriefing_raw", "onwK4e9ZLuTAKqWW03F9",
     "Team, the main transmitter is locked on an anomalous frequency... zero point zero hertz. "
     "Stabilize the three Acoustic Dampeners below before the system locks down completely. "
     "Remember protocol. Keep your voices low.", 0.45, 0.2),
    ("MimicWhisper_raw", "N2lVS1w4EtoT3dr4eOWO", "Over here... please... help me.", 0.3, 0.6),
    ("NarratorAct1_raw", "JBFqnCBsd6RMkjVDRZzb", "Act one. The Quiet Hum.", 0.6, 0.3),
    ("NarratorAct2_raw", "JBFqnCBsd6RMkjVDRZzb", "Act two. Acoustic Distortion.", 0.6, 0.3),
    ("NarratorAct3_raw", "JBFqnCBsd6RMkjVDRZzb", "Act three. Zero Point.", 0.6, 0.3),
    ("MimicLureComeHere_raw", "N2lVS1w4EtoT3dr4eOWO", "Hey... over here... I found the panel... come look.", 0.25, 0.5),
    ("MimicLureWaitForMe_raw", "N2lVS1w4EtoT3dr4eOWO", "Wait! Don't leave me in the dark!", 0.3, 0.6),
    ("LiftArrivalAlert_raw", "onwK4e9ZLuTAKqWW03F9", "Sub-level zero breach doors unsealed. Warning. Unidentified biosignature detected ahead.", 0.7, 0.1),
    ("NarratorEchoBlindTip_raw", "onwK4e9ZLuTAKqWW03F9", "Listen carefully. The thing down there is blind. It hunts by sound. Move slow... stay quiet.", 0.45, 0.25),
    ("NarratorEchoCanSee_raw", "onwK4e9ZLuTAKqWW03F9", "Wait... the resonance is rewiring it. It's adapting. It can see now. Stay out of its line of sight!", 0.35, 0.45),
    ("NarratorEchoFullSight_raw", "onwK4e9ZLuTAKqWW03F9", "Full sight. Full hearing. It knows this facility better than you do... Run.", 0.35, 0.5),
]

def post(url, payload):
    req = urllib.request.Request(url, data=json.dumps(payload).encode(), method="POST",
                                 headers={"xi-api-key": KEY, "Content-Type": "application/json", "Accept": "audio/mpeg"})
    with urllib.request.urlopen(req, timeout=120) as r:
        return r.read()

for name, prompt, dur, loop in SFX:
    if ONLY and name not in ONLY:
        continue
    path = os.path.join(OUT, name + ".mp3")
    if os.path.exists(path):
        print("skip", name); continue
    body = {"text": prompt, "duration_seconds": dur, "prompt_influence": 0.5}
    if loop:
        body["loop"] = True
        body["model_id"] = "eleven_text_to_sound_v2"
    try:
        data = post("https://api.elevenlabs.io/v1/sound-generation?output_format=mp3_44100_128", body)
        open(path, "wb").write(data); print("ok", name, len(data))
    except urllib.error.HTTPError as e:
        print("FAIL", name, e.code, e.read()[:300])

for name, voice, text, stab, style in TTS:
    if ONLY and name not in ONLY:
        continue
    path = os.path.join(OUT, name + ".mp3")
    if os.path.exists(path):
        print("skip", name); continue
    body = {"text": text, "model_id": "eleven_multilingual_v2",
            "voice_settings": {"stability": stab, "similarity_boost": 0.8, "style": style, "use_speaker_boost": True}}
    try:
        data = post(f"https://api.elevenlabs.io/v1/text-to-speech/{voice}?output_format=mp3_44100_128", body)
        open(path, "wb").write(data); print("ok", name, len(data))
    except urllib.error.HTTPError as e:
        print("FAIL", name, e.code, e.read()[:300])

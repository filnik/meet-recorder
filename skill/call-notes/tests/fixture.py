#!/usr/bin/env python3
# Builds a synthetic Meet Recorder call folder: a 20 s WAV (two `say` voices, or a tone where `say` cannot run),
# with levels.json and voice-activity.json measured from that WAV, plus meta, markers and an optional notes request.
# Usage: fixture.py <parent dir> [project root]   -> prints the call folder
import array
import json
import math
import subprocess
import sys
import wave
from pathlib import Path

NAME = "2026-12-08 1000 Prova Call Notes"
OTHERS = "Good morning everyone. We decided to ship the new login screen on Friday. Marco will write the release notes."
ME = "Fine by me. I will test the build on Android tomorrow morning."
SECONDS, ME_FROM, RATE = 20, 11.0, 16000


def say_samples(voice, text, path):
    """The voice as 16 kHz mono samples, or None where `say` cannot run (a sandbox writes an empty file)."""
    try:
        done = subprocess.run(["say", "-v", voice, "--file-format=WAVE", "--data-format=LEI16@%d" % RATE,
                               "-o", str(path), text], capture_output=True)
    except OSError:
        return None
    if done.returncode != 0 or not path.exists():
        return None
    with wave.open(str(path)) as w:
        ok = (w.getnchannels(), w.getsampwidth(), w.getframerate()) == (1, 2, RATE) and w.getnframes() >= RATE
        samples = array.array("h", w.readframes(w.getnframes()))
    path.unlink()
    return samples if ok else None


def synth_wav(wav):
    """Others speak from 1 s, me from 11 s. Returns "say" or "tone"."""
    total = RATE * SECONDS
    voices = [say_samples(voice, text, wav.with_name(voice + ".wav"))
              for voice, text in (("Samantha", OTHERS), ("Daniel", ME))]
    if all(v is not None for v in voices):
        mix, how = [0] * total, "say"
        for samples, start in zip(voices, (RATE, int(ME_FROM * RATE))):
            for i, x in enumerate(samples[:max(0, total - start)]):
                mix[start + i] += x
        mix = [max(-32768, min(32767, x)) for x in mix]
    else:
        mix, how = [int(8000 * math.sin(2 * math.pi * 220 * i / RATE)) for i in range(total)], "tone"
    with wave.open(str(wav), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(array.array("h", mix).tobytes())
    return how


def levels_db(wav, step=0.1):
    with wave.open(str(wav)) as w:
        rate, data = w.getframerate(), array.array("h", w.readframes(w.getnframes()))
    size, out = int(rate * step), []
    for i in range(0, len(data), size):
        chunk = data[i:i + size]
        rms = math.sqrt(sum(x * x for x in chunk) / len(chunk))
        out.append(round(20 * math.log10(rms / 32768), 1) if rms > 0 else -120.0)
    return out


def segments(db, who, step=0.1):
    out, start = [], None
    for i, value in enumerate(db + [-120.0]):
        if value > -40 and start is None:
            start = i
        elif value <= -40 and start is not None:
            out.append({"start_s": round(start * step, 1), "end_s": round(i * step, 1), "who": who})
            start = None
    return out


def make_call_folder(parent, project_root=None, questions=("Quando esce la nuova schermata di login?",)):
    folder = Path(parent) / NAME
    folder.mkdir(parents=True)
    wav = folder / "audio-16k.wav"
    made_with = synth_wav(wav)
    db, cut = levels_db(wav), int(ME_FROM * 10) - 5
    call_db = [v if i < cut else -120.0 for i, v in enumerate(db)]
    mic_db = [v if i >= cut else -120.0 for i, v in enumerate(db)]

    def write(name, value):
        (folder / name).write_text(json.dumps(value, ensure_ascii=False, indent=1), encoding="utf-8")

    write("levels.json", {"version": 1, "interval_s": 0.1, "call_db": call_db, "mic_db": mic_db})
    write("voice-activity.json", {"version": 1, "bleed_gain_db": None,
                                  "segments": segments(call_db, "others") + segments(mic_db, "me")})
    write("markers.json", {"version": 1, "markers": [{"t_s": 4.0, "note": "decisione login"}]})
    write("meta.json", {"version": 1, "title": "Prova Call Notes", "meet_code": "abc-defg-hij",
                        "start": "2026-12-08T10:00:00+01:00", "end": "2026-12-08T10:00:20+01:00",
                        "duration_s": SECONDS, "video": None, "video_state": "deleted",
                        "delete_after": "2026-12-15T10:00:20+01:00", "not_visible": [], "interrupted_at_s": None})
    if project_root:
        write("notes-request.json", {"version": 1, "questions": list(questions), "project_root": str(project_root),
                                     "account_config_dir": None, "created": "2026-12-08T10:01:00+01:00"})
    return folder, made_with


if __name__ == "__main__":
    made, how = make_call_folder(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else None)
    print(made)
    print("audio: %s" % how, file=sys.stderr)

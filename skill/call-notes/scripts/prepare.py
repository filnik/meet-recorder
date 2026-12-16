#!/usr/bin/env python3
# Phase 1 of the call-notes pipeline: transcribe a Meet Recorder call folder and prepare it for the notes.
# The contract is meet-recorder/docs/contracts.md ("The notes pipeline", step 1).
# Stdlib only; runs on /usr/bin/python3 (3.9), which is what a GUI app finds on its PATH.
# Usage: prepare.py <call folder>
# stdout: one JSON per line {"phase","progress","message"}; on failure the last line is {"error": str} and exit is 1.
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import unicodedata
import urllib.request
from datetime import datetime
from pathlib import Path

WHISPER = os.environ.get("CALL_NOTES_WHISPER", "/opt/homebrew/bin/whisper-cli")
MODELS_DIR = Path(os.environ.get("CALL_NOTES_MODELS_DIR", str(Path.home() / ".cache/whisper.cpp/models")))
MODEL_NAME = "large-v3-turbo-q5_0"
MODEL = ("ggml-large-v3-turbo-q5_0.bin",
         "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q5_0.bin", 100_000_000)
# Silero VAD in ggml format, from the URL that whisper.cpp's own models/download-vad-model.sh uses (v1.9.2).
VAD = ("ggml-silero-v6.2.0.bin",
       os.environ.get("CALL_NOTES_VAD_URL", "https://huggingface.co/ggml-org/whisper-vad/resolve/main/ggml-silero-v6.2.0.bin"),
       100_000)
THREADS = "8"

SPEECH_DB = -40.0      # a 0.1 s level frame above this is speech-level (speech sits near -25 dBFS, silence near -50)
MIN_SPEECH_S = 10.0    # a minute with at least this much speech-level audio should have cues
MIN_COVERED_S = 2.0    # ...and cues that overlap it for at least this long,
MIN_COVERED_RATIO = 0.25  # and for at least this share of its speech-level seconds
TURN_GAP_S = 1.0       # voice-activity segments of the same speaker closer than this are one turn
WHO = ("me", "others", "both")
TS = re.compile(r"(\d+):(\d{2}):(\d{2})[,.](\d{3})\s*-->\s*(\d+):(\d{2}):(\d{2})[,.](\d{3})")


class PrepareError(Exception):
    pass


class Interrupted(PrepareError):
    pass


def emit(phase, progress, message):
    print(json.dumps({"phase": phase, "progress": round(float(progress), 3), "message": message},
                     ensure_ascii=False), flush=True)


def load(path):
    try:
        return json.loads(Path(path).read_text(encoding="utf-8", errors="replace"))
    except FileNotFoundError:
        return None
    except ValueError as e:
        raise PrepareError("%s is not valid JSON: %s" % (path, e))


def ensure_model(name, url, min_size):
    path = MODELS_DIR / name
    if path.exists() and path.stat().st_size >= min_size:
        return path
    part = path.with_name(name + ".part")
    try:
        MODELS_DIR.mkdir(parents=True, exist_ok=True)
        with urllib.request.urlopen(url, timeout=30) as response, open(part, "wb") as out:
            shutil.copyfileobj(response, out)
        if part.stat().st_size < min_size:
            raise OSError("the file is too small (%d bytes)" % part.stat().st_size)
        part.replace(path)
    except Exception as e:
        if part.exists():
            part.unlink()
        if isinstance(e, Interrupted):
            raise
        raise PrepareError("download failed: %s: %s" % (url, e))
    return path


# --- transcript checks (pure) ---------------------------------------------------------------------------------------

def read_cues(srt_path):
    cues = []
    for block in re.split(r"\n\s*\n", Path(srt_path).read_text(encoding="utf-8", errors="replace")):
        lines = block.strip().splitlines()
        for i, line in enumerate(lines):
            m = TS.search(line)
            if m:
                g = [int(x) for x in m.groups()]
                cues.append((g[0] * 3600 + g[1] * 60 + g[2] + g[3] / 1000.0,
                             g[4] * 3600 + g[5] * 60 + g[6] + g[7] / 1000.0,
                             " ".join(lines[i + 1:]).strip()))
                break
    return cues


def norm(text):
    if re.fullmatch(r"\s*[\[(].*[\])]\s*", text):  # [BLANK_AUDIO], (silence)
        return ""
    return " ".join(re.sub(r"[^\w' ]+", " ", text.lower()).split())


def loop_cues(cues):
    """Indexes of the cues inside a whisper loop: the same text 5 times in a row, or 3 times when it has 4+ words."""
    looped, i = set(), 0
    while i < len(cues):
        text, j = norm(cues[i][2]), i
        while j + 1 < len(cues) and norm(cues[j + 1][2]) == text:
            j += 1
        run = j - i + 1
        if text and (run >= 5 or (run >= 3 and len(text.split()) >= 4)):
            looped.update(range(i, j + 1))
        i = j + 1
    return looped


def speech_seconds(levels, mic_open=None):
    """Per minute, the seconds of speech-level audio in what whisper hears: the call track, plus the microphone
    where it is gated in (mic_open: the me/both spans; None = no voice activity, so the whole microphone counts)."""
    step = float(levels.get("interval_s") or 0.1)
    call, mic = levels.get("call_db") or [], levels.get("mic_db") or []
    n = max(len(call), len(mic))
    gate = [mic_open is None] * n
    for start, end in mic_open or []:
        for k in range(max(0, int(start / step)), min(n, int(end / step) + 1)):
            gate[k] = True
    seconds = {}
    for k in range(n):
        if (k < len(call) and call[k] > SPEECH_DB) or (k < len(mic) and mic[k] > SPEECH_DB and gate[k]):
            minute = int(k * step // 60)
            seconds[minute] = seconds.get(minute, 0.0) + step
    return {m: s for m, s in sorted(seconds.items()) if s >= MIN_SPEECH_S}


def first_call_sound(levels):
    """Seconds to the first speech-level frame of the call track: before it nobody else is in the call (the lobby).
    None when the call track never gets there, so a call whose call track stayed silent is checked in full."""
    step = float(levels.get("interval_s") or 0.1)
    for k, db in enumerate(levels.get("call_db") or []):
        if db > SPEECH_DB:
            return k * step
    return None


def lost_minutes(cues, looped, levels, mic_open=None):
    """Minutes whose audio is speech-level but that real (non-loop) cues barely cover. A minute that ends before
    anyone else is heard on the call track is the lobby: what the microphone picks up there is not lost."""
    lobby = first_call_sound(levels) or 0.0
    covered = {}
    for i, (start, end, text) in enumerate(cues):
        if i in looped or not norm(text):
            continue
        for minute in range(int(start // 60), int(max(start, end - 0.001) // 60) + 1):
            covered[minute] = covered.get(minute, 0.0) + min(end, minute * 60 + 60) - max(start, minute * 60)
    return [m for m, speech in speech_seconds(levels, mic_open).items()
            if (m + 1) * 60 > lobby and covered.get(m, 0.0) < max(MIN_COVERED_S, MIN_COVERED_RATIO * speech)]


def check(srt, levels, mic_open):
    cues = read_cues(srt)
    looped = loop_cues(cues)
    return cues, looped, (lost_minutes(cues, looped, levels, mic_open) if levels else [])


# --- turns (pure) ---------------------------------------------------------------------------------------------------

def turns_from(segments):
    turns = []
    for seg in sorted((s for s in segments if s.get("who") in WHO), key=lambda s: s["start_s"]):
        start, end = round(float(seg["start_s"]), 1), round(float(seg["end_s"]), 1)
        if turns and turns[-1]["who"] == seg["who"] and start - turns[-1]["end_s"] <= TURN_GAP_S:
            turns[-1]["end_s"] = max(turns[-1]["end_s"], end)
        else:
            turns.append({"start_s": start, "end_s": end, "who": seg["who"]})
    return turns


def who_spoke(turns, start, end):
    held = {}
    for turn in turns:
        overlap = min(end, turn["end_s"]) - max(start, turn["start_s"])
        if overlap > 0:
            held[turn["who"]] = held.get(turn["who"], 0.0) + overlap
    if not held:
        return "?"
    me, others = held.get("me", 0.0) + held.get("both", 0.0), held.get("others", 0.0) + held.get("both", 0.0)
    if min(me, others) >= 0.3 * sum(held.values()):
        return "both"
    return "me" if me > others else "others"


def clock(seconds):
    """[mm:ss], and [h:mm:ss] from the first hour on, the forms rules.md and verify_quotes.py read."""
    t = int(seconds)
    return "%d:%02d:%02d" % (t // 3600, t // 60 % 60, t % 60) if t >= 3600 else "%02d:%02d" % (t // 60, t % 60)


def by_speaker(cues, turns):
    return "".join("[%s] %s: %s\n" % (clock(start), who_spoke(turns, start, end), text) for start, end, text in cues)


# --- where the notes go (deterministic, so the model never builds a path) ---------------------------------------------

def slugify(text):
    text = unicodedata.normalize("NFKD", text).encode("ascii", "ignore").decode()
    return re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")[:60].strip("-") or "call"


def parse_start(text):
    """meta.json start; Python 3.9 reads neither "Z" nor an offset written +0100."""
    return datetime.fromisoformat(re.sub(r"(?<=\d)([+-]\d{2})(\d{2})$", r"\1:\2", text.replace("Z", "+00:00")))


def stamp_and_slug(folder, meta):
    m = re.match(r"(\d{4}-\d{2}-\d{2}) (\d{4})(?: (.*))?$", folder.name)
    if m:
        stamp, rest = "%s-%s" % (m.group(1), m.group(2)), m.group(3)
    elif meta.get("start"):
        stamp, rest = parse_start(meta["start"]).astimezone().strftime("%Y-%m-%d-%H%M"), None
    else:
        raise PrepareError("cannot date the call: neither the folder name nor meta.json gives a start time")
    slug = slugify(meta.get("title") or rest or meta.get("meet_code") or "call")
    # "… Orbit Daily (2)": a second call of the same minute and title must not overwrite the first one's files.
    repeat = re.search(r" \((\d+)\)$", folder.name)
    return stamp, slug + "-" + repeat.group(1) if repeat else slug


DRAFTS_DIR = "notes-draft"
# The drafts the model writes in the call folder, and the output key place_notes.py copies each one to.
DRAFTS = (("minute.md", "minute"), ("PROVENANCE.md", "provenance"), ("product-updates.md", "proposals"),
          ("tickets.json", "tickets"))


def planned_outputs(folder, request, meta):
    """Where the notes go in the project, or None without a project. Touches nothing: place_notes.py recomputes it."""
    root = request.get("project_root")
    if not root or not Path(root).is_dir():
        return None
    root = Path(root).resolve()
    config = (load(root / ".claude/config/project.json") or {}).get("meeting_notes") or {}

    def inside(key, default):
        path = (root / (config.get(key) or default)).resolve()
        if root not in path.parents:
            raise PrepareError("%s must be a folder inside the project: %s" % (key, path))
        return path

    meetings, media = inside("meetings_dir", "meetings"), inside("media_dir", "media")
    stamp, slug = stamp_and_slug(folder, meta)
    out = media / ("%s-%s" % (stamp, slug))
    return {"minute": str(meetings / ("meeting-%s-%s.md" % (stamp, slug))), "media_dir": str(out),
            "transcript_srt": str(out / "transcript.srt"), "transcript_txt": str(out / "transcript.txt"),
            "provenance": str(out / "PROVENANCE.md"), "proposals": str(out / "product-updates.md"),
            "tickets": str(out / "tickets.json")}


def clear_drafts(folder):
    """Empties notes-draft/ (the folder stays): drafts of an earlier run must never be placed by this one."""
    drafts = folder / DRAFTS_DIR
    if drafts.is_symlink():
        drafts.unlink()
    elif drafts.is_dir():
        for entry in drafts.iterdir():
            if entry.is_dir() and not entry.is_symlink():
                shutil.rmtree(str(entry))
            else:
                entry.unlink()


def project_outputs(folder, request, meta, srt, txt):
    """`planned_outputs` plus the transcript copied into the project and where the model writes its drafts: the
    model never edits a file in the project, place_notes.py copies the drafts there."""
    outputs = planned_outputs(folder, request, meta)
    if outputs is None:
        return None
    out = Path(outputs["media_dir"])
    out.mkdir(parents=True, exist_ok=True)
    for src in (srt, txt):
        dst = out / src.name
        if not dst.exists() or dst.read_bytes() != src.read_bytes():
            shutil.copyfile(src, dst)
    drafts = folder / DRAFTS_DIR
    drafts.mkdir(exist_ok=True)
    outputs["drafts_dir"] = str(drafts)
    outputs["drafts"] = {key: str(drafts / name) for name, key in DRAFTS}
    return outputs


# --- whisper --------------------------------------------------------------------------------------------------------

def whisper_pass(wav, prefix, model, vad, mc0, message):
    for ext in (".srt", ".txt", ".json"):
        if Path(prefix + ext).exists():
            Path(prefix + ext).unlink()
    cmd = [WHISPER, "-m", str(model), "-f", str(wav), "-l", "auto", "-t", THREADS, "-pp", "-of", prefix,
           "-otxt", "-osrt", "-oj"]
    if vad:
        cmd += ["--vad", "-vm", str(vad)]
    if mc0:
        cmd += ["-mc", "0"]
    emit("transcribe", 0, message)
    try:
        proc = subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True, errors="replace")
    except OSError as e:
        raise PrepareError("cannot start whisper-cli (%s): %s" % (WHISPER, e))
    tail = []
    try:
        for line in proc.stderr:
            if line.strip():
                tail = (tail + [line.strip()])[-6:]
            m = re.search(r"progress\s*=\s*(\d+)%", line)
            if m:
                emit("transcribe", min(int(m.group(1)), 99) / 100.0, message)
        code = proc.wait()
    finally:
        if proc.poll() is None:
            proc.kill()
    if code != 0 or not Path(prefix + ".srt").exists():
        raise PrepareError("whisper-cli failed (exit %s): %s" % (code, " | ".join(tail)[-600:]))
    for ext in (".txt", ".json"):
        if not Path(prefix + ext).exists():
            Path(prefix + ext).write_text("" if ext == ".txt" else "{}", encoding="utf-8")


def transcribe(wav, prefix, model, mc0, message):
    """One pass with VAD; without it when the VAD model cannot be had or whisper fails with it. Returns (vad, note)."""
    try:
        vad, note = ensure_model(*VAD), None
    except Interrupted:
        raise
    except PrepareError as e:
        vad, note = None, str(e)
    try:
        whisper_pass(wav, prefix, model, vad, mc0, message)
    except Interrupted:
        raise
    except PrepareError as e:
        if not vad:
            raise
        vad, note = None, "whisper failed with VAD, redone without: %s" % e
        whisper_pass(wav, prefix, model, None, mc0, message)
    return bool(vad), note


def adopt(prefix, transcript_dir):
    for ext in (".srt", ".txt", ".json"):
        Path(prefix + ext).replace(transcript_dir / ("transcript" + ext))


def language(transcript_json):
    try:
        return ((load(transcript_json) or {}).get("result") or {}).get("language") or "und"
    except PrepareError:
        return "und"


# --- main -----------------------------------------------------------------------------------------------------------

def prepare(folder):
    folder = Path(folder).expanduser().resolve()
    if not folder.is_dir():
        raise PrepareError("call folder not found: %s" % folder)
    clear_drafts(folder)
    tdir = folder / "transcript"
    srt, txt, tjson = tdir / "transcript.srt", tdir / "transcript.txt", tdir / "transcript.json"
    first_pass, rejected, mc0_failed = tdir / "first-pass.srt", tdir / "mc0-rejected.srt", tdir / "mc0-failed.txt"
    wav = folder / "audio-16k.wav"
    levels = load(folder / "levels.json")
    meta = load(folder / "meta.json") or {}
    request = load(folder / "notes-request.json") or {}
    info = (load(folder / "prepared.json") or {}).get("transcribe") or {"model": MODEL_NAME, "vad": None,
                                                                         "vad_note": None, "mc0": False}

    if srt.exists() and txt.exists():
        emit("transcribe", 1, "Trascrizione già fatta")
    else:
        if not wav.exists():
            raise PrepareError("audio-16k.wav is missing in %s" % folder)
        tdir.mkdir(exist_ok=True)
        model = ensure_model(*MODEL)
        vad, note = transcribe(wav, str(tdir / ".pass1"), model, False, "Trascrivo")
        adopt(str(tdir / ".pass1"), tdir)
        info = {"model": MODEL_NAME, "vad": vad, "vad_note": note, "mc0": False}

    activity = load(folder / "voice-activity.json")
    segments = (activity or {}).get("segments") or []
    # Without a bleed gain the app writes the whole microphone, so all of it is heard like with no activity file.
    mic_open = None if activity is None or activity.get("bleed_gain_db") is None else [
        (s["start_s"], s["end_s"]) for s in segments if s.get("who") in ("me", "both")]
    cues, looped, lost = check(srt, levels, mic_open)
    if (looped or lost) and wav.exists() and not any(p.exists() for p in (first_pass, rejected, mc0_failed)):
        try:
            vad, note = transcribe(wav, str(tdir / ".mc0"), ensure_model(*MODEL), True,
                                   "Whisper ha perso dei pezzi: rifaccio con -mc 0")
            redo = check(tdir / ".mc0.srt", levels, mic_open)
        except Interrupted:
            raise
        except PrepareError as e:
            # The rerun is optional: the first pass stays, and a retry does not repeat it.
            for ext in (".srt", ".txt", ".json"):
                (tdir / (".mc0" + ext)).unlink(missing_ok=True)
            info["mc0_error"] = str(e)[:300]
            mc0_failed.write_text(info["mc0_error"], encoding="utf-8")
            emit("transcribe", 1, "Il rifacimento con -mc 0 non è riuscito, tengo la prima trascrizione")
        else:
            cues2, looped2, lost2 = redo
            if (len(lost2), len(looped2)) <= (len(lost), len(looped)):
                srt.replace(first_pass)
                adopt(str(tdir / ".mc0"), tdir)
                cues, looped, lost = cues2, looped2, lost2
                info = {"model": MODEL_NAME, "vad": vad, "vad_note": note, "mc0": True}
            else:
                (tdir / ".mc0.srt").replace(rejected)
                for ext in (".txt", ".json"):
                    (tdir / (".mc0" + ext)).unlink()
    info["levels_checked"] = levels is not None
    info["loop_cues"] = len(looped)
    emit("transcribe", 1, "Trascrizione pronta")

    emit("speakers", 0, "Assegno i turni")
    turns = turns_from(segments)
    labelled = tdir / "by-speaker.txt"
    if turns:
        labelled.write_text(by_speaker(cues, turns), encoding="utf-8")
    elif labelled.exists():
        labelled.unlink()
    prepared = {
        "version": 1,
        "language": language(tjson),
        # ok = no speech lost; without levels that cannot be measured, so a loop left in the transcript fails it
        "coverage": {"ok": not lost and (levels is not None or not looped), "lost_minutes": lost,
                     "rerun_mc0": first_pass.exists() or rejected.exists()},
        "turns": turns,
        "markers": (load(folder / "markers.json") or {}).get("markers") or [],
        "questions": request.get("questions") or [],
        "transcribe": info,
        "talk_s": {"me": round(sum(t["end_s"] - t["start_s"] for t in turns if t["who"] != "others"), 1),
                   "others": round(sum(t["end_s"] - t["start_s"] for t in turns if t["who"] != "me"), 1)},
        "outputs": project_outputs(folder, request, meta, srt, txt),
    }
    tmp = folder / "prepared.json.tmp"
    tmp.write_text(json.dumps(prepared, ensure_ascii=False, indent=1), encoding="utf-8")
    tmp.replace(folder / "prepared.json")
    emit("speakers", 1, "Turni assegnati")
    emit("done", 1, "Pronto")


def main(argv):
    def stop(*_):
        raise Interrupted("interrupted")
    signal.signal(signal.SIGTERM, stop)
    try:
        if len(argv) != 2:
            raise PrepareError("usage: prepare.py <call folder>")
        prepare(argv[1])
    except KeyboardInterrupt:
        print(json.dumps({"error": "interrupted"}), flush=True)
        return 1
    except Exception as e:
        print(json.dumps({"error": str(e) if isinstance(e, PrepareError) else "%s: %s" % (type(e).__name__, e)},
                         ensure_ascii=False), flush=True)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))

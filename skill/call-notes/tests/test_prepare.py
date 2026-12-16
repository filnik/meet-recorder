#!/usr/bin/env python3
# Tests of prepare.py on a synthetic call folder, with a fake whisper-cli: no GPU, no network.
# Run from the repository root: python3 -m unittest discover -s skill/call-notes/tests -v
import importlib.util
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
PREPARE = HERE.parent / "scripts" / "prepare.py"
sys.path.insert(0, str(HERE))
import fixture  # noqa: E402

spec = importlib.util.spec_from_file_location("prepare", str(PREPARE))
prepare = importlib.util.module_from_spec(spec)
spec.loader.exec_module(prepare)

FAKE_WHISPER = r'''#!/usr/bin/env python3
# Fake whisper-cli: logs its argv, prints progress on stderr, writes a good or a looping transcript.
import json, os, sys
args = sys.argv[1:]
with open(os.environ["FAKE_WHISPER_LOG"], "a") as log:
    log.write(json.dumps(args) + "\n")
mode, mc0 = os.environ.get("FAKE_WHISPER_MODE", "ok"), "-mc" in args
if mode == "fail" or (mode == "fail_with_vad" and "--vad" in args) or (mode == "mc0_fail" and mc0):
    sys.stderr.write("ggml_metal_buffer_init: error: failed to allocate buffer\n")
    sys.exit(3)
good = [(1.0, 8.0, "Good morning everyone. We decided to ship the new login screen on Friday."),
        (11.0, 16.0, "Fine by me. I will test the build on Android tomorrow morning.")]
loop = good[:1] + [(8.0 + 2 * i, 10.0 + 2 * i, "Thank you.") for i in range(6)]
cues = loop if mode == "loop_always" or (mode in ("loop", "mc0_fail") and not mc0) else good
def ts(t):
    return "%02d:%02d:%02d,%03d" % (t // 3600, t % 3600 // 60, t % 60, round(t % 1 * 1000))
prefix = args[args.index("-of") + 1]
for pct in (50, 100):
    sys.stderr.write("whisper_print_progress_callback: progress = %3d%%\n" % pct)
with open(prefix + ".srt", "w") as f:
    f.write("".join("%d\n%s --> %s\n%s\n\n" % (i + 1, ts(a), ts(b), text) for i, (a, b, text) in enumerate(cues)))
with open(prefix + ".txt", "w") as f:
    f.write("".join(" %s\n" % text for _, _, text in cues))
with open(prefix + ".json", "w") as f:
    json.dump({"result": {"language": "en"}, "transcription": []}, f)
'''


def cue(start, end, text):
    return (float(start), float(end), text)


class PureChecks(unittest.TestCase):
    def test_repeated_cues_are_a_loop_and_normal_speech_is_not(self):
        talk = [cue(0, 5, "So the plan is ready."), cue(5, 6, "Yeah."), cue(6, 7, "Yeah."), cue(7, 9, "Okay then.")]
        self.assertEqual(prepare.loop_cues(talk), set())
        loop = talk + [cue(10 + 2 * i, 12 + 2 * i, "Thank you.") for i in range(5)]
        self.assertEqual(prepare.loop_cues(loop), {4, 5, 6, 7, 8})

    def test_a_long_sentence_three_times_in_a_row_is_a_loop(self):
        cues = [cue(i * 5, i * 5 + 5, "we will see how it goes") for i in range(3)]
        self.assertEqual(prepare.loop_cues(cues), {0, 1, 2})
        self.assertEqual(prepare.loop_cues(cues[:2]), set())

    def test_blank_audio_cues_never_count_as_a_loop(self):
        self.assertEqual(prepare.loop_cues([cue(i, i + 1, "[BLANK_AUDIO]") for i in range(8)]), set())

    def test_lost_minutes_are_speech_minutes_that_only_loop_cues_cover(self):
        loud, quiet = [-25.0] * 600, [-120.0] * 600
        levels = {"version": 1, "interval_s": 0.1, "call_db": loud + quiet + quiet, "mic_db": quiet + loud + quiet}
        cues = [cue(2, 50, "minute zero is transcribed")] + [cue(60 + 10 * i, 70 + 10 * i, "Thank you.") for i in range(6)]
        looped = prepare.loop_cues(cues)
        self.assertEqual(list(prepare.speech_seconds(levels)), [0, 1])
        self.assertEqual(prepare.lost_minutes(cues, looped, levels), [1])
        self.assertEqual(prepare.lost_minutes(cues + [cue(125, 170, "a quiet minute with cues")], looped, levels), [1])
        self.assertEqual(prepare.lost_minutes([cue(2, 50, "zero"), cue(61, 110, "one")], set(), levels), [])

    def test_a_minute_mostly_swallowed_by_a_loop_is_lost(self):
        levels = {"interval_s": 0.1, "call_db": [-25.0] * 600, "mic_db": []}
        loop = [cue(6 + 6 * i, 12 + 6 * i, "Thank you.") for i in range(9)]
        cues = [cue(0, 6, "real words here")] + loop
        self.assertEqual(prepare.lost_minutes(cues, prepare.loop_cues(cues), levels), [0])
        cues = [cue(0, 20, "real words for twenty seconds")] + loop
        self.assertEqual(prepare.lost_minutes(cues, prepare.loop_cues(cues), levels), [])

    def test_a_minute_with_little_loud_audio_is_not_expected_to_have_cues(self):
        levels = {"interval_s": 0.1, "call_db": [-25.0] * 90 + [-120.0] * 510, "mic_db": []}
        self.assertEqual(prepare.speech_seconds(levels), {})

    def test_microphone_noise_outside_my_turns_is_not_expected_in_the_transcript(self):
        levels = {"interval_s": 0.1, "call_db": [-120.0] * 600, "mic_db": [-25.0] * 600}
        self.assertEqual(list(prepare.speech_seconds(levels, None)), [0])
        self.assertEqual(prepare.speech_seconds(levels, []), {})
        self.assertAlmostEqual(prepare.speech_seconds(levels, [(10.0, 40.0)])[0], 30.0, delta=0.2)

    def test_the_lobby_before_anyone_else_is_heard_is_not_lost_and_a_silent_call_track_is_checked_in_full(self):
        quiet, loud = [-120.0] * 600, [-25.0] * 600
        talk = [cue(130, 170, "good morning everyone")]
        levels = {"interval_s": 0.1, "call_db": quiet + quiet[:300] + loud[:300] + loud, "mic_db": loud + quiet + loud}
        self.assertAlmostEqual(prepare.first_call_sound(levels), 90.0)
        self.assertEqual(list(prepare.speech_seconds(levels, None)), [0, 1, 2])
        self.assertEqual(prepare.lost_minutes(talk, set(), levels), [1])
        silent_call = dict(levels, call_db=quiet * 3)
        self.assertIsNone(prepare.first_call_sound(silent_call))
        self.assertEqual(prepare.lost_minutes(talk, set(), silent_call), [0])

    def test_turns_merge_close_segments_of_the_same_speaker_and_keep_the_others(self):
        segments = [{"start_s": 5.0, "end_s": 6.0, "who": "me"}, {"start_s": 0.0, "end_s": 2.0, "who": "others"},
                    {"start_s": 2.5, "end_s": 4.0, "who": "others"}, {"start_s": 8.0, "end_s": 9.0, "who": "me"},
                    {"start_s": 9.2, "end_s": 9.5, "who": "nobody"}]
        self.assertEqual(prepare.turns_from(segments), [
            {"start_s": 0.0, "end_s": 4.0, "who": "others"}, {"start_s": 5.0, "end_s": 6.0, "who": "me"},
            {"start_s": 8.0, "end_s": 9.0, "who": "me"}])

    def test_each_cue_gets_the_speaker_who_holds_most_of_it(self):
        turns = [{"start_s": 0.0, "end_s": 4.0, "who": "others"}, {"start_s": 5.0, "end_s": 9.0, "who": "me"}]
        self.assertEqual(prepare.who_spoke(turns, 0.5, 3.0), "others")
        self.assertEqual(prepare.who_spoke(turns, 3.5, 9.0), "me")
        self.assertEqual(prepare.who_spoke(turns, 2.0, 7.0), "both")
        self.assertEqual(prepare.who_spoke(turns, 20.0, 22.0), "?")

    def test_a_call_past_the_first_hour_is_labelled_h_mm_ss_and_verify_quotes_reads_it(self):
        turns = [{"start_s": 0.0, "end_s": 7000.0, "who": "others"}]
        labelled = prepare.by_speaker([(65.0, 70.0, "early"), (3725.5, 3730.0, "late"), (6252.0, 6260.0, "later")], turns)
        self.assertEqual([line.split(" ")[0] for line in labelled.splitlines()], ["[01:05]", "[1:02:05]", "[1:44:12]"])
        spec = importlib.util.spec_from_file_location("verify_quotes", str(HERE.parent / "scripts" / "verify_quotes.py"))
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        self.assertTrue(module.ANCHOR.fullmatch("[1:44:12]"))
        self.assertFalse(module.ANCHOR.fullmatch("[104:12]"))

    def test_a_second_call_of_the_same_minute_and_title_gets_its_own_slug(self):
        meta = {"title": "Orbit Daily"}
        self.assertEqual(prepare.stamp_and_slug(Path("2026-12-08 1000 Orbit Daily"), meta)[1], "orbit-daily")
        self.assertEqual(prepare.stamp_and_slug(Path("2026-12-08 1000 Orbit Daily (2)"), meta),
                         ("2026-12-08-1000", "orbit-daily-2"))

    def test_an_offset_written_without_a_colon_is_read_on_python_3_9(self):
        self.assertEqual(prepare.parse_start("2026-12-08T10:00:00+0100").utcoffset().total_seconds(), 3600)
        self.assertEqual(prepare.parse_start("2026-12-08T10:00:00Z").utcoffset().total_seconds(), 0)
        stamp, _ = prepare.stamp_and_slug(Path("no date here"), {"start": "2026-12-08T10:00:00+0100", "title": "x"})
        self.assertRegex(stamp, r"^2026-12-08-\d{4}$")

    def test_slug_is_ascii_lowercase_and_never_empty(self):
        self.assertEqual(prepare.slugify("Génesis Daily: più/meno 4.23"), "genesis-daily-piu-meno-4-23")
        self.assertEqual(prepare.slugify("…"), "call")

    def test_a_stop_during_the_vad_download_ends_the_run_and_never_starts_whisper(self):
        def interrupted_download(*_args, **_kwargs):
            (prepare.MODELS_DIR / (prepare.VAD[0] + ".part")).write_bytes(b"\0")
            raise prepare.Interrupted("interrupted")

        passes = []
        saved = (prepare.MODELS_DIR, prepare.urllib.request.urlopen, prepare.whisper_pass)
        with tempfile.TemporaryDirectory() as models:
            prepare.MODELS_DIR = Path(models)
            prepare.urllib.request.urlopen = interrupted_download
            prepare.whisper_pass = lambda *args: passes.append(args)
            try:
                with self.assertRaises(prepare.Interrupted):
                    prepare.ensure_model(*prepare.VAD)
                with self.assertRaises(prepare.Interrupted):
                    prepare.transcribe("audio.wav", "prefix", "model.bin", False, "Trascrivo")
                self.assertEqual(list(Path(models).iterdir()), [])
            finally:
                prepare.MODELS_DIR, prepare.urllib.request.urlopen, prepare.whisper_pass = saved
        self.assertEqual(passes, [])


class Runs(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.base = Path(tempfile.mkdtemp(prefix="call-notes-test-"))
        cls.template, cls.audio = fixture.make_call_folder(cls.base / "template")
        cls.fake = cls.base / "fake-whisper"
        cls.fake.write_text(FAKE_WHISPER)
        cls.fake.chmod(0o755)
        cls.vad_source = cls.base / "vad-source.bin"
        cls.vad_source.write_bytes(b"\0" * 200_000)

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.base, ignore_errors=True)

    def setUp(self):
        self.dir = Path(tempfile.mkdtemp(dir=str(self.base)))
        self.folder = self.dir / fixture.NAME
        shutil.copytree(str(self.template), str(self.folder))
        self.models = self.dir / "models"
        self.models.mkdir()
        with open(self.models / prepare.MODEL[0], "wb") as f:
            f.truncate(prepare.MODEL[2])
        self.log = self.dir / "whisper.log"
        self.log.write_text("")

    def run_prepare(self, mode="ok", vad_url=None, folder=None):
        env = dict(os.environ, CALL_NOTES_WHISPER=str(self.fake), CALL_NOTES_MODELS_DIR=str(self.models),
                   CALL_NOTES_VAD_URL=vad_url or self.vad_source.as_uri(), FAKE_WHISPER_MODE=mode,
                   FAKE_WHISPER_LOG=str(self.log))
        done = subprocess.run([sys.executable, str(PREPARE), str(folder or self.folder)], env=env,
                              capture_output=True, text=True)
        return done.returncode, [json.loads(line) for line in done.stdout.splitlines()]

    def calls(self):
        return [json.loads(line) for line in self.log.read_text().splitlines()]

    def prepared(self):
        return json.loads((self.folder / "prepared.json").read_text())

    def test_a_run_writes_the_transcript_and_prepared_json_and_progress_lines(self):
        code, lines = self.run_prepare()
        self.assertEqual(code, 0, lines)
        for line in lines:
            self.assertEqual(set(line), {"phase", "progress", "message"})
            self.assertTrue(0 <= line["progress"] <= 1)
        self.assertEqual([p for i, p in enumerate(x["phase"] for x in lines) if i == 0 or p != lines[i - 1]["phase"]],
                         ["transcribe", "speakers", "done"])
        self.assertIn(0.5, [x["progress"] for x in lines if x["phase"] == "transcribe"])
        self.assertEqual(lines[-1], {"phase": "done", "progress": 1.0, "message": "Pronto"})
        for name in ("transcript.srt", "transcript.txt", "transcript.json"):
            self.assertTrue((self.folder / "transcript" / name).stat().st_size > 0, name)
        prepared = self.prepared()
        self.assertEqual(prepared["version"], 1)
        self.assertEqual(prepared["language"], "en")
        self.assertEqual(prepared["coverage"], {"ok": True, "lost_minutes": [], "rerun_mc0": False})
        self.assertEqual(prepared["markers"], [{"t_s": 4.0, "note": "decisione login"}])
        self.assertEqual(prepared["questions"], [])
        self.assertIsNone(prepared["outputs"])
        self.assertEqual(prepared["transcribe"], {"model": "large-v3-turbo-q5_0", "vad": True, "vad_note": None,
                                                  "mc0": False, "levels_checked": True, "loop_cues": 0})
        self.assertTrue(prepared["turns"])
        for turn in prepared["turns"]:
            self.assertEqual(set(turn), {"start_s", "end_s", "who"})
            self.assertIn(turn["who"], ("me", "others", "both"))
        call = self.calls()[0]
        self.assertEqual(call[call.index("-vm") + 1], str(self.models / prepare.VAD[0]))
        self.assertIn("--vad", call)
        self.assertNotIn("-mc", call)

    def test_the_vad_model_is_downloaded_once(self):
        self.run_prepare()
        self.assertEqual((self.models / prepare.VAD[0]).stat().st_size, 200_000)
        self.vad_source.rename(self.vad_source.with_suffix(".gone"))
        try:
            shutil.rmtree(str(self.folder / "transcript"))
            code, _ = self.run_prepare()
        finally:
            self.vad_source.with_suffix(".gone").rename(self.vad_source)
        self.assertEqual(code, 0)
        self.assertIn("--vad", self.calls()[-1])

    def test_a_failed_vad_download_transcribes_without_vad_and_says_so(self):
        code, _ = self.run_prepare(vad_url="file:///nowhere/ggml-silero.bin")
        self.assertEqual(code, 0)
        self.assertNotIn("--vad", self.calls()[0])
        info = self.prepared()["transcribe"]
        self.assertIs(info["vad"], False)
        self.assertIn("download failed", info["vad_note"])
        self.assertFalse(list(self.models.glob("*.part")))

    def test_whisper_failing_only_with_vad_is_redone_without_it(self):
        code, _ = self.run_prepare(mode="fail_with_vad")
        self.assertEqual(code, 0)
        self.assertEqual(["--vad" in call for call in self.calls()], [True, False])
        self.assertIn("redone without", self.prepared()["transcribe"]["vad_note"])

    def test_a_loop_triggers_one_rerun_with_mc0_and_its_transcript_is_adopted(self):
        code, lines = self.run_prepare(mode="loop")
        self.assertEqual(code, 0, lines)
        self.assertEqual(["-mc" in call for call in self.calls()], [False, True])
        self.assertIn("-mc 0", " ".join(x["message"] for x in lines))
        prepared = self.prepared()
        self.assertEqual(prepared["coverage"], {"ok": True, "lost_minutes": [], "rerun_mc0": True})
        self.assertIs(prepared["transcribe"]["mc0"], True)
        self.assertNotIn("Thank you", (self.folder / "transcript/transcript.srt").read_text())
        self.assertIn("Thank you", (self.folder / "transcript/first-pass.srt").read_text())

    def test_a_loop_that_survives_mc0_is_counted_and_not_retried(self):
        quiet = [-120.0] * 200
        (self.folder / "levels.json").write_text(json.dumps(
            {"version": 1, "interval_s": 0.1, "call_db": [-25.0 if 10 <= i < 80 else -120.0 for i in range(200)],
             "mic_db": quiet}))
        self.run_prepare(mode="loop_always")
        self.assertEqual(self.prepared()["coverage"], {"ok": True, "lost_minutes": [], "rerun_mc0": True})
        self.assertEqual(self.prepared()["transcribe"]["loop_cues"], 6)
        self.assertIs(self.prepared()["transcribe"]["mc0"], True)
        code, _ = self.run_prepare(mode="loop_always")
        self.assertEqual(code, 0)
        self.assertEqual(len(self.calls()), 2)

    def test_without_levels_a_loop_left_in_the_transcript_fails_the_coverage(self):
        (self.folder / "levels.json").unlink()
        self.run_prepare(mode="loop_always")
        self.assertEqual(self.prepared()["coverage"], {"ok": False, "lost_minutes": [], "rerun_mc0": True})
        self.assertIs(self.prepared()["transcribe"]["levels_checked"], False)
        self.assertEqual(len(self.calls()), 2)

    def test_a_speech_minute_without_cues_is_lost(self):
        levels = json.loads((self.folder / "levels.json").read_text())
        rest_of_minute_zero = [-120.0] * (600 - len(levels["call_db"]))
        levels["call_db"] += rest_of_minute_zero + [-25.0] * 600
        levels["mic_db"] += rest_of_minute_zero + [-120.0] * 600
        (self.folder / "levels.json").write_text(json.dumps(levels))
        self.run_prepare()
        self.assertEqual(self.prepared()["coverage"], {"ok": False, "lost_minutes": [1], "rerun_mc0": True})

    def test_a_failing_mc0_rerun_keeps_the_first_pass_and_is_not_retried(self):
        code, lines = self.run_prepare(mode="mc0_fail")
        self.assertEqual(code, 0, lines)
        calls = len(self.calls())
        self.assertTrue(any(["-mc" in call for call in self.calls()]))
        self.assertIn("Thank you", (self.folder / "transcript/transcript.srt").read_text())
        self.assertIn("failed to allocate buffer", self.prepared()["transcribe"]["mc0_error"])
        self.assertIs(self.prepared()["transcribe"]["mc0"], False)
        self.assertEqual(list((self.folder / "transcript").glob(".mc0*")), [])
        code, _ = self.run_prepare(mode="mc0_fail")
        self.assertEqual(code, 0)
        self.assertEqual(len(self.calls()), calls)

    def test_without_a_bleed_gain_the_whole_microphone_counts_for_the_coverage(self):
        quiet = [-120.0] * 1200
        levels = {"version": 1, "interval_s": 0.1, "call_db": quiet, "mic_db": [-120.0] * 600 + [-25.0] * 600}
        (self.folder / "levels.json").write_text(json.dumps(levels))
        self.run_prepare()
        self.assertEqual(self.prepared()["coverage"]["lost_minutes"], [1])
        activity = json.loads((self.folder / "voice-activity.json").read_text())
        activity["bleed_gain_db"] = -20.0
        (self.folder / "voice-activity.json").write_text(json.dumps(activity))
        self.run_prepare()
        self.assertEqual(self.prepared()["coverage"]["lost_minutes"], [])

    def test_a_second_run_skips_whisper_and_refreshes_the_questions(self):
        self.run_prepare()
        project = self.dir / "project"
        project.mkdir()
        (self.folder / "notes-request.json").write_text(json.dumps(
            {"version": 1, "questions": ["Chi scrive le note?"], "project_root": str(project),
             "account_config_dir": None, "created": "2026-12-08T10:01:00+01:00"}))
        code, lines = self.run_prepare(mode="fail")
        self.assertEqual(code, 0, lines)
        self.assertEqual(len(self.calls()), 1)
        self.assertEqual(self.prepared()["questions"], ["Chi scrive le note?"])
        self.assertIs(self.prepared()["transcribe"]["vad"], True)

    def test_outputs_follow_the_project_config_and_the_transcript_is_copied_there(self):
        project = self.dir / "project"
        (project / ".claude/config").mkdir(parents=True)
        (project / ".claude/config/project.json").write_text(json.dumps(
            {"locale": "it", "meeting_notes": {"meetings_dir": "docs/riunioni", "media_dir": "archivio"}}))
        (self.folder / "notes-request.json").write_text(json.dumps({"version": 1, "questions": [],
                                                                     "project_root": str(project)}))
        code, lines = self.run_prepare()
        self.assertEqual(code, 0, lines)
        root, media = project.resolve(), project.resolve() / "archivio/2026-12-08-1000-prova-call-notes"
        self.assertEqual(self.prepared()["outputs"], {
            "minute": str(root / "docs/riunioni/meeting-2026-12-08-1000-prova-call-notes.md"),
            "media_dir": str(media), "transcript_srt": str(media / "transcript.srt"),
            "transcript_txt": str(media / "transcript.txt"), "provenance": str(media / "PROVENANCE.md"),
            "proposals": str(media / "product-updates.md"), "tickets": str(media / "tickets.json"),
            "drafts_dir": str(self.folder.resolve() / "notes-draft"),
            "drafts": {"minute": str(self.folder.resolve() / "notes-draft/minute.md"),
                       "provenance": str(self.folder.resolve() / "notes-draft/PROVENANCE.md"),
                       "proposals": str(self.folder.resolve() / "notes-draft/product-updates.md"),
                       "tickets": str(self.folder.resolve() / "notes-draft/tickets.json")}})
        self.assertTrue((self.folder / "notes-draft").is_dir())
        self.assertEqual((media / "transcript.srt").read_bytes(),
                         (self.folder / "transcript/transcript.srt").read_bytes())
        self.assertTrue((media / "transcript.txt").exists())

    def test_leftover_drafts_are_emptied_at_every_run_and_the_folder_stays(self):
        self.run_prepare()
        drafts = self.folder / "notes-draft"
        drafts.mkdir(exist_ok=True)
        (drafts / "minute.md").write_text("old\n")
        (drafts / "sub").mkdir()
        (drafts / "sub" / "x.md").write_text("old\n")
        (drafts / "link").symlink_to(self.dir)
        (self.folder / "notes-placed.json").write_text("{}")
        self.run_prepare()
        self.assertTrue(drafts.is_dir())
        self.assertEqual(list(drafts.iterdir()), [])
        self.assertTrue((self.folder / "notes-placed.json").exists())
        self.assertTrue(self.dir.is_dir())

    def test_default_dirs_are_meetings_and_media_and_a_dir_outside_the_project_is_refused(self):
        project = self.dir / "project"
        (project / ".claude/config").mkdir(parents=True)
        (self.folder / "notes-request.json").write_text(json.dumps({"version": 1, "questions": [],
                                                                     "project_root": str(project)}))
        self.run_prepare()
        outputs = self.prepared()["outputs"]
        self.assertEqual(outputs["minute"],
                         str(project.resolve() / "meetings/meeting-2026-12-08-1000-prova-call-notes.md"))
        self.assertEqual(outputs["media_dir"], str(project.resolve() / "media/2026-12-08-1000-prova-call-notes"))
        (project / ".claude/config/project.json").write_text(json.dumps({"meeting_notes": {"media_dir": "../out"}}))
        code, lines = self.run_prepare()
        self.assertEqual(code, 1)
        self.assertIn("media_dir must be a folder inside the project", lines[-1]["error"])
        self.assertFalse((self.dir / "out").exists())

    def test_turns_are_labelled_on_the_cues_for_the_notes(self):
        self.run_prepare()
        labelled = (self.folder / "transcript/by-speaker.txt").read_text().splitlines()
        self.assertEqual(len(labelled), 2)
        self.assertTrue(labelled[0].startswith("[00:01] "))
        self.assertTrue(labelled[1].startswith("[00:11] "))
        talk = self.prepared()["talk_s"]
        self.assertEqual(set(talk), {"me", "others"})

    def test_a_whisper_failure_ends_with_an_error_line_and_a_failing_exit(self):
        code, lines = self.run_prepare(mode="fail", vad_url="file:///nowhere/vad.bin")
        self.assertEqual(code, 1)
        self.assertEqual(set(lines[-1]), {"error"})
        self.assertIn("failed to allocate buffer", lines[-1]["error"])
        self.assertFalse((self.folder / "transcript/transcript.srt").exists())
        self.assertFalse((self.folder / "prepared.json").exists())

    def test_a_missing_folder_and_a_missing_wav_are_clean_errors(self):
        code, lines = self.run_prepare(folder=self.dir / "nope")
        self.assertEqual((code, set(lines[-1])), (1, {"error"}))
        (self.folder / "audio-16k.wav").unlink()
        code, lines = self.run_prepare()
        self.assertEqual(code, 1)
        self.assertIn("audio-16k.wav is missing", lines[-1]["error"])
        self.assertEqual(self.calls(), [])


if __name__ == "__main__":
    unittest.main()

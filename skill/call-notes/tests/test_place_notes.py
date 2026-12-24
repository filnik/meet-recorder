#!/usr/bin/env python3
# Tests of place_notes.py: the drafts of the call folder go into the project, and nowhere else.
# Run from the repository root: python3 -m unittest discover -s skill/call-notes/tests -v
import importlib.util
import io
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

PLACE = Path(__file__).resolve().parent.parent / "scripts" / "place_notes.py"
NAME = "2026-12-08 1000 Prova Call Notes"
STEM = "2026-12-08-1000-prova-call-notes"


class PlaceNotes(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.dir = Path(self.tmp.name).resolve()
        self.project = self.dir / "project"
        self.project.mkdir()
        self.folder = self.dir / "calls" / NAME
        (self.folder / "transcript").mkdir(parents=True)
        (self.folder / "meta.json").write_text(json.dumps(
            {"version": 1, "title": "Prova Call Notes", "start": "2026-12-08T10:00:00+01:00",
             "video_state": "quarantine"}))
        self.request({"version": 1, "questions": [], "project_root": str(self.project)})
        self.draft("minute.md", "# minute\n")
        self.draft("PROVENANCE.md", "provenance\n")

    def request(self, value):
        (self.folder / "notes-request.json").write_text(json.dumps(value))

    def draft(self, name, text):
        drafts = self.folder / "notes-draft"
        drafts.mkdir(exist_ok=True)
        (drafts / name).write_text(text, encoding="utf-8")

    def run_place(self, folder=None, env=None):
        environ = {k: v for k, v in os.environ.items() if k != "MEET_RECORDER_CALL_FOLDER"}
        environ.update(env or {})
        done = subprocess.run([sys.executable, str(PLACE), str(folder or self.folder)], capture_output=True,
                              text=True, env=environ)
        return done.returncode, done.stdout, done.stderr

    @property
    def minute(self):
        return self.project / ("meetings/meeting-%s.md" % STEM)

    @property
    def media(self):
        return self.project / ("media/" + STEM)

    def test_the_drafts_go_to_meetings_and_media_and_the_paths_are_printed(self):
        self.draft("product-updates.md", "proposals\n")
        code, out, err = self.run_place()
        self.assertEqual(code, 0, err)
        self.assertEqual(self.minute.read_text(), "# minute\n")
        self.assertEqual((self.media / "PROVENANCE.md").read_text(), "provenance\n")
        self.assertEqual((self.media / "product-updates.md").read_text(), "proposals\n")
        self.assertFalse((self.media / "tickets.json").exists())
        files = json.loads(out)["files"]
        self.assertEqual(files["minute"], str(self.minute))
        self.assertEqual(files["provenance"], str(self.media / "PROVENANCE.md"))
        self.assertEqual(files["proposals"], str(self.media / "product-updates.md"))
        self.assertIsNone(files["tickets"])
        self.assertEqual(sorted(json.loads(out)["placed"]),
                         sorted([str(self.minute), str(self.media / "PROVENANCE.md"), str(self.media / "product-updates.md")]))
        self.assertEqual(os.listdir(self.folder / "notes-draft").count("minute.md"), 1)

    def test_the_folders_of_the_project_config_are_used(self):
        (self.project / ".claude/config").mkdir(parents=True)
        (self.project / ".claude/config/project.json").write_text(json.dumps(
            {"meeting_notes": {"meetings_dir": "docs/riunioni", "media_dir": "archivio"}}))
        code, out, err = self.run_place()
        self.assertEqual(code, 0, err)
        self.assertTrue((self.project / ("docs/riunioni/meeting-%s.md" % STEM)).exists())
        self.assertTrue((self.project / ("archivio/%s/PROVENANCE.md" % STEM)).exists())

    def test_the_same_content_again_is_fine_and_a_newer_draft_replaces_what_it_placed_before(self):
        self.assertEqual(self.run_place()[0], 0)
        self.assertEqual(self.run_place()[0], 0)
        self.draft("minute.md", "# second run\n")
        code, _, err = self.run_place()
        self.assertEqual(code, 0, err)
        self.assertEqual(self.minute.read_text(), "# second run\n")

    def test_a_file_that_differs_and_was_not_placed_here_is_never_overwritten_and_nothing_is_written(self):
        self.minute.parent.mkdir(parents=True)
        self.minute.write_text("written by hand\n")
        code, out, err = self.run_place()
        self.assertEqual(code, 1)
        self.assertEqual(out, "")
        self.assertIn(str(self.minute), err)
        self.assertEqual(self.minute.read_text(), "written by hand\n")
        self.assertFalse((self.media / "PROVENANCE.md").exists())

    def test_a_file_edited_after_it_was_placed_is_kept(self):
        self.assertEqual(self.run_place()[0], 0)
        self.minute.write_text("edited by the user\n")
        self.draft("minute.md", "# second run\n")
        code, _, err = self.run_place()
        self.assertEqual(code, 1, err)
        self.assertEqual(self.minute.read_text(), "edited by the user\n")

    def test_the_record_is_in_the_call_folder_and_a_placed_json_in_the_drafts_is_ignored(self):
        self.assertEqual(self.run_place()[0], 0)
        self.assertTrue((self.folder / "notes-placed.json").exists())
        self.assertFalse((self.folder / "notes-draft" / "placed.json").exists())
        self.minute.write_text("edited by the user\n")
        digest = __import__("hashlib").sha256(b"edited by the user\n").hexdigest()
        (self.folder / "notes-draft" / "placed.json").write_text(json.dumps({str(self.minute): digest}))
        self.draft("minute.md", "# second run\n")
        code, _, err = self.run_place()
        self.assertEqual(code, 1, err)
        self.assertEqual(self.minute.read_text(), "edited by the user\n")

    def test_a_folder_that_is_a_link_out_of_the_project_is_refused(self):
        outside = self.dir / "outside"
        outside.mkdir()
        (self.project / "meetings").symlink_to(outside)
        code, _, err = self.run_place()
        self.assertEqual(code, 1)
        self.assertIn("inside the project", err)
        self.assertEqual(os.listdir(outside), [])

    def test_a_dated_media_folder_that_is_a_link_out_of_the_project_is_refused(self):
        outside = self.dir / "outside"
        outside.mkdir()
        (self.project / "media").mkdir()
        (self.project / "media" / STEM).symlink_to(outside)
        code, _, err = self.run_place()
        self.assertEqual(code, 1)
        self.assertIn("outside the project", err)
        self.assertEqual(os.listdir(outside), [])
        self.assertFalse(self.minute.exists())

    def test_a_destination_that_is_a_link_is_refused_even_inside_the_project(self):
        (self.project / "meetings").mkdir()
        target = self.project / "elsewhere.md"
        target.write_text("keep\n")
        self.minute.symlink_to(target)
        code, _, err = self.run_place()
        self.assertEqual(code, 1)
        self.assertIn("link", err)
        self.assertEqual(target.read_text(), "keep\n")

    def test_a_config_folder_outside_the_project_is_refused(self):
        (self.project / ".claude/config").mkdir(parents=True)
        (self.project / ".claude/config/project.json").write_text(json.dumps({"meeting_notes": {"media_dir": "../out"}}))
        code, _, err = self.run_place()
        self.assertEqual(code, 1)
        self.assertIn("media_dir must be a folder inside the project", err)
        self.assertFalse((self.dir / "out").exists())

    def test_a_missing_draft_or_project_fails_and_a_draft_that_is_a_link_is_refused(self):
        (self.folder / "notes-draft" / "PROVENANCE.md").unlink()
        code, _, err = self.run_place()
        self.assertEqual(code, 1)
        self.assertIn("missing draft", err)
        (self.folder / "notes-draft" / "PROVENANCE.md").symlink_to(self.dir / "calls")
        self.assertEqual(self.run_place()[0], 1)
        self.request({"version": 1, "questions": []})
        code, _, err = self.run_place()
        self.assertEqual(code, 1)
        self.assertIn("project_root", err)
        self.assertFalse(self.minute.exists())

    def test_the_call_folder_name_with_a_repeat_number_gets_its_own_files(self):
        second = self.dir / "calls" / (NAME + " (2)")
        second.mkdir()
        for name in ("meta.json", "notes-request.json"):
            (second / name).write_text((self.folder / name).read_text())
        (second / "notes-draft").mkdir()
        (second / "notes-draft" / "minute.md").write_text("# two\n")
        (second / "notes-draft" / "PROVENANCE.md").write_text("two\n")
        self.assertEqual(self.run_place()[0], 0)
        done = subprocess.run([sys.executable, str(PLACE), str(second)], capture_output=True, text=True)
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertEqual(self.minute.read_text(), "# minute\n")
        self.assertTrue((self.project / ("meetings/meeting-%s-2.md" % STEM)).exists())

    def test_a_folder_other_than_the_one_of_the_run_is_refused(self):
        other = self.dir / "calls" / "2026-12-09 1000 Altra"
        (other / "notes-draft").mkdir(parents=True)
        for name in ("meta.json", "notes-request.json"):
            (other / name).write_text((self.folder / name).read_text())
        for name in ("minute.md", "PROVENANCE.md"):
            (other / "notes-draft" / name).write_text("x\n")
        code, _, err = self.run_place(other, {"MEET_RECORDER_CALL_FOLDER": str(self.folder)})
        self.assertEqual(code, 1)
        self.assertIn("belongs to", err)
        self.assertFalse((self.project / "meetings").exists())
        link = self.dir / "link"
        link.symlink_to(self.folder)
        self.assertEqual(self.run_place(link, {"MEET_RECORDER_CALL_FOLDER": str(self.folder)})[0], 0)
        self.assertEqual(self.run_place(env={"MEET_RECORDER_CALL_FOLDER": str(self.folder)})[0], 0)

    def test_a_folder_inside_notes_draft_is_refused_even_with_the_app_files_in_it(self):
        inner = self.folder / "notes-draft" / "fake"
        inner.mkdir()
        for name in ("meta.json", "notes-request.json"):
            (inner / name).write_text((self.folder / name).read_text())
        for name in ("minute.md", "PROVENANCE.md"):
            (inner / name).write_text("x\n")
        (self.folder / "notes-draft" / "minute.md").unlink()
        code, _, err = self.run_place(inner)
        self.assertEqual(code, 1)
        self.assertIn("notes-draft", err)
        self.assertEqual(self.run_place(inner, {"MEET_RECORDER_CALL_FOLDER": str(inner)})[0], 1)
        self.assertFalse((self.project / "meetings").exists())

    def test_a_folder_without_the_meta_json_of_the_app_is_refused(self):
        (self.folder / "meta.json").write_text(json.dumps({"title": "x"}))
        code, _, err = self.run_place()
        self.assertEqual(code, 1)
        self.assertIn("meta.json", err)
        (self.folder / "meta.json").unlink()
        self.assertEqual(self.run_place()[0], 1)
        self.assertFalse(self.minute.exists())

    def test_a_failure_halfway_writes_nothing_and_leaves_no_temporary_file(self):
        self.media.mkdir(parents=True)
        self.media.chmod(0o555)
        self.addCleanup(self.media.chmod, 0o755)
        code, out, err = self.run_place()
        self.assertEqual(code, 1)
        self.assertEqual(out, "")
        self.assertFalse(self.minute.exists())
        self.assertFalse((self.project / "meetings").exists())
        self.assertEqual(os.listdir(self.media), [])
        self.assertFalse((self.folder / "notes-placed.json").exists())
        self.media.chmod(0o755)
        self.assertEqual(self.run_place()[0], 0)

    def test_the_placed_files_get_the_mode_of_the_old_file_or_the_default_one(self):
        mask = os.umask(0)
        os.umask(mask)
        self.assertEqual(self.run_place()[0], 0)
        self.assertEqual(self.minute.stat().st_mode & 0o777, 0o666 & ~mask)
        self.minute.chmod(0o640)
        self.draft("minute.md", "# second run\n")
        self.assertEqual(self.run_place()[0], 0)
        self.assertEqual(self.minute.read_text(), "# second run\n")
        self.assertEqual(self.minute.stat().st_mode & 0o777, 0o640)

    def test_a_call_folder_that_cannot_take_the_record_leaves_the_project_untouched(self):
        self.folder.chmod(0o555)
        self.addCleanup(self.folder.chmod, 0o755)
        code, out, err = self.run_place()
        self.assertEqual(code, 1)
        self.assertEqual(out, "")
        self.assertIn("Errno", err)
        self.assertFalse((self.project / "meetings").exists())
        self.assertFalse((self.project / "media").exists())
        self.folder.chmod(0o755)
        self.assertEqual(self.run_place()[0], 0)
        self.assertTrue((self.folder / "notes-placed.json").exists())

    def test_retargeted_project_link_is_rejected_before_writing(self):
        alias = self.dir / "project-alias"
        alias.symlink_to(self.project, target_is_directory=True)
        request = {"project_root": str(alias)}
        self.request(request)
        spec = importlib.util.spec_from_file_location("place_notes_under_test", PLACE)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        meta = json.loads((self.folder / "meta.json").read_text())
        plan = module.prepare.planned_outputs(self.folder, request, meta)
        (self.folder / "prepared.json").write_text(json.dumps({"outputs": plan}))
        self.assertEqual(self.run_place()[0], 0)
        record = (self.folder / "notes-placed.json").read_bytes()
        other = self.dir / "orbit-app"
        other.mkdir()
        alias.unlink()
        alias.symlink_to(other, target_is_directory=True)
        code, _, err = self.run_place()
        self.assertEqual(code, 1)
        self.assertIn("Prepare the call again", err)
        self.assertEqual(list(other.iterdir()), [])
        self.assertEqual((self.folder / "notes-placed.json").read_bytes(), record)

    def test_an_edit_after_preflight_keeps_the_edit_and_rolls_back_earlier_replacements(self):
        self.assertEqual(self.run_place()[0], 0)
        record = (self.folder / "notes-placed.json").read_text()
        self.draft("minute.md", "# second run\n")
        self.draft("PROVENANCE.md", "second provenance\n")
        spec = importlib.util.spec_from_file_location("place_notes_under_test", str(PLACE))
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        provenance = self.media / "PROVENANCE.md"
        real_keep = module.keep

        def keep(dest):
            backup = real_keep(dest)
            if Path(dest) == provenance:
                self.assertEqual(self.minute.read_text(), "# second run\n")
                provenance.write_text("editor change\n")
            return backup

        with mock.patch.object(module, "keep", keep), \
                mock.patch.dict(os.environ, {"MEET_RECORDER_CALL_FOLDER": str(self.folder)}):
            with self.assertRaisesRegex(module.PlaceError, "not overwriting files"):
                module.place(self.folder)
        self.assertEqual(self.minute.read_text(), "# minute\n")
        self.assertEqual(provenance.read_text(), "editor change\n")
        self.assertEqual((self.folder / "notes-placed.json").read_text(), record)

    def test_rollback_preserves_an_edit_to_a_placed_minute_and_keeps_its_backup(self):
        self.assertEqual(self.run_place()[0], 0)
        record = (self.folder / "notes-placed.json").read_text()
        self.draft("minute.md", "# second run\n")
        self.draft("PROVENANCE.md", "second provenance\n")
        spec = importlib.util.spec_from_file_location("place_notes_under_test", str(PLACE))
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        provenance = self.media / "PROVENANCE.md"
        real_keep = module.keep

        def keep(dest):
            backup = real_keep(dest)
            if Path(dest) == provenance:
                self.assertEqual(self.minute.read_text(), "# second run\n")
                # Save in place so the new digest, rather than a different inode, detects the edit.
                self.minute.write_text("# editor minute\n")
                provenance.write_text("editor provenance\n")
            return backup

        with mock.patch.object(module, "keep", keep), \
                mock.patch.dict(os.environ, {"MEET_RECORDER_CALL_FOLDER": str(self.folder)}), \
                mock.patch("sys.stderr", new_callable=io.StringIO) as stderr:
            self.assertEqual(module.main(["place_notes.py", str(self.folder)]), 1)
        self.assertEqual(self.minute.read_text(), "# editor minute\n")
        self.assertEqual(provenance.read_text(), "editor provenance\n")
        backups = list(self.minute.parent.glob(self.minute.name + ".rollback-backup-*"))
        self.assertEqual(len(backups), 1)
        self.assertEqual(backups[0].read_text(), "# minute\n")
        self.assertIn("rollback conflict", stderr.getvalue())
        self.assertIn(str(backups[0]), stderr.getvalue())
        self.assertEqual((self.folder / "notes-placed.json").read_text(), record)

    def test_an_edit_to_an_identical_destination_is_detected_before_committing_the_record(self):
        self.assertEqual(self.run_place()[0], 0)
        record = (self.folder / "notes-placed.json").read_text()
        self.draft("minute.md", "# second run\n")
        spec = importlib.util.spec_from_file_location("place_notes_under_test", str(PLACE))
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        provenance = self.media / "PROVENANCE.md"
        real_replace = os.replace

        def replace(src, dest):
            real_replace(src, dest)
            if Path(dest) == self.minute:
                provenance.write_text("editor provenance\n")

        with mock.patch.object(module.os, "replace", replace), \
                mock.patch.dict(os.environ, {"MEET_RECORDER_CALL_FOLDER": str(self.folder)}):
            with self.assertRaisesRegex(module.PlaceError, "not overwriting files"):
                module.place(self.folder)
        self.assertEqual(self.minute.read_text(), "# minute\n")
        self.assertEqual(provenance.read_text(), "editor provenance\n")
        self.assertEqual((self.folder / "notes-placed.json").read_text(), record)

    def test_a_rename_that_fails_halfway_puts_back_the_files_already_replaced_and_keeps_the_record(self):
        self.assertEqual(self.run_place()[0], 0)
        record = (self.folder / "notes-placed.json").read_text()
        self.draft("minute.md", "# second run\n")
        self.draft("PROVENANCE.md", "second provenance\n")
        spec = importlib.util.spec_from_file_location("place_notes_under_test", str(PLACE))
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        real = os.replace

        def replace(src, dst):
            if str(dst).endswith("PROVENANCE.md") and ".place-keep-" not in str(src):
                raise OSError(28, "No space left on device")
            real(src, dst)

        with mock.patch.object(module.os, "replace", replace), \
                mock.patch.dict(os.environ, {"MEET_RECORDER_CALL_FOLDER": str(self.folder)}):
            with self.assertRaises(OSError):
                module.place(str(self.folder))
        self.assertEqual(self.minute.read_text(), "# minute\n")
        self.assertEqual((self.media / "PROVENANCE.md").read_text(), "provenance\n")
        self.assertEqual((self.folder / "notes-placed.json").read_text(), record)
        leftovers = [(str(d), p) for d in (self.minute.parent, self.media, self.folder) for p in os.listdir(d) if p.startswith(".")]
        self.assertEqual(leftovers, [])
        self.assertEqual(self.run_place()[0], 0)
        self.assertEqual(self.minute.read_text(), "# second run\n")


if __name__ == "__main__":
    unittest.main()

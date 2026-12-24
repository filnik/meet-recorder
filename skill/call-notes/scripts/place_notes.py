#!/usr/bin/env python3
# Last step of the notes: copies the drafts the model wrote in <call folder>/notes-draft/ to their places in the project
# (meetings/ and media/, or the folders of the project's config). The Meet Recorder app runs it itself, after the
# headless run and after its own quote check; the model never edits a file in the project, and this script never runs git.
# Usage: place_notes.py <call folder>
# The app sets MEET_RECORDER_CALL_FOLDER: the script then accepts only that folder. It always refuses a folder inside a
# notes-draft directory and one without the app's meta.json.
# stdout on success: {"files": {minute, transcript_srt, transcript_txt, provenance, proposals, tickets}, "placed": [...]}.
# On failure the project and notes-placed.json are left as they were, the reason goes to stderr and the exit is 1.
# Stdlib only; runs on /usr/bin/python3 (3.9).
import hashlib
import json
import os
import shutil
import stat
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import prepare  # noqa: E402  (the destinations come from the same function that told the model about them)

# Written only by this script, in the call folder (the run cannot edit it); a placed.json in the drafts is ignored.
RECORD = "notes-placed.json"
FOLDER_ENV = "MEET_RECORDER_CALL_FOLDER"


class PlaceError(Exception):
    pass


def digest(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def conflict_error(paths):
    return PlaceError("not overwriting files that differ from the drafts and were not placed by this tool:\n  "
                      + "\n  ".join(paths))


def inside(real, root_real):
    return real == root_real or real.startswith(root_real + os.sep)


def check_destination(dest, root_real):
    """The real path of `dest` (links followed, also in folders that do not exist yet) stays inside the project."""
    path = Path(dest)
    if ".." in path.parts:
        raise PlaceError("refusing a path with '..': %s" % dest)
    if os.path.islink(dest):
        raise PlaceError("refusing to write through a link: %s" % dest)
    if not inside(os.path.realpath(dest), root_real):
        raise PlaceError("refusing a destination outside the project: %s" % dest)


def read_record(path):
    try:
        data = json.loads(Path(path).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}
    return data if isinstance(data, dict) else {}


def make_dirs(parent, created):
    """Creates `parent` and its missing ancestors, remembering the ones it made so a failed run can remove them."""
    missing = []
    path = Path(parent)
    while not path.exists() and path != path.parent:
        missing.append(path)
        path = path.parent
    for path in reversed(missing):
        path.mkdir()
        created.append(path)


def umask():
    current = os.umask(0)
    os.umask(current)
    return current


def stage(dest, data, created):
    """Writes `data` to a temporary name next to `dest`, with the mode `dest` has or a new file would get."""
    dest = Path(dest)
    make_dirs(dest.parent, created)
    handle, tmp = tempfile.mkstemp(dir=str(dest.parent), prefix=".place-")
    try:
        with os.fdopen(handle, "wb") as out:
            out.write(data)
        mode = stat.S_IMODE(os.stat(dest).st_mode) if dest.exists() else 0o666 & ~umask()
        os.chmod(tmp, mode)
    except BaseException:
        if os.path.exists(tmp):
            os.unlink(tmp)
        raise
    return tmp


def matches(path, expected):
    try:
        return stat.S_ISREG(os.lstat(path).st_mode) and digest(path) == expected
    except OSError:
        return False


def keep(dest):
    """A second name for the file at `dest` (a hard link, or a copy where links fail), so a failure later can put it
    back; None when there is no file."""
    if not os.path.exists(dest):
        return None
    handle, name = tempfile.mkstemp(dir=os.path.dirname(dest), prefix=".place-keep-")
    os.close(handle)
    os.unlink(name)
    try:
        os.link(dest, name)
    except OSError:
        try:
            shutil.copy2(dest, name)
        except BaseException:
            if os.path.lexists(name):
                os.unlink(name)
            raise
    return name


def check_folder(folder):
    """The call folder the app made, and the one it started this run for."""
    if "notes-draft" in folder.parts:
        raise PlaceError("refusing a folder inside notes-draft: %s" % folder)
    wanted = os.environ.get(FOLDER_ENV)
    if wanted is not None and os.path.realpath(wanted) != str(folder):
        raise PlaceError("refusing %s: this run belongs to %s" % (folder, wanted))
    meta = prepare.load(folder / "meta.json")
    if not isinstance(meta, dict) or "start" not in meta or "video_state" not in meta:
        raise PlaceError("not a call folder of the app: no meta.json in %s" % folder)


def place(folder):
    folder = Path(folder).expanduser().resolve()
    if not folder.is_dir():
        raise PlaceError("call folder not found: %s" % folder)
    check_folder(folder)
    try:
        request = prepare.load(folder / "notes-request.json") or {}
        meta = prepare.load(folder / "meta.json") or {}
        root = request.get("project_root")
        root_real = os.path.realpath(root) if root else None
        outputs = prepare.planned_outputs(folder, {**request, "project_root": root_real}, meta)
        prepared = prepare.load(folder / "prepared.json")
    except prepare.PrepareError as e:
        raise PlaceError(str(e))
    if outputs is None:
        raise PlaceError("notes-request.json has no project_root that exists")
    if prepared is not None or os.environ.get("MEET_RECORDER_REQUIRE_PREPARED_OUTPUTS") == "1":
        saved = prepared.get("outputs") if isinstance(prepared, dict) else None
        if not isinstance(saved, dict) or any(saved.get(key) != path for key, path in outputs.items()):
            raise PlaceError("project destinations changed or are missing from prepared.json. Prepare the call again.")
    drafts_dir = folder / prepare.DRAFTS_DIR
    record_file = folder / RECORD
    placed_before = read_record(record_file)

    plan = []
    for name, key in prepare.DRAFTS:
        source = drafts_dir / name
        required = key in ("minute", "provenance")
        if not os.path.lexists(source):
            if required:
                raise PlaceError("missing draft: %s" % source)
            continue
        if os.path.islink(source) or not source.is_file():
            raise PlaceError("a draft must be a regular file: %s" % source)
        check_destination(outputs[key], root_real)
        plan.append((key, source, outputs[key]))

    conflicts = []
    preflight = {}
    for key, source, dest in plan:
        if not os.path.exists(dest):
            continue
        if not os.path.isfile(dest):
            raise PlaceError("not a file: %s" % dest)
        preflight[dest] = digest(dest)
        same = digest(source) == preflight[dest]
        # A file this script placed earlier and nobody changed since may be replaced by a newer run's draft.
        mine = placed_before.get(dest) == preflight[dest]
        if not same and not mine:
            conflicts.append(dest)
    if conflicts:
        raise conflict_error(conflicts)

    # The files and the new record are written under temporary names first; then the files take their names and the
    # record comes last. A failure anywhere puts back the files already replaced, so the project and the record stay
    # as they were (a record that cannot be written no longer leaves a placed file nobody recorded).
    record = dict(placed_before)
    staged, created, kept, swapped, record_tmp = [], [], [], [], None
    try:
        for key, source, dest in plan:
            data = source.read_bytes()
            record[dest] = hashlib.sha256(data).hexdigest()
            if not os.path.exists(dest) or Path(dest).read_bytes() != data:
                staged.append((stage(dest, data, created), dest))
        record_tmp = stage(record_file, json.dumps(record, indent=1, sort_keys=True).encode("utf-8"), created)
        for tmp, dest in staged:
            backup = keep(dest)
            if backup:
                kept.append(backup)
            try:
                current = digest(dest)
            except FileNotFoundError:
                current = None
            except OSError:
                raise conflict_error([dest]) from None
            if current != preflight.get(dest):
                raise conflict_error([dest])
            placed = os.stat(tmp, follow_symlinks=False)
            os.replace(tmp, dest)
            swapped.append((dest, backup, placed, record[dest]))
            placed_digest = digest(dest)
            if placed_digest != record[dest]:
                raise conflict_error([dest])
            swapped[-1] = (dest, backup, placed, placed_digest)
        # Identical files bypass the swaps but must still match the digests we commit to the record.
        staged_destinations = {dest for _, dest in staged}
        for _, _, dest in plan:
            if dest not in staged_destinations and not matches(dest, record[dest]):
                raise conflict_error([dest])
        for key, source, dest in plan:
            if not inside(os.path.realpath(dest), root_real):
                raise PlaceError("a destination left the project: %s" % dest)
        os.replace(record_tmp, record_file)
    except BaseException as error:
        stuck = set()
        conflicts = []
        for dest, backup, placed, placed_digest in reversed(swapped):
            try:
                current = os.stat(dest, follow_symlinks=False)
                unchanged = os.path.samestat(placed, current) and matches(dest, placed_digest)
            except OSError:
                unchanged = False
            if not unchanged:
                saved = None
                if backup:
                    saved = dest + ".rollback-backup-" + os.path.basename(backup).removeprefix(".place-keep-")
                    try:
                        os.rename(backup, saved)
                    except OSError:
                        stuck.add(backup)
                        saved = backup
                conflicts.append("%s%s" % (dest, (" (backup: %s)" % saved) if saved else ""))
                continue
            try:
                if backup:
                    os.replace(backup, dest)
                else:
                    os.unlink(dest)
            except OSError:
                if backup:
                    stuck.add(backup)
                conflicts.append("%s%s" % (dest, (" (backup: %s)" % backup) if backup else ""))
        for path in [tmp for tmp, _ in staged] + [record_tmp] + [k for k in kept if k not in stuck]:
            if path and os.path.lexists(path):
                os.unlink(path)
        for path in reversed(created):
            try:
                path.rmdir()
            except OSError:
                pass
        if conflicts:
            raise PlaceError("%s; rollback conflict, kept current destination: %s" %
                             (error, ", ".join(conflicts))) from error
        raise
    for path in kept:
        if os.path.lexists(path):
            os.unlink(path)

    placed = {key: dest for key, _, dest in plan}
    files = {"minute": outputs["minute"], "transcript_srt": outputs["transcript_srt"],
             "transcript_txt": outputs["transcript_txt"], "provenance": outputs["provenance"],
             "proposals": placed.get("proposals"), "tickets": placed.get("tickets")}
    return {"files": files, "placed": [dest for _, _, dest in plan]}


def main(argv):
    if len(argv) != 2:
        print("usage: place_notes.py <call folder>", file=sys.stderr)
        return 1
    try:
        result = place(argv[1])
    except PlaceError as e:
        print("place_notes: %s" % e, file=sys.stderr)
        return 1
    except OSError as e:
        print("place_notes: %s" % e, file=sys.stderr)
        return 1
    print(json.dumps(result, ensure_ascii=False, indent=1))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))

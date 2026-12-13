#!/usr/bin/env python3
# Last step of the call-notes run: copies the drafts the model wrote in <call folder>/notes-draft/ to their places in
# the project (meetings/ and media/, or the folders of the project's config). The model never edits a file in the
# project: this script does, and it never runs git.
# Usage: place_notes.py <call folder>
# The app sets MEET_RECORDER_CALL_FOLDER for the run: the script then accepts only that folder. It always refuses a
# folder inside a notes-draft directory and one without the app's meta.json, so the run cannot aim it elsewhere.
# stdout on success: {"files": {minute, transcript_srt, transcript_txt, provenance, proposals, tickets}, "placed": [...]}.
# On failure nothing is written, the reason goes to stderr and the exit is 1.
# Stdlib only; runs on /usr/bin/python3 (3.9).
import hashlib
import json
import os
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
        outputs = prepare.planned_outputs(folder, request, meta)
    except prepare.PrepareError as e:
        raise PlaceError(str(e))
    if outputs is None:
        raise PlaceError("notes-request.json has no project_root that exists")
    root_real = os.path.realpath(request["project_root"])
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
    for key, source, dest in plan:
        if not os.path.exists(dest):
            continue
        if not os.path.isfile(dest):
            raise PlaceError("not a file: %s" % dest)
        same = digest(source) == digest(dest)
        # A file this script placed earlier and nobody changed since may be replaced by a newer run's draft.
        mine = placed_before.get(dest) == digest(dest)
        if not same and not mine:
            conflicts.append(dest)
    if conflicts:
        raise PlaceError("not overwriting files that differ from the drafts and were not placed by this tool:\n  "
                         + "\n  ".join(conflicts))

    # Every file is written under a temporary name first: a failure removes them all and leaves the project as it was.
    staged, created = [], []
    try:
        for key, source, dest in plan:
            data = source.read_bytes()
            if not os.path.exists(dest) or Path(dest).read_bytes() != data:
                staged.append((stage(dest, data, created), dest, hashlib.sha256(data).hexdigest()))
    except BaseException:
        for tmp, _, _ in staged:
            if os.path.exists(tmp):
                os.unlink(tmp)
        for path in reversed(created):
            try:
                path.rmdir()
            except OSError:
                pass
        raise

    record = dict(placed_before)
    try:
        for tmp, dest, sha in staged:
            os.replace(tmp, dest)
            record[dest] = sha
            record_file.write_text(json.dumps(record, indent=1, sort_keys=True), encoding="utf-8")
        for key, source, dest in plan:
            record[dest] = digest(dest)
            if not inside(os.path.realpath(dest), root_real):
                raise PlaceError("a destination left the project: %s" % dest)
        record_file.write_text(json.dumps(record, indent=1, sort_keys=True), encoding="utf-8")
    finally:
        for tmp, _, _ in staged:
            if os.path.exists(tmp):
                os.unlink(tmp)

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

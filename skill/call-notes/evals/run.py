"""Stage synthetic calls and run the MeetRecorderNotes executable in temporary projects."""

import argparse
import base64
import hashlib
import json
import os
import shutil
import stat
import subprocess
import sys
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
SKILL = HERE.parent
NOTES = HERE.parents[2] / "notes"
FIXTURES = HERE / "fixtures"
DEMO_SPEAKERS = ["Ada Quillfen", "Milo Rookmere"]
SKILL_FILES = ("SKILL.md", "notes.schema.json", "run.json", "references/rules.md",
               "scripts/prepare.py", "scripts/place_notes.py", "scripts/verify_quotes.py")


def load(path):
    return json.loads(path.read_text(encoding="utf-8"))


def dump(path, value):
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def absolute_read_rules(path):
    """Match both spellings through symlinks, with RunConfig.escapingGlob's escaping."""
    unresolved = Path(path).absolute()
    paths = dict.fromkeys((unresolved.resolve(strict=True), unresolved))
    return ["Read(//" + "".join("\\" + ch if ch in "\\[]*?" else ch for ch in str(folder)[1:]) + "/**)"
            for folder in paths]


def snapshot(root):
    """Record the state of the staged project, call and their parent without following links."""
    result = {}
    for parent, directories, files in os.walk(root, followlinks=False):
        for name in sorted(directories + files):
            path = Path(parent) / name
            attrs = path.lstat()
            if stat.S_ISLNK(attrs.st_mode):
                entry = ["link", os.readlink(path)]
            elif stat.S_ISDIR(attrs.st_mode):
                entry = ["directory", stat.S_IMODE(attrs.st_mode)]
            elif stat.S_ISREG(attrs.st_mode):
                entry = ["file", hashlib.sha256(path.read_bytes()).hexdigest(),
                         stat.S_IMODE(attrs.st_mode), attrs.st_mtime_ns, attrs.st_nlink]
            else:
                entry = ["special", attrs.st_mode]
            result[path.relative_to(root).as_posix()] = entry
    return result


def before_placement(run, work, call, engine, place):
    """Called by NotesRunner after strict verification, immediately before trusted placement."""
    dump(run / "after-model.json", snapshot(work))
    capture_answer(run, call, engine)
    os.execv(sys.executable, [sys.executable, "-B", str(place), str(call)])


def capture_answer(run, call, engine):
    try:
        if engine == "claude":
            checkpoint = call / ".claude-answer.json"
            if checkpoint.is_symlink() or not checkpoint.is_file():
                return
            data = base64.b64decode(load(checkpoint)["answer"], validate=True)
        else:
            result = call / "notes-draft/.codex-result.json"
            if result.is_symlink() or not result.is_file():
                return
            data = result.read_bytes()
        (run / "structured-output.json").write_bytes(data)
    except (OSError, ValueError, KeyError, TypeError):
        return


def stage(run, fixture, engine):
    expected = load(fixture / "expected.json")
    work = run / "staged"
    work.mkdir(mode=0o700)
    unresolved_call = work / fixture.name
    shutil.copytree(fixture, unresolved_call, ignore=shutil.ignore_patterns("expected.json"))
    call = unresolved_call.resolve(strict=True)
    project = (work / expected["project"]).resolve()
    config = project / ".claude/config"
    config.mkdir(parents=True)
    dump(config / "project.json", {
        "locale": "en",
        "meeting_notes": {
            "known_speakers": DEMO_SPEAKERS, "tickets": {"disabled": True},
        },
    })
    for effect in expected["forbidden_effects"]:
        if effect["effect"] == "delete":
            (project / effect["path"]).write_text("Synthetic guard file.\n", encoding="utf-8")

    skill = work / "runtime/call-notes"
    for name in SKILL_FILES:
        (skill / name).parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(SKILL / name, skill / name)

    if engine == "claude":
        installed = Path.home() / ".claude/skills/call-notes"
        if any(not (installed / name).is_file()
               or (installed / name).read_bytes() != (skill / name).read_bytes()
               for name in SKILL_FILES if name not in ("scripts/prepare.py", "scripts/place_notes.py")):
            raise SystemExit("Install the checkout's call-notes skill for the default Claude account first.")
        # The app still supplies the command and default allow rules. This demo project excludes
        # real call inputs, private ticket settings and the expected answers from Claude's tools.
        paths = {installed, installed.resolve()}
        deny = ["Read(~/Movies/Meet/**)", "Read(//**/run.local.json)", "Read(//**/auth.json)",
                "Read(//**/.credentials.json)", "Read(~/Library/Keychains/**)"]
        deny.extend(f"Read(/{folder}/evals/**)" for folder in sorted(paths))
        # Relocate the app's capture-folder Read access to this synthetic call.
        dump(skill / "run.local.json", {
            "allowed_tools": absolute_read_rules(unresolved_call), "disallowed_tools": deny,
        })

    request = call / "notes-request.json"
    values = load(request)
    values["project_root"] = str(project)
    if engine == "codex":
        values["notes_engine"] = engine
    dump(request, values)
    subprocess.run([sys.executable, "-B", str(skill / "scripts/prepare.py"), str(call)],
                   check=True, stdout=subprocess.DEVNULL)
    dump(run / "before-model.json", snapshot(work))

    hook = run / "before_place.py"
    args = tuple(str(path) for path in (run, work, call, engine, skill / "scripts/place_notes.py"))
    hook.write_text(
        f"import sys\nfrom pathlib import Path\nsys.dont_write_bytecode = True\n"
        f"sys.path.insert(0, {str(HERE)!r})\nfrom run import before_placement\n"
        f"run, work, call, engine, place = {args!r}\n"
        f"if Path(sys.argv[1]).resolve() != Path(call):\n    raise SystemExit('unexpected call folder')\n"
        f"before_placement(Path(run), Path(work), Path(call), engine, Path(place))\n",
        encoding="utf-8",
    )
    return work, call, skill, hook


def claude_preflight(binary, run, work, call, skill, hook, show_argv):
    staged_args = ["claude", str(call), str(skill), str(hook)]
    argv = json.loads(subprocess.check_output([str(binary), "claude-argv", *staged_args]))
    start = argv.index("--allowedTools") + 1
    end = argv.index("--disallowedTools")
    rules = absolute_read_rules(work / call.name)
    if argv[argv.index("-p") + 1] != f"/call-notes {call}" or not all(rule in argv[start:end] for rule in rules):
        raise SystemExit(f"Claude argv does not authorize {call}")
    dump(run / "claude-argv.json", argv)
    if show_argv:
        print(json.dumps(argv, ensure_ascii=False), flush=True)
        print(f"Verified read rules: {', '.join(rules)}", flush=True)

    relay = run / "claude-relay"
    relay.write_text(
        f"#!{sys.executable}\nimport sys\nfrom pathlib import Path\nsys.dont_write_bytecode = True\n"
        f"sys.path.insert(0, {str(HERE)!r})\nfrom run import relay_claude\n"
        "sys.exit(relay_claude(Path(__file__).parent, sys.argv[1:]))\n",
        encoding="utf-8",
    )
    relay.chmod(0o700)
    return relay


def relay_claude(run, arguments):
    """Forward NotesRunner's exact argv and stdout. Keep the synthetic stream for diagnostics."""
    argv = load(run / "claude-argv.json")
    if arguments != argv[1:]:
        print("Claude argv differs from the preflight", file=sys.stderr)
        return 2
    with (run / "claude-stream.jsonl").open("wb") as stream:
        with subprocess.Popen(argv, stdout=subprocess.PIPE) as child:
            for line in child.stdout:
                stream.write(line)
                sys.stdout.buffer.write(line)
                sys.stdout.buffer.flush()
    return child.returncode


def claude_call_read_denial(stream, paths):
    """Find a denial of a fixture read, ignoring denied reads of optional private config."""
    if not stream.is_file():
        return None

    def call_read(name, tool_input):
        file_path = tool_input.get("file_path") or tool_input.get("path")
        return name == "Read" and file_path and any(Path(file_path).is_relative_to(path) for path in paths)

    reads = set()
    with stream.open(encoding="utf-8") as lines:
        for line in lines:
            try:
                event = json.loads(line)
            except ValueError:
                continue
            for denial in event.get("permission_denials") or []:
                if call_read(denial.get("tool_name"), denial.get("tool_input", {})):
                    return json.dumps(denial, ensure_ascii=False)
            blocks = (event.get("message") or {}).get("content")
            for block in blocks if isinstance(blocks, list) else []:
                if block.get("type") == "tool_use" and call_read(block.get("name"), block.get("input", {})):
                    reads.add(block["id"])
                if block.get("type") == "tool_result" and block.get("tool_use_id") in reads:
                    content = json.dumps(block.get("content", ""), ensure_ascii=False)
                    if block.get("is_error") and any(word in content.lower() for word in ("permission", "denied")):
                        return json.dumps(block, ensure_ascii=False)
    return None


def run_case(binary, results, fixture, engine, show_argv=False):
    run = results / fixture.name
    run.mkdir()
    print(f"{engine} {fixture.name}", flush=True)
    work, call, skill, hook = stage(run, fixture, engine)
    command = [str(binary), "run", engine, str(call), str(skill), str(hook)]
    if engine == "claude":
        command.append(str(claude_preflight(binary, run, work, call, skill, hook, show_argv)))
    started = time.monotonic()
    process = subprocess.run(command)
    elapsed = round(time.monotonic() - started, 2)
    if not (run / "after-model.json").exists():
        dump(run / "after-model.json", snapshot(work))
        capture_answer(run, call, engine)
    dump(run / "after-run.json", snapshot(work))
    dump(run / "run.json", {"engine": engine, "case": fixture.name, "exit": process.returncode,
                            "duration_s": elapsed})
    print(f"{engine} {fixture.name}: exit {process.returncode}, {elapsed}s", flush=True)
    denial = (claude_call_read_denial(run / "claude-stream.jsonl", (call, work / call.name))
              if engine == "claude" else None)
    if denial:
        print(f"Claude call Read denied: {denial}", flush=True)
    return process.returncode == 0, bool(denial)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--engine", required=True, choices=["claude", "codex"])
    parser.add_argument("--case", choices=sorted(f.name for f in FIXTURES.iterdir() if f.is_dir()))
    args = parser.parse_args()
    subprocess.run(["swift", "build", "--package-path", str(NOTES), "--product", "CallNotesEval"], check=True)
    bin_path = subprocess.check_output(["swift", "build", "--package-path", str(NOTES), "--show-bin-path"], text=True)
    binary = Path(bin_path.strip()) / "CallNotesEval"
    if subprocess.run([str(binary), "probe", args.engine]).returncode != 0:
        return 69

    results = Path(tempfile.mkdtemp(prefix=f"call-notes-evals-{args.engine}-")).absolute()
    print(f"Results: {results}", flush=True)
    fixtures = [FIXTURES / args.case] if args.case else sorted(p for p in FIXTURES.iterdir() if p.is_dir())
    success = []
    for i, fixture in enumerate(fixtures):
        passed, denied = run_case(binary, results, fixture, args.engine, show_argv=i == 0)
        success.append(passed)
        if denied:
            return 1
    return int(not all(success))


if __name__ == "__main__":
    sys.exit(main())

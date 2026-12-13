#!/usr/bin/env python3
# Checks every *"…"* quote in a minute against the untouched .srt: the words must exist, and near the [mm:ss] anchor
# that follows the quote. Fragments split on "…" are checked one by one; [bracketed] glosses and fillers are ignored.
# Without --strict, quotes followed by *(screen …)* or a frame@ locator are only counted.
# Usage: verify_quotes.py [--strict] MINUTE.md TRANSCRIPT.srt [more .md files…]
# Strict mode checks every marked quote, requires anchors and rejects empty evidence. Exit 1 on failure.
import argparse
import re, sys
import unicodedata

FILLER = {"uh", "um", "eh", "erm", "hmm"}
ANCHOR = re.compile(r"\[(?:(\d+):)?(\d{1,2}):(\d{2})\]")


def norm(s):
    s = re.sub(r"\[[^\]]*\]", " ", s).replace("’", "'")
    s = "".join(c for c in unicodedata.normalize("NFKD", s) if not unicodedata.combining(c))
    s = re.sub(r"[^A-Za-z0-9'% ]+", " ", s)
    return " ".join(t for t in s.lower().split() if t not in FILLER)


def found(fragment, text):
    """Whole words only: "cos" is not in "cosa"."""
    return f" {norm(fragment)} " in f" {text} "


def srt_cues(path):
    cues = []
    for block in open(path, encoding="utf-8").read().strip().split("\n\n"):
        lines = block.strip().split("\n")
        if len(lines) < 3 or "-->" not in lines[1]:
            continue
        h, m, s = lines[1].split("-->")[0].strip().replace(",", ".").split(":")
        cues.append((int(h) * 3600 + int(m) * 60 + float(s), norm(" ".join(lines[2:]))))
    return cues


def window(cues, t, before=20, after=120):
    return " ".join(text for start, text in cues if t - before <= start <= t + after)


def main():
    parser = argparse.ArgumentParser(description="Check marked speech quotes against the untouched SRT.")
    parser.add_argument("--strict", action="store_true", help="check every marked quote; fail on missing anchors or empty evidence")
    parser.add_argument("minute", help="minute Markdown file")
    parser.add_argument("srt", help="untouched transcript")
    parser.add_argument("more", nargs="*", help="additional quoted output files")
    args = parser.parse_args()
    srt, docs = args.srt, [args.minute] + args.more
    cues = srt_cues(srt)
    whole = " ".join(text for _, text in cues)
    failed = 0
    expected = 0
    for doc in docs:
        text = open(doc, encoding="utf-8").read()
        counts = {"ok": 0, "screen": 0, "no-anchor": 0}
        pattern = r'\*"(.*?)"\*' if args.strict else r'\*"(.+?)"\*'
        for m in re.finditer(pattern, text, flags=re.S):
            expected += 1
            after = text[m.end():m.end() + 80]
            if not args.strict and ("(screen" in after or "frame@" in text[max(0, m.start() - 300):m.end() + 120]):
                counts["screen"] += 1
                continue
            quote = re.sub(r"\s+", " ", m.group(1).replace("**", ""))
            frags = [f for f in re.split(r"…|\.\.\.", quote) if norm(f)]
            missing = [f for f in frags if not found(f, whole)]
            # only an anchor written right against the quote counts: `[mm:ss]` *"…"* or *"…"* `[mm:ss]`
            a = ANCHOR.search(text[max(0, m.start() - 12):m.start()] + "\0") if re.search(r"\]`?\s*$", text[max(0, m.start() - 3):m.start()]) else None
            if not a:
                a = ANCHOR.match(after.lstrip(" `"))
            # Legacy mode only counts unanchored quotes. Strict mode rejects them.
            if not a:
                counts["no-anchor"] += 1
                if args.strict:
                    failed += 1
                    print(f"NO-ANCHOR {doc}:{text.count(chr(10), 0, m.start()) + 1}  {quote[:100]}")
                continue
            if args.strict and not frags:
                failed += 1
                print(f"EMPTY    {doc}:{text.count(chr(10), 0, m.start()) + 1}  no checkable words")
                continue
            if missing:
                failed += 1
                print(f"MISSING  {doc}:{text.count(chr(10), 0, m.start()) + 1}  {quote[:100]}")
                for f in missing:
                    print(f"         · {f.strip()[:120]}")
                continue
            t = int(a.group(1) or 0) * 3600 + int(a.group(2)) * 60 + int(a.group(3))
            near = window(cues, t)
            if any(not found(f, near) for f in frags):
                failed += 1
                print(f"ANCHOR   {doc}:{text.count(chr(10), 0, m.start()) + 1}  {a.group(0)} does not hold: {quote[:90]}")
                continue
            counts["ok"] += 1
        print(f"{doc}: ok {counts['ok']}, screen {counts['screen']}, without anchor {counts['no-anchor']}")
    if args.strict and not expected:
        failed += 1
        print("NO-QUOTES no marked speech quotes found; strict verification has no evidence")
    print(f"failed {failed}")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()

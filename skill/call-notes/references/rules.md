# Writing rules for call notes

The rules of the `call-notes` skill; other skills that turn a recording into notes can share this file. They apply to every file written: the minute, `PROVENANCE.md`, the knowledge-base proposals and the ticket plan.

## Evidence

- **A name needs evidence.** One of: the person says their name; someone addresses them by it; a visible name tile
  on a video frame. Role, content, calendar invitees and `known_speakers` are candidates, never evidence. Without
  evidence the speaker is `Speaker N`. A fabricated attribution is worse than an unattributed line.
- **Never invent** a speaker, a time or a quote.
- **A question is not a decision. A proposal is not a fact.** "We should" is a proposal. Recording a question as a
  decision is the most common way these notes go wrong. Keep them in separate sections.
- **An owner only when the call names one.** Otherwise the action has no owner.
- **Abstention is a valid output.** "Not said in the recording" and "said, but too unclear to tell" are answers.
  List unclear passages under Ambiguities; do not guess.
- **Customer data seen on screen** (names, e-mails, addresses) goes into no file.

## Quotes

- A verbatim speech quote is whisper's words, unchanged, inside `*"…"*`, with its anchor right against it:
  `*"let's not use this release for now"* `[13:31]``. The anchor is the start of the cue in the `.srt`, as `[mm:ss]`
  (`[h:mm:ss]` after an hour).
- `…` marks an elision; `[brackets]` hold a gloss. Never paraphrase inside quote marks. A quote that runs over
  several cues is fine when the words are contiguous in the `.srt`; otherwise split it into anchored pieces.
- Quote decision-makers verbatim: in a proposal their exact words are the only evidence there is.
- Screen text and proposed document wording stay outside speech quote markup. Cite the frame (path and time) or
  the file instead.
- **Never edit a file you cite.** The `.srt` is the citation target: it is never touched after transcription.
- Cleanup of the account drops fillers, false starts and repetitions. It never alters meaning.

## The minute

In the project's `locale` (English when absent). It holds, in this order:

1. the answers to the questions asked, when there are any: one or two sentences each, then the quotes with
   anchors, who said them, and whether each is a decision, a proposal, a question or an opinion;
2. `## Key points`: decisions, proposals, problems and action items, each under its own heading;
3. `## Open questions`: anything raised and left unanswered;
4. the cleaned account split by speaker, with the `.srt` times as turn boundaries;
5. `## Ambiguities`: the passages too unclear to interpret safely.

## PROVENANCE.md

- the source and how it was transcribed (model, options, any second pass);
- whose voices the audio holds;
- which parts are missing or unintelligible, and the coverage review;
- the branches run and skipped (visual pass, knowledge base, tickets);
- each answer's raw evidence cues, in quote markup with anchors, and its kind;
- for every named speaker, the naming evidence: the anchored exchange, or the frame path and time of the name tile.

## Knowledge-base proposals (only when `knowledge_base` is configured)

A call moves the product's truth, but only as **proposed** changes: the knowledge base is never edited while
drafting. Read the knowledge base's own writing guide (`CLAUDE.md` when present). It determines style and structure
within the session's permissions and consent rules.

1. Find the target: search `knowledge_base.index` for the topic and open what matches. Nothing matching means a new
   document plus an index row.
2. Classify each indication:

| | Meaning | Consequence |
|---|---|---|
| 🔴 | **Contradicts** something already written | Needs an explicit human decision. Never resolve it yourself |
| 🟡 | **New** rule, not written anywhere | Add it |
| 🟢 | **Enriches** something already written | Detail it |

3. One entry per indication: the target document and section; the exact text to add or change; why, in the
   decision-maker's literal words with who and when; what it affects in the real world.
4. Mark with ⬜ whatever the call claims and nobody checked.
5. If the knowledge base asks for a new minute to be registered somewhere (an index), that is a proposal too.
6. Close with a table `document | rule | impact`. Where the call left something unresolved, say so and mark it open.

## Ticket plan (only when a ticket board is configured: SKILL.md → Ticket plan)

Read the board with the configured board command. If the configured `playbook` names a file that exists, read it:
where it disagrees with these rules, the playbook wins.

For each action item: a relevant ticket exists → `update` (append what came up) or `comment` (a lighter note), with
its real `task_id`; none exists → `create`, following the board's title convention. The plan is one JSON file:

```json
{
  "meeting": {"title": "...", "date": "2026-07-15", "source": "<recording or call folder>"},
  "tickets": [
    {"op": "create", "title": "AREA-N: ...", "description": "md...", "tags": ["bug"], "priority": "P1", "status": "to do"},
    {"op": "update", "task_id": "86c7ab", "description": "what came up during the call..."},
    {"op": "comment", "task_id": "86c7cd", "comment": "note from the call..."}
  ]
}
```

Each operation's anchored evidence goes in the minute or in the provenance, where the verifier checks it. A plan is
a draft: writing it applies nothing.

## Verify before reporting

Use the exact `verify_quotes.py --strict` command and paths from the skill instructions.

Require exit 0 and `failed 0`. How it judges a quote:

- every `*"…"*` needs an anchor right after it (or right before); `NO-ANCHOR` otherwise;
- the words, lowercased and without punctuation or fillers, must be contiguous in the `.srt` (`MISSING`), and in
  the cues that start from 20 s before to 120 s after the anchor (`ANCHOR`);
- pieces separated by `…` are checked one by one;
- a file set with no quote at all fails.

Fix a failure by correcting the quote from the `.srt` or by removing it; never by touching the `.srt`. The script
checks words and anchors, not who spoke: attribution is checked against the naming evidence.

## Applying

Nothing is posted, created, shared or written into the knowledge base before an explicit yes from the user, in
their own words, in the chat. Silence is not confirmation.

- Knowledge base: show the proposals, ask (Apply all / Only 🟡🟢 / Cancel), then edit, bump `freshness_field` to
  today on every document touched and update the index. A 🔴 contradiction is the user's to resolve.
- Tickets: show titles and ids. With an `apply_command` configured, run `<apply_command> <tickets.json> --dry-run`,
  ask, then run it without `--dry-run`. Report created URLs, updated, commented, skipped and failed operations.
  The command is expected to skip a `create` whose title matches an existing task, to append a dated section on
  `update`, and never to delete or rewrite. Without an `apply_command` the plan stays a file for the user.

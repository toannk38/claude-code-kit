---
name: docs-via-agy
description: Use when Claude has just written or substantially revised a document that people will read (README, guide, tutorial, report, proposal, announcement, release notes, in Markdown or plain text), before calling it finished, or when the user asks to polish/improve the writing of a document. NOT for Superpowers specs and plans, SKILL.md, CLAUDE.md/AGENTS.md or other instructions for agents, code comments, edits of a few words, or files that contain secrets.
---

# Documents: Claude writes, agy polishes, Claude checks

Purpose: agy (Gemini) writes more natural prose; Claude knows the facts. agy returns a polished copy, Claude compares it with the original and only then updates the document.

## When to run
- After the content of the document is complete and its facts are verified. Polishing is the last step; if the content changes a lot afterwards, run it again.
- Once per document. For several documents, one run each; up to 3 runs may go in parallel.
- When the user invokes it directly: `/docs-via-agy <file>`.

**Skip** when:
- The file is a Superpowers spec or plan (`docs/superpowers/`), or instructions for agents (`SKILL.md`, `CLAUDE.md`, `AGENTS.md`, rules, prompts): there the exact wording is the behaviour.
- Only a few words changed, or the text is code comments, a commit message or a chat answer.
- The file contains secrets, personal data or anything the user called confidential: **the whole text is sent to Gemini**. Tell the user that this is why it was skipped.
- The user asked to keep their own wording, or the text is a quotation, a legal text or a licence.

If the user explicitly asks to polish a file from the first two groups, do it.

## Step 1: Call agy
`<skill-dir>` is the "Base directory for this skill" that Claude Code shows when it loads the skill (user-level install: `~/.claude/skills/docs-via-agy`; project level: `.claude/skills/docs-via-agy`).

```bash
bash "<skill-dir>/scripts/agy-polish.sh" path/to/document.md
```

- Call Bash with `timeout: 600000`.
- Models and timeout are in `models.conf` next to this file; they are tried in order. If the user wants to change them, edit that file and run `agy-polish.sh --check`.
- The script never modifies the document, and agy runs without any tool permission.

Results:
- Exit 0, `AGY_OK model=<slug>`: the paths `ORIGINAL:` and `POLISHED:`, `WARN` lines, then the diff. If the diff is cut off in the output, read the rest with `diff -u <original> <polished>`.
- Exit 3, `AGY_ALL_FAILED`: keep the document as it is, tell the user in one sentence that agy could not polish it and why, and carry on. Do not retry, and do not present your own rewrite as agy's.
- Exit 1: wrong arguments or configuration; fix them and run again.

## Step 2: Check every change
**`WARN` lines** are facts the script saw change: `code`, `inline-code`, `link`, `number`, `heading`, or a large change in `length`. Restore the original in the polished copy, unless the difference is clearly harmless.

**No `WARN` does not mean the text is correct.** The script cannot see meaning. Read the whole diff and look for:

| Look for | Example |
|---|---|
| Changed strength | "should" → "must", "may" → "will", "recommended" → "required" |
| Lost condition or exception | "only on Linux", "unless you pass `--force`" disappeared |
| Lost or softened warning | "deletes all data" → "resets the data" |
| Changed actor or order | who does the step, before/after |
| Changed term | a product, feature or UI name replaced by a synonym; one concept now has two names |
| Added claim | a benefit, reason or detail that was not in the original |
| Wrong voice | more formal, more promotional or more casual than the document's readers expect |

For each problem, fix only that sentence **in the polished copy**: put the original wording back, or keep agy's sentence and correct the fact. Accept everything else, even where you would have phrased it differently: the prose is agy's job.

## Step 3: Apply and report
1. Check that the document has not changed since Step 1, then copy the polished file over it: `cp <polished> path/to/document.md`.
2. If the document is generated or linted (docs site, table of contents, line length), run that check.
3. Tell the user briefly: which model polished it, and which of its changes you rejected and why. Do not commit unless the user asked for it.

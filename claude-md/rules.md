## Two-design brainstorming with agy
When using superpowers:brainstorming and the work is classified as "project",
invoke the `dual-brainstorm` skill before the Written design step.
If agy cannot run, continue with Claude only, as described in the skill.
The final spec is still written to docs/superpowers/specs/ as usual,
followed by the builder check and superpowers:writing-plans.

## Frontend
- FE tasks that **create a new feature with a UI or change the UI** (layout, style, markup, responsive) go through the `fe-via-agy` skill: Claude (current model/effort) handles requirements, plan, spec and review; agy codes at level `standard` (default), `advanced` (complex state, drag and drop, many related files) or `complex` (needs a polished design, very complex); Claude does it itself on `AGY_ALL_FAILED`. Model/effort per level: `models.conf` in the skill directory.
- **FE logic bugs** (state, event handlers, data flow, validation, API, crashes; UI unchanged): Claude fixes them directly as usual (systematic-debugging/TDD), without agy. Before editing an FE file, `touch .claude/.fe-bugfix-<id>` for the hook; delete it when done.
- The `require-agy.sh` hook blocks edits to FE files when there is no `.claude/.agy-ran-*` or `.claude/.fe-bugfix-*` marker.
- **writing-plans:** only put the `[FE → fe-via-agy]` label on tasks that create/change the UI (e.g. `### Task 3: Login form [FE → fe-via-agy]`); FE logic bug tasks get no label. Labelled tasks run sequentially.
- **subagent-driven-development / executing-plans:** when dispatching a subagent for a task with this label, the prompt must state: "Use the fe-via-agy skill: agy codes first (level standard/advanced/complex per the skill), you review/fix; only write the code yourself on AGY_ALL_FAILED. Do not commit; the Superpowers workflow commits." Never dispatch two FE tasks in parallel. When running inline (executing-plans), the implement step of an FE task also follows `fe-via-agy`.
- **TDD:** Claude writes the tests first (RED); agy only writes the implementation that makes them pass.

## Documents
- After writing or substantially revising a document for people (README, guide, report, proposal…), run the `docs-via-agy` skill before calling it finished: agy polishes the prose, Claude checks that no fact or meaning changed, then updates the file. If agy cannot run, keep Claude's version and say so.
- Not for Superpowers specs/plans, `SKILL.md`, `CLAUDE.md` or other agent instructions, code comments, small edits, or files with secrets (the text is sent to Gemini).
- When dispatching a subagent for a documentation task, name the `docs-via-agy` skill in its prompt.

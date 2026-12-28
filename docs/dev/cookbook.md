# Cookbook

Moved unchanged from `AGENTS.md` §7; "§" numbers still refer to
`AGENTS.md` and its tool files. Read this before changing what it covers.

**Add or remove an agent:** edit `tools/agents/agents.conf` (keep 7 fields,
`free`/`paid` category, a `package` in one of the forms in §5 — check the npm
name and `bin` with `npm view <pkg> bin`). Optionally mirror the change in the
built-in `TOOLS` fallback in `run.sh`. No code changes.

**Add a tool:**

```sh
mkdir -p tools/mytool
printf 'name=My Tool\ndesc=What it does\nentry=run.sh\nneeds=\n' > tools/mytool/tool.conf
# create tools/mytool/run.sh, then:
chmod +x tools/mytool/run.sh
./cli.sh list                       # appears immediately
```

The entry can be any executable with a shebang, or a non-executable `.sh`.
Document the tool in `tools/mytool/AGENTS.md` and add its pointer line to §5.

**Build a UI for a new tool:** follow the checklist in `DESIGN.md` §8, reuse
its palette tokens and geometry (the reference is `tools/agents/run.sh`), and
verify at 40/64/80/100/120/200 columns in all three color depths.
A tool with several sheets, a list and a detail pane is a **sheet tool**: set
the globals and define the hooks listed at the top of the "Sheet layer"
section of `lib/tui.sh` (the smallest complete example is
`tools/nginx/run.sh`), call `sheet_ev` first in `handle_ev` and `sheet_loop`
in `main`. Do not copy another tool's `render`.
Name the columns with `sheet_columns` / `row_cols` and call `list_sort` in
`build_list` right after `COUNT=${#F_IDX[@]}` (DESIGN.md §5 "List columns",
"Sorting"). Fixture rows in `frames.sh` must keep the scanner's shape, and
both need a look at 130 and 200 columns.

A background job whose units can be counted exposes them through the
generic `prog_*` protocol in `lib/tui.sh`: the parent calls
`prog_begin [TOTAL]` before `bg_start` (an empty total defers; the job
sets the real total with `prog_total N`), workers call `prog_step` as
each unit finishes, the busy tick calls `prog_poll` to turn the
progress file into a monotonic `BUSY_PCT`, and `prog_end` drops the
file when the job is collected (at the top of `job_collect`,
after `j=$JOB; JOB=""`). A job that cannot count never calls these and
keeps the plain spinner.

**Add an action for scripts:** add `verb ARGS` to `verbs=` in the tool's
`tool.conf` and a branch to its `cli_verb` that selects the row and calls the
key's function (smallest example: `tools/services/run.sh`). Then read every
question that function can reach: `confirm_yes` is answered by `--yes`, a typed
name must use `ask_name`, a question that does more than was asked must use
`confirm_extra`. The contract is "Scriptable actions" in
[dispatcher.md](dispatcher.md). Test each verb with `--dry-run`, `--read-only`,
without its flags, with `TOOLBOX_PROD=1`, and twice in a row.

**Change a default:** edit the globals near the top of `run.sh`
(`ACCENT`, `COLOR_MODE`, `DENSITY`) and the fallback values in
`load_settings`/`save_settings` handling. Update the settings table in this
file and `PLAN.md`.

**Fix an alignment bug:** reproduce it by rendering at the specific size,
inspect the frame's row lengths, and fix the width computation at the source.
Do not "fix" it by clipping the line afterwards.

**Change layout geometry:** update `render`, `render_compact`,
`build_tabs`, the mouse hit tests and the layout description in this file and
`PLAN.md` together.

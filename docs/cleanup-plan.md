# Codebase cleanup plan

## Goal

Reduce maintenance drag across Hollow by removing dead code and low-signal tests, consolidating duplicated Zig and Lua helpers, splitting oversized god files along existing domain seams, and adding lightweight checks that stop slop from returning.
Every phase is behavior-preserving and independently verifiable.
Use one branch for the cleanup and commit verified changes in focused batches.

## Non-goals

- Changing user-visible CLI wire names, aliases, JSON shapes, Lua public APIs, or default keybindings.
- Editing `vendor/`, `third_party/`, or `zig-pkg/`.
- Retiring `scripts/hollow-cli` before transport parity with `src/native_cli.zig` is explicitly approved.
- Rewriting working features or changing performance-critical defaults without benchmark evidence.

## Ground rules for executing agents

- Follow `AGENTS.md` at all times.
- Commit verified cleanup changes separately on the same branch.
- Re-grep symbol names before editing because line numbers in this plan come from the initial audit and will drift across phases.
- Keep facade import paths stable when splitting any Zig module (`src/lua_bridge.zig`, `src/render/sokol_runtime.zig`, `src/app.zig`).
- Keep bundled plugin code under `plugins/<id>/` on documented public seams (`hollow.ui.kit`, `hollow.util`, public events, `hollow.workspace.*`) and never introduce imports of Hollow private modules.
- Always pass `--cache-dir .zig-cache-agent` when invoking `--build-file build-agent.zig`.
- Format touched Zig with `zig fmt` and touched Lua with `stylua`.
- Keep any doc edits one sentence per line and clean under `npx markdownlint docs/`.
- Run the phase verification commands after every phase and record any surprises or adjusted scope in a "Findings" note before moving on.
- Never mask test failures with pipes or `|| true`; send verbose output to a unique file under `/tmp/opencode/` if needed.

## Phase overview

| Phase | Focus | Risk | Primary validation |
| --- | --- | --- | --- |
| 1 | Remove orphan Zig files and dead code | Low | `zig build test-all` |
| 2 | Deduplicate Zig utilities and sanitizer | Low–Med | `zig build test-all` + Windows cross-build |
| 3 | Clean up Lua test boilerplate, trivial tests, and snapshots | Low | `zig build test-lua` + `stylua --check` |
| 4 | Deduplicate Lua helpers and confirmation modals | Low | `zig build test-lua` + `zig build test-luajit` |
| 5 | Break up oversized Lua `M.setup` closures and `harness.lua` | Med | `zig build test-lua` + `zig build test-luajit` |
| 6 | Split oversized Zig god files along domain seams | Med–High | `zig build test-all` + `./launch.sh --build-only` |
| 7 | Organize `scripts/` and prune completed plan docs | Low | `zig build test-harness` + `npx markdownlint docs/` |
| 8 | Add lightweight CI guardrails against regressions | Low | `zig build test-harness` |

Execute phases in order unless a task explicitly scopes to a single phase.
Phases 1–4 are safe warmups that shrink diff noise before Phases 5–6 touch large files.

---

## Phase 1: Remove orphan Zig files

Delete completely unreferenced Zig test/fixture files that are never compiled or run by any build target or CI workflow.

### Phase 1 targets

- `src/app_profile_test.zig` (3 lines; only imports `render/app_profile.zig`).
- `src/host_wsl_home_fixture.zig` (31 lines).

### Phase 1 steps

1. Run `git grep` across the entire repo (including `.github/`, `Makefile`, `build.zig`, `build-agent.zig`, `scripts/`) for `app_profile_test` and `host_wsl_home_fixture`.
2. Confirm whether `src/render/app_profile.zig`'s unit test is already reachable from `src/main.zig` or another test root; if not, import `render/app_profile.zig` in `src/main.zig`'s `test` block so coverage is preserved rather than lost.
3. Delete `src/app_profile_test.zig` and `src/host_wsl_home_fixture.zig` once confirmed unreferenced.
4. Audit `src/host_windows_test.zig` (referenced in `.github/workflows/agent.yml:20`): keep it, and leave CI wiring intact.

### Phase 1 verification

- `zig build test --summary failures`
- `zig build --build-file build-agent.zig --cache-dir .zig-cache-agent test-cli --summary failures`

---

## Phase 2: Deduplicate Zig utilities and PTY output sanitizer

Eliminate copy-pasted Zig helper functions and the duplicated 200-line PTY output sanitizer state machine without changing runtime behavior.

### Phase 2 targets and steps

#### 2A. Shared JSON helpers (`src/json_util.zig`)

- Extract `cloneJsonValue`, `deinitJsonValue`, and `appendJsonString` into a small `src/json_util.zig` module with focused unit tests.
- Replace duplicates in:
  - `src/app.zig` (`cloneJsonValue`, `deinitJsonValue`)
  - `src/command.zig` (`cloneJsonValue`, `deinitJsonValue`)
  - `src/lua_bridge.zig` (`deinitJsonValue`)
  - `src/main.zig` (`appendJsonString`)
  - `src/native_cli.zig` (`appendJsonString`)
- Keep any `pub fn` re-exports on `src/app.zig` or `src/command.zig` if external callers import them directly.
- Register `src/json_util.zig` in `src/main.zig`'s `test` block.

#### 2B. Shared agent runtime helpers (`src/agent/util.zig`)

- Create `src/agent/util.zig` (no GUI dependencies so both `build.zig` and `build-agent.zig` can import it).
- Move `ignoreSignal` out of its 5 identical copies:
  - `src/agent/main.zig`
  - `src/agent/mux.zig`
  - `src/agent/pty.zig`
  - `src/agent/session.zig`
  - `src/agent/session_posix.zig`
- Unify `nowMs` across `src/agent/main.zig`, `src/agent/mux.zig`, `src/agent/pty.zig`, `src/agent/session_posix.zig`, `src/agent/session_windows.zig`, and `src/agent/supervisor.zig`.
  Preserve exact signedness expectations (`i64` vs `u64`) by exposing one canonical clock helper (or typed wrappers) rather than silently changing overflow/subtraction semantics.
- Consolidate the Windows command-line quoting helper `appendArg` duplicated between `src/agent/session_keepalive_process_windows.zig` and `src/agent/session_windows.zig` into a shared Windows helper module (for example `src/agent/windows_args.zig`).

#### 2C. Deduplicate PTY output sanitizer (`src/term/pane_runtime.zig`)

- Inspect `sanitizePtyOutputForPlatform` (currently ~220 lines) and `sanitizePtyOutputBytesForPlatform` (currently ~235 lines).
- Preserve the fast zero-copy early-return path and the `std.mem.indexOfScalar` bulk-copy optimization for plain byte slices.
- Unify the shared per-byte escape/OSC state machine (`osc99`, `osc1337`, `htp_osc`, Windows `9001`/`csi t` filtering) into a single helper parameterized by input reader (or a single `stepSanitizeByte` method) so protocol fixes only need to be made once.
- Do not relax any existing `sanitizePtyOutput*` unit tests.

#### 2D. Focused local deduplications

- `src/main.zig`: extract one `withLogFileLock` helper (or scoped lock guard) to replace the 4 copies of `if (g_log_file) |f| { const needs_lock = g_log_recursion_depth == 0; ... }` in `writeLogLine`, `writeCurrentStackToLog`, `appendLogBytes`, and `panic`.
  Keep `panic` async-safe and non-allocating.
- `src/render/terminal_render.zig`: extract a small `resolveCellColors` / `resolveCellStyle` inline helper to eliminate the 4 repeated style/bg/fg resolution blocks inside `queueBackgroundAndRasterRow` and `queueGlyphRow`.
  Verify zero regression in `zig build test` and renderer benchmarks if touching hot loops.
- `src/render/shaping.zig` and `src/render/synth_glyphs.zig`: extract a single RGBA coverage-blit helper for writing `cov` into atlas `page.data`.
- `src/session/open.zig` and `src/session/query.zig`: extract the shared 2-iteration `connection.poll()` reply-wait helper if both share identical error/pending semantics.
- `src/native_cli.zig`: extract a small option-parsing helper for repeated `--cwd` / common flags across command parsers.

### Phase 2 verification

- `zig build test-all --summary failures`
- `zig build --build-file build-agent.zig --cache-dir .zig-cache-agent test-cli --summary failures`
- `./launch.sh --build-only` (verifies Windows cross-compilation for `session_*_windows.zig` and `pty_windows.zig`)

---

## Phase 3: Clean up Lua tests, boilerplate, and bloated snapshots

Make the Lua test suite faster to read, consistent in style, isolated between cases, and free of trivial existence-only tests and copy-pasted snapshot glue.

### Phase 3 steps

#### 3A. Remove redundant `package.path` overrides

- Verify `.busted` (`lpath = "./src/lua/?.lua;./src/lua/?/?.lua;./src/lua/?/init.lua"`) satisfies all tests under `src/lua/tests/` and `plugins/*/tests/` when invoked via `scripts/test-lua.sh` and `zig build test-lua`.
- Remove the 111 manual `package.path = ...` top lines across `src/lua/tests/` and `plugins/*/tests/` (including the 29 copies with the duplicated `src/lua/?.lua;`).
- If any standalone script invokes a test file outside Busted, leave `package.path` only in `src/lua/tests/harness.lua` or fix that script to pass `--config-file=.busted`.

#### 3B. Standardize on Busted `assert.*` and `before_each`

- Migrate all remaining `harness.assert_equal`, `harness.assert_true`, `harness.assert_false`, and similar helpers across the 26 files still using them to standard Busted assertions (`assert.equals`, `assert.is_true`, `assert.same`, etc.).
- Remove the deprecated `harness.assert_*` functions from `src/lua/tests/harness.lua` once zero callers remain.
- Audit suites using `setup(function() ... end)` with mutable booted state (starting with `src/lua/tests/test_term.lua`) and switch to `before_each` so tests do not depend on execution order.

#### 3C. Prune trivial tests and merge 1-test micro-files

- Inspect `src/lua/tests/test_bootstrap.lua` (173 lines):
  - Delete the existence-only `type(mod.setup) == "function"` and `mod == true` tests.
  - Move the 3 real behavioral assertions (`hollow.time.now_ms()`, `util.host_now_ms`, `util.join_path`) into `test_util.lua` (or `test_util_utf8.lua` renamed/consolidated to `test_util.lua`), and keep at most one concise smoke test verifying `harness.boot()` initializes `hollow` and its core workspace UI shim.
- Delete or fold trivial mock-echo files:
  - Fold `src/lua/tests/test_ui_request_redraw.lua` (15L) into `src/lua/tests/test_ui_layout.lua` or remove if already covered.
  - Fold `src/lua/tests/test_shader.lua` (32L) into `src/lua/tests/test_config.lua` (or keep only the config-immutability behavioral check).
  - Keep `src/lua/tests/test_ui_kit.lua` (28L) only for behavioral checks (`workspace_color` stability, `cell_size`); drop redundant nil-only loops if `types/hollow.lua` + plugin tests already cover the exports.
- Consolidate 1-test micro-files into their owning suites where clear:
  - `test_shipped_keybindings.lua` (14L) and `test_default_conflicts.lua` (34L) → `test_keymap.lua` (or a single `test_keymap_defaults.lua`).
  - `test_workspace_history.lua` (47L) → `test_workspace.lua`.
  - Keep `test_activity_plugin_disabled.lua` and `test_workspace_plugin_disabled.lua` as distinct regression tests because they protect the core/bundled-plugin boundary.

#### 3D. Extract shared snapshot helper and slim down huge JSON fixtures

- Add `harness.normalize_snapshot(nodes)` and `harness.snapshot_surface(surface, ctx)` to `src/lua/tests/harness.lua`.
- Replace all 13 copy-pasted `json.decode(json.encode(...))` + `gsub("^layout:%d+:", "test:")` blocks across the 10 snapshot test files.
- Audit the three largest snapshot fixtures:
  - `plugins/activity_center/tests/fixtures/activity_scroll_snapshots.json` (3,590L)
  - `src/lua/tests/fixtures/mux_snapshots.json` (2,098L)
  - `src/lua/tests/fixtures/select_scroll_snapshot.json` (1,349L)
- Convert scroll-window and filtering assertions in those suites into targeted structural assertions (like `src/lua/tests/test_targeted_snapshots.lua`: checking visible row texts, scroll offsets, selection highlights, and accessibility labels) rather than full-tree JSON dumps.
- Keep small, high-value golden snapshots (such as chrome/dialog/hint layout regressions) if they remain under ~250 lines and catch real geometry regressions.

### Phase 3 verification

- `zig build test-lua`
- `stylua --check src/lua/ plugins/`

---

## Phase 4: Deduplicate Lua helpers and confirmation modals

Remove duplicated utility functions and duplicate confirmation dialog widgets across `src/lua/hollow/` and `plugins/`.

### Phase 4 steps

#### 4A. Shared Lua utility helpers

- Add `M.trim(value)` (returning `nil` or trimmed string matching current callers) to `src/lua/hollow/util.lua` and expose it on `hollow.ui.kit` if bundled plugins need it without importing private modules.
- Replace the 4 copies of `trim_string` in:
  - `src/lua/hollow/workspace.lua`
  - `src/lua/hollow/ui/workspace/prompts.lua`
  - `plugins/workspace_switcher/lua/workspace_switcher/actions.lua`
  - `plugins/workspace_switcher/lua/workspace_switcher/source.lua`
- Replace the 3 local `clone_table` copies (`src/lua/hollow/ui/inline.lua`, `src/lua/hollow/ui/shared.lua`, `src/lua/hollow/ui/widgets/bars/topbar.lua`) with `util.clone_value` (verify shallow vs deep semantics at each call site before swapping).
- Replace the 3 local `now` clock helpers (`plugins/workspace_switcher/lua/workspace_switcher/projects.lua`, `plugins/workspace_switcher/lua/workspace_switcher/sessions.lua`, `src/lua/hollow/activity.lua`) with `hollow.time.now_ms()` or `util.host_now_ms`.
- Deduplicate `notify_warn` across `plugins/workspace_switcher/` and `src/lua/hollow/ui/workspace/prompts.lua` (for example via a small helper in `plugins/workspace_switcher/lua/workspace_switcher/common.lua` or `hollow.ui.kit`).
- Deduplicate `invalidate_bars` across `src/lua/hollow/config.lua`, `src/lua/hollow/keymap.lua`, and `src/lua/hollow/ui/widgets/bars/init.lua` by exposing a single internal invalidation function or emitting one event handled by `bars/init.lua`.

#### 4B. Unify destructive confirmation modals

- Compare `src/lua/hollow/ui/widgets/clipboard.lua` (134L) and `src/lua/hollow/ui/widgets/paste_confirm.lua` (150L).
- Extract their shared destructive confirmation modal layout, key handling, and `answer(allow)` flow onto `hollow.ui.confirm` (or a small shared helper under `src/lua/hollow/ui/widgets/`).
- Preserve existing throttling/coalescing behavior for automatic clipboard prompts, accessibility labels, and modal exclusivity rules.

#### 4C. Shared live-widget event subscription list

- Review the duplicated event name lists in `plugins/activity_center/lua/activity_center/widget.lua`, `plugins/workspace_switcher/lua/workspace_switcher/widget.lua`, and `src/lua/hollow/ui/widgets/mux_navigator.lua`.
- If they represent a common set of terminal/mux refresh events, expose a read-only list or helper (for example `hollow.ui.kit.subscribe_mux_updates` or a shared constant) while letting each widget append its own specific events.

#### 4D. Clarify `src/lua/hollow/ui/inline.lua` naming

- Check whether anything external requires `"hollow.ui.inline"` directly (`src/lua/hollow/ui/runtime.lua` and `test_bootstrap.lua`).
- Rename the implementation to `src/lua/hollow/ui/nodes.lua` (or `primitives.lua`) so the filename reflects its actual Clay tree-node role, leaving a 1-line compatibility shim only if external configs may require it.
- Note: adding or moving Lua files under `src/lua/` changes the embedded module list (`scripts/lua-modules.sh` and `build.zig`), so run a full build and `test_embedded_modules.lua`.

### Phase 4 verification

- `zig build test-lua`
- `zig build test-luajit`
- `zig build test-harness` (verifies bundled-plugin import guard and REPL signatures)
- `stylua --check src/lua/ plugins/`

---

## Phase 5: Break up oversized Lua closures and `harness.lua`

Eliminate 500–1,500-line single-function closures so Lua modules are readable, navigable, and testable by unit.

### Phase 5 targets and split boundaries

1. **`src/lua/hollow/term.lua`** (1,523 lines; 1,502-line `M.setup` closure)
   - Split into `src/lua/hollow/term/` with `src/lua/hollow/term.lua` (or `term/init.lua`) as a thin facade:
     - `term/tags.lua` (tag normalization, read/write/snapshot helpers)
     - `term/snapshots.lua` (`domain_snapshot`, `pane_snapshot`, `tab_snapshot`, `workspace_snapshot`)
     - `term/jobs.lua` (background job spawning/polling wrappers)
     - `term/run.lua` (promise-based command execution / completion waits)
   - Pass explicit `state` / `host_api` parameters instead of capturing 85 functions inside one closure.

2. **`src/lua/hollow/actions.lua`** (1,403 lines; 1,365-line `M.setup` closure)
   - Split into:
     - `actions/registry.lua` (registration, overrides, schema validation, invocation context stack)
     - `actions/builtins.lua` (built-in action definitions)
     - `actions/workspace_moves.lua` (`is_persistent_workspace`, `supports_workspace_move`, `workspace_move_destinations`)

3. **`src/lua/hollow/ui/shared.lua`** (1,298 lines)
   - Split theme/palette caching (`ui/palettes.lua`), style merging/chrome (`ui/chrome.lua`), and keep `ui/shared.lua` as a re-exporting facade so all existing `require("hollow.ui.shared")` callers stay intact.

4. **`plugins/activity_center/lua/activity_center/widget.lua`** (726-line `M.open`)
   - Extract list-item formatting, keyboard dispatch, and `render_layout` into module-level helpers or sibling files (`render.lua`, `keymap.lua`) under `plugins/activity_center/lua/activity_center/`.

5. **`src/lua/tests/harness.lua`** (1,172 lines; 920-line `make_host_api`)
   - Split `make_host_api` into focused sub-builders under `src/lua/tests/harness/`:
     - `harness/host_term.lua` (pane/tab/workspace/tag mocks)
     - `harness/host_ui.lua` (overlay/bar/redraw/window mocks)
     - `harness/host_runtime.lua` (clock, config, processes, host RPC mocks)
   - Keep `src/lua/tests/harness.lua` as the single entry point imported by test files.

### Phase 5 constraints

- Keep `types/hollow.lua` and `src/lua/hollow/ui/widgets/lua_repl/signatures.lua` up to date if any public Lua signatures move; check `zig build test-harness`.
- Keep bundled plugins free of private Hollow module imports.

### Phase 5 verification

- `zig build test-lua`
- `zig build test-luajit`
- `zig build test-harness`
- `stylua --check src/lua/ plugins/`

---

## Phase 6: Split oversized Zig god files along domain seams

Break down the three largest Zig files (`src/lua_bridge.zig` 10,950L, `src/render/sokol_runtime.zig` 10,619L, `src/app.zig` 4,220L) and the 1,615-line `frameCb` function into focused submodules behind stable facade files.

### Phase 6 rules

- Refactor one large Zig file per commit batch.
- Keep the `lua_bridge.zig` and `sokol_runtime.zig` refactors separate.
- Do not change behavior while moving code; do pure structural moves first, then simplify in a follow-up step if needed.
- Ensure every newly created Zig file containing `test` blocks is referenced from `src/main.zig` (or its parent facade's `test` block) so `zig build test` executes 100% of moved tests.
- Record before/after Zig test totals to prove no tests were accidentally dropped.

### 6A. Split `src/lua_bridge.zig` (10,950 lines, 348 fns, 58 tests)

Create `src/lua_bridge/` and keep `src/lua_bridge.zig` as the public facade:

- `src/lua_bridge/config.zig` — `l_set_config`, `applyNumber`, `apply*`, config parsing helpers.
- `src/lua_bridge/payload.zig` — `pushBuiltInPayload`, Lua↔JSON/table conversion helpers.
- `src/lua_bridge/term.zig` — terminal, pane, tab, workspace, and tag `l_*` C bindings.
- `src/lua_bridge/ui.zig` — overlay, bar, Clay layout, font, and shader `l_*` C bindings.
- `src/lua_bridge/session.zig` — persistent session and resume `l_*` bindings.
- `src/lua_bridge/process.zig` — process job, HTP, and host `l_*` bindings.
- `src/lua_bridge/expose.zig` — break up the 680-line `exposeHollowTable` into grouped registration tables per domain.
- `src/lua_bridge/tests.zig` — move the 58 colocated tests (wired via `comptime { _ = @import("lua_bridge/tests.zig"); }` in a `test` block).

### 6B. Split `src/render/sokol_runtime.zig` (10,619 lines, 336 fns, 33 tests)

Create `src/render/sokol/` (or sibling modules under `src/render/`) and keep `src/render/sokol_runtime.zig` as the facade:

- `src/render/sokol/frame.zig` — decompose the 1,615-line `frameCb` into explicit phase functions:
  - `tickAndReapFrame` (resize guard, `tick()`, dead-pane texture reaping, quit check)
  - `renderOffscreenPanes` (Phase 1 cached RT offscreen passes + atlas flush)
  - `renderSwapchainPass` (Phase 2 background layers, pane blits/direct draw, tiled seams, bell flash, top bar, notices, Lua overlays, post-process)
  - `recordFrameTimings` (phase timing accumulation and debug counters)
- `src/render/sokol/pointer.zig` — `handleMouseButton` (588L), `handleMouseMove` (285L), pane drag/dock drop hit-testing.
- `src/render/sokol/ui_surfaces.zig` — `renderLuaWidgets` (185L), `renderBarWidgetSurface` (164L), native session notice cards.
- `src/render/sokol/win32_window.zig` — Win32 `windowProc` (183L) and Windows-only subclassing/DPI helpers.
- `src/render/sokol/tests.zig` — colocated runtime unit tests.

### 6C. Trim `src/app.zig` (4,220 lines, 172 fns, 21 tests)

- Move `tickPanes` (420L) and pane polling/redraw scheduling into `src/app/pane_tick.zig`.
- Move screen/layout snapshot builders into `src/app/snapshots.zig`.
- Keep `App` struct definition, top-level lifecycle (`init`/`deinit`/`tick`), and public facade methods in `src/app.zig`.

### 6D. Secondary large Zig files (optional follow-up)

- `src/agent/session_posix.zig` (2,543L): extract OSC 7577 recovery logic (`session_posix_recovery.zig`) and handoff wiring from socket server dispatch.
- `src/native_cli.zig` (2,246L): extract command argument parsers (`src/cli/parse.zig`) from execution/formatting.
- `src/app/input.zig`: break up `processInputQueue` (480L) into per-event-kind handlers.

### Phase 6 verification (after each sub-phase)

- `zig build test-all --summary failures`
- `zig build --build-file build-agent.zig --cache-dir .zig-cache-agent test-cli --summary failures`
- `./launch.sh --build-only`
- Compare passed Zig test counts before and after each split using `zig build test --summary all` (redirected to `/tmp/opencode/`).

---

## Phase 7: Organize `scripts/` and prune completed plan docs

Eliminate inconsistent script layouts, dead one-off scripts, and stale completed plans.

### Phase 7 steps

#### 7A. Audit and organize `scripts/`

- Inventory the 16 unreferenced scripts flagged during the audit:
  - Benchmarks/profilers: `agent_pty_read_bench.py`, `bench-picker-memory.lua`, `bench-pickers.lua`, `bench-ui-style.lua`, `renderer-bench.py`, `app-profile-fixture.lua`, `app_profile_memory.ps1`, `run-app-profile.ps1`, `summarize_windows_process_group.py`.
  - Dev/diagnostic helpers: `diagnose-picker-lifecycle.lua`, `trace-terminal.sh`, `wsl-dev-watch.sh`, `typecheck/.emmyrc.json`, `typecheck/ui_styles.lua`.
  - Unwired test/connector scripts: `test-program-status-cli.py` (137L), `agent_connectors.py` (290L — check if imported by `scripts/tests/test_agent_connectors.py` or `agent_conformance.py`).
- Before deleting any script, run `git grep` for its stem without extension (Python modules may be imported via `import agent_connectors`).
- Wire `scripts/test-program-status-cli.py` into `scripts/tests/` if it tests live CLI behavior, or delete it if superseded by `scripts/test_zig_cli.py`.
- Deduplicate the shared picker benchmark harness between `scripts/bench-picker-memory.lua` and `scripts/bench-pickers.lua`.
- Standardize Python test discovery under `scripts/tests/` so `python3 -m unittest discover -s scripts/tests` is the single convention, updating `build.zig`, `src/agent/build_steps.zig`, `src/cli_build_steps.zig`, `Makefile`, and `.github/workflows/` in the same change.

#### 7B. Clean up completed `docs/*-plan.md` files

- Review the 9 `docs/*-plan.md` files:
  - Completed plans (`docs/context-menu-plan.md`, `docs/persistent-sessions-upgrade-plan.md`, `docs/program-resume-plan.md`, and any others whose features have shipped guides in `docs/`): either move to `docs/archive/` or delete after verifying every durable rule is captured in its feature guide (`docs/README.md`).
  - Keep active plans (`docs/bundled-plugins-plan.md`, `docs/agent-multiplexing-plan.md`, `docs/cleanup-plan.md`) in `docs/`.
- Check for broken relative links in `docs/` after moving or removing any file.

### Phase 7 verification

- `zig build test-harness`
- `scripts/test-launch.sh`
- `npx markdownlint docs/`

---

## Phase 8: Add lightweight guardrails to `zig build test-harness`

Catch new slop automatically in local and CI harness runs without slowing down normal builds.

### Phase 8 checks (`scripts/tests/test_repo_hygiene.py`)

1. **No orphan Zig test files**: every `src/**/*_test.zig` file must be referenced by `build.zig`, `build-agent.zig`, `src/`, or `.github/workflows/`.
2. **No `package.path` overrides in Lua tests**: fail if any `test_*.lua` under `src/lua/tests/` or `plugins/*/tests/` mutates `package.path`.
3. **No legacy `harness.assert_*` calls**: fail if any Lua test reintroduces `harness.assert_*` instead of Busted `assert.*`.
4. **File-size budget (ratchet)**: maintain an explicit allowlist of current large files with their line caps so no new file crosses 1,000 lines silently and existing allowlisted files can only shrink over time.

### Phase 8 verification

- `zig build test-harness`
- `zig build test-all --summary failures`

---

## Progress checklist

- [x] Phase 1: Remove orphan Zig files
- [x] Phase 2A: Extract `src/json_util.zig`
- [x] Phase 2B: Extract `src/agent/util.zig` and Windows arg quoting helper
- [x] Phase 2C: Deduplicate `src/term/pane_runtime.zig` sanitizer
- [x] Phase 2D: Local Zig deduplications (`main.zig`, `terminal_render.zig`, `shaping.zig`/`synth_glyphs.zig`, `session/`, `native_cli.zig`)
- [x] Phase 3A: Remove redundant `package.path` lines in Lua tests
- [x] Phase 3B: Standardize on Busted `assert.*` and `before_each`
- [x] Phase 3C: Prune trivial Lua tests and merge 1-test micro-files
- [x] Phase 3D: Extract snapshot helper and shrink oversized JSON snapshot fixtures
- [x] Phase 4: Deduplicate Lua helpers, confirmation modals, and rename `ui/inline.lua`
- [x] Phase 5: Split oversized Lua `M.setup` closures and `harness.lua`
- [x] Phase 6A: Split `src/lua_bridge.zig`
- [x] Phase 6B: Split `src/render/sokol_runtime.zig`
- [x] Phase 6C: Trim `src/app.zig`
- [x] Phase 7: Organize `scripts/` and prune completed plan docs
- [x] Phase 8: Add `scripts/tests/test_repo_hygiene.py` guardrails

## Findings

### Phase 1

- Removed the unreferenced `src/app_profile_test.zig` wrapper.
  The `FILETIME conversion` test is registered in `src/main.zig`.
- Kept `src/host_wsl_home_fixture.zig` for manual Windows/WSL teardown tests.
  `scripts/agent_windows_teardown_tests.py` takes its binary via `--fixture`.
- Kept `src/host_windows_test.zig` and its Windows CI invocation.
- `zig build test`, `test-all`, and the standalone `test-cli` step passed.
- Markdown lint reports existing issues outside the Phase 1 edits.

### Phase 2

- JSON cloning keeps the command layer's allocation-failure cleanup.
- Windows owner arguments stay fully quoted.
  The WSL keeper still leaves simple `--exec` arguments bare.
- PTY reads share one filter loop and still bulk-copy ordinary text spans.
  Unfiltered output can still return the original input buffer.
- Session open and query leave frames after the matching reply queued.
- Native tests, `test-all`, standalone CLI tests, and the Windows build passed.
- Agent loop, PTY, and session transport tests also passed.
- The first renderer comparison used different font fallbacks and was invalid.
  With identical fonts, all render counters matched.
  Paired ReleaseFast medians were 1.4–4.2% lower across three scenarios.

### Phase 3

- Busted supplies module paths for both core and bundled-plugin tests.
  Plugin tests still restore the path after exercising runtime path changes.
- Suites now seed their own mutable state, including in shuffled execution.
- Kept the core-only and disabled-plugin boot checks.
- Replaced 7,037 lines of scroll fixtures with focused layout assertions.
- Both Lua test entry points passed.
  The full StyLua check reports 23 previously unformatted files.

### Phase 4

- The three live widgets keep their exact refresh event sets.
- Clipboard reads and paste prompts share one dialog implementation.
  Request authorization, throttling, and coalescing stay with each caller.
- Node helpers load from `hollow.ui.nodes`.
  The old import still works with only the embedded module searcher.
- Lua, bundled LuaJIT, harness tests, and the Windows build passed.
  The full StyLua check reports the same 23 previously unformatted files.

### Phase 5

- Split `hollow.term` into `term/{tags,snapshots,run,sessions,input,panes}.lua` behind `term.lua`.
  Moved `hollow.term.run_domain_process` into `M.setup` so it uses the passed `hollow` and `host_api` references instead of globals.
- Split `hollow.actions` into `actions/{registry,builtins,workspace_moves}.lua` behind `actions.lua`.
- Split `hollow.ui.shared` into `ui/{palettes,chrome,search,text_nodes}.lua` with `attach(target)` wiring so monkey-patched `shared` methods remain observable by internal callers.
- Split `activity_center/widget.lua` into `format.lua`, `render.lua`, and `keymap.lua` using only `hollow.bundled.activity_center.*` and public `hollow.ui.kit` seams.
- Split `src/lua/tests/harness.lua` into `harness/{host_runtime,host_term,host_ui}.lua` and replaced hardcoded bundled-plugin module lists with directory discovery.
- `zig build test-lua` (1,160 passed), `zig build test-luajit`, `zig build test-harness`, `zig build test`, and `stylua --check` on all touched files passed.

### Phase 6A

- Split `src/lua_bridge.zig` (10,930L) into a 2,515L facade plus `src/lua_bridge/{config,expose,payload,process,session,term,ui,tests}.zig`.
  Replaced the 680-line `exposeHollowTable` chain with grouped binding tables in `src/lua_bridge/expose.zig`.
- Root Zig test counts: 681 pass / 14 skip (695 total) before → 682 pass / 14 skip (696 total, +1 `test` wrapper block importing `lua_bridge/tests.zig`) after, confirming all 58 moved tests run.
- `zig build test-all`, standalone `test-cli`, and `./launch.sh --build-only` passed.

### Phase 6B

- Split `src/render/sokol_runtime.zig` (10,619L) into a 1,925L facade plus `src/render/sokol/{frame,pointer,ui_surfaces,win32_window,tests}.zig`.
  Decomposed the 1,615-line `frameCb` into `tickAndReapFrame`, `renderOffscreenPanes`, `renderSwapchainPass`, and `recordFrameTimings` sharing a `FrameContext`.
- Root Zig test counts: 682 pass / 14 skip (696 total) before → 683 pass / 14 skip (697 total, +1 `test` wrapper block importing `sokol/tests.zig`) after, confirming all 33 moved tests run.
- `zig build test-all`, standalone `test-cli`, and `./launch.sh --build-only` (exercising Windows-only `win32_window.zig`) passed.

### Phase 6C

- Trimmed `src/app.zig` (4,163L → 3,092L) by extracting pane polling/redraw scheduling, bar cache refresh timing, session takeover sync, and layout resize handling into `src/app/pane_tick.zig` (729L) and JSON/screen/layout/UI-semantics snapshot builders into `src/app/snapshots.zig` (524L), keeping thin forwarding methods on `App`.
- Root Zig test counts: 683 pass / 14 skip (697 total) before and after, confirming zero dropped tests.
- `zig build test-all`, standalone `test-cli`, and `./launch.sh --build-only` passed.

### Phase 7

- Audited the flagged scripts: `agent_connectors.py` is imported by 11 agent scripts, and the benchmark/profiler/typecheck helpers are referenced by docs and dev workflows; kept them intact.
- Deduplicated the shared picker benchmark harness into `scripts/picker_bench.lua` for `scripts/bench-pickers.lua` and `scripts/bench-picker-memory.lua`, and updated them plus `scripts/diagnose-picker-lifecycle.lua` to boot the bundled `workspace_switcher` plugin via `harness.boot_workspace_switcher()`.
- Moved `scripts/test-program-status-cli.py` and `scripts/test_windows_process_group.py` into `scripts/tests/` so `python3 -m unittest discover -s scripts/tests` runs them automatically (95 tests passing in `zig build test-harness`), and removed the redundant standalone CI step from `.github/workflows/agent.yml`.
  Kept `scripts/test_agent_pane_bench.py`, `scripts/test_agent_mux.py`, and `scripts/test_zig_cli.py` at top-level because their Zig build steps pass compiled binaries via arguments/env.
- Archived the 7 completed plan docs (`clay-migration-plan.md`, `ui-components-plan.md`, `context-menu-plan.md`, `dock-ux-plan.md`, `persistent-sessions-upgrade-plan.md`, `program-resume-plan.md`, `workspace-picker-plan.md`) into `docs/archive/`, updated all relative links, and verified zero broken doc links.
- `zig build test-harness` (95 tests) and `scripts/test-launch.sh` passed.

### Phase 8

- Added `scripts/tests/test_repo_hygiene.py` under `scripts/tests/` so `zig build test-harness` and CI enforce:
  1. zero orphan `src/**/*_test.zig` files,
  2. zero `package.path` overrides in Lua tests (allowing only `test_plugins.lua`'s `after_each` restore),
  3. zero legacy `harness.assert_*` calls in Lua tests, and
  4. a 1,000-line ratchet budget covering all `src/` and `plugins/` source files with an explicit allowlist of the 35 existing files over 1,000 lines.
- `zig build test-harness` (99 tests) and `zig build test-all --summary failures` passed.

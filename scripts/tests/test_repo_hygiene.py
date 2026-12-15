#!/usr/bin/env python3
"""Lightweight repository hygiene guardrails run by `zig build test-harness`."""

import pathlib
import re
import unittest

REPO_ROOT = pathlib.Path(__file__).resolve().parents[2]
MAX_NEW_FILE_LINES = 1000

# Ratchet allowlist for source files currently exceeding MAX_NEW_FILE_LINES.
# Caps must only shrink or be removed as files are split further.
LARGE_FILE_BUDGET = {
    "src/agent/kitty_file.zig": 1076,
    "src/agent/session_posix.zig": 2535,
    "src/agent/session_runtime_windows.zig": 1192,
    "src/app.zig": 3092,
    "src/app/command_dispatcher.zig": 1223,
    "src/app/copy_mode.zig": 1143,
    "src/app/input.zig": 1312,
    "src/app/session_controller.zig": 2042,
    "src/app/session_spawn.zig": 1325,
    "src/bench/renderer_bench.zig": 1544,
    "src/config.zig": 1287,
    "src/lua/hollow/keymap.lua": 1166,
    "src/lua/hollow/workspace.lua": 1129,
    "src/lua/tests/test_activity.lua": 1123,
    "src/lua/tests/test_ui_layout.lua": 1138,
    "src/lua_bridge.zig": 2515,
    "src/lua_bridge/config.zig": 1844,
    "src/lua_bridge/process.zig": 1171,
    "src/lua_bridge/term.zig": 1900,
    "src/lua_bridge/tests.zig": 1526,
    "src/mux/mux.zig": 1802,
    "src/mux/tests.zig": 1230,
    "src/native_cli.zig": 2163,
    "src/pty/pty_windows.zig": 1340,
    "src/render/ft_renderer.zig": 1674,
    "src/render/post_shader.zig": 1007,
    "src/render/sokol/frame.zig": 2242,
    "src/render/sokol/pointer.zig": 2705,
    "src/render/sokol/ui_surfaces.zig": 2850,
    "src/render/sokol_runtime.zig": 1925,
    "src/render/terminal_render.zig": 1264,
    "src/session_transport_test.zig": 1509,
    "src/term/ghostty.zig": 2263,
    "src/term/pane_runtime.zig": 1539,
    "src/ui/clay_test.zig": 1033,
}

PACKAGE_PATH_ASSIGN_RE = re.compile(r"(?<!['\"])\bpackage\.path\s*=")
LEGACY_HARNESS_ASSERT_RE = re.compile(r"\bharness\.assert_[A-Za-z0-9_]+")


def lua_test_files():
    files = list((REPO_ROOT / "src" / "lua" / "tests").rglob("test_*.lua"))
    plugins_dir = REPO_ROOT / "plugins"
    if plugins_dir.is_dir():
        for tests_dir in plugins_dir.glob("*/tests"):
            files.extend(tests_dir.rglob("test_*.lua"))
    return sorted(files)


class RepoHygieneTests(unittest.TestCase):
    def test_no_orphan_zig_test_files(self):
        zig_tests = sorted((REPO_ROOT / "src").rglob("*_test.zig"))
        self.assertTrue(zig_tests, "expected Zig *_test.zig files under src/")

        reference_files = [
            REPO_ROOT / "build.zig",
            REPO_ROOT / "build-agent.zig",
        ]
        reference_files.extend((REPO_ROOT / "src").rglob("*.zig"))
        workflows_dir = REPO_ROOT / ".github" / "workflows"
        if workflows_dir.is_dir():
            reference_files.extend(workflows_dir.glob("*.yml"))
            reference_files.extend(workflows_dir.glob("*.yaml"))

        corpus = {
            path.resolve(): path.read_text(encoding="utf-8", errors="ignore")
            for path in reference_files
            if path.is_file()
        }

        orphans = []
        for test_file in zig_tests:
            resolved = test_file.resolve()
            basename = test_file.name
            referenced = any(
                other != resolved and basename in text
                for other, text in corpus.items()
            )
            if not referenced:
                orphans.append(test_file.relative_to(REPO_ROOT).as_posix())

        self.assertEqual(
            orphans,
            [],
            f"Orphan Zig test files not referenced by build/src/workflows: {orphans}",
        )

    def test_no_package_path_overrides_in_lua_tests(self):
        violations = []
        for path in lua_test_files():
            rel = path.relative_to(REPO_ROOT).as_posix()
            for lineno, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
                stripped = line.strip()
                if stripped.startswith("--"):
                    continue
                if not PACKAGE_PATH_ASSIGN_RE.search(stripped):
                    continue
                # Plugin tests legitimately restore package.path in after_each
                # after exercising runtime plugin path registration.
                if rel == "src/lua/tests/test_plugins.lua" and stripped == "package.path = saved_path":
                    continue
                violations.append(f"{rel}:{lineno}: {stripped}")

        self.assertEqual(
            violations,
            [],
            "Lua tests must rely on Busted module paths instead of mutating package.path:\n"
            + "\n".join(violations),
        )

    def test_no_legacy_harness_assert_calls_in_lua_tests(self):
        violations = []
        for path in lua_test_files():
            rel = path.relative_to(REPO_ROOT).as_posix()
            for lineno, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
                if LEGACY_HARNESS_ASSERT_RE.search(line):
                    violations.append(f"{rel}:{lineno}: {line.strip()}")

        self.assertEqual(
            violations,
            [],
            "Use Busted assert.* instead of legacy harness.assert_* helpers:\n"
            + "\n".join(violations),
        )

    def test_source_file_size_budget(self):
        over_budget = []
        stale_allowlist = []
        source_suffixes = {".zig", ".lua", ".c", ".h"}

        for rel, cap in sorted(LARGE_FILE_BUDGET.items()):
            path = REPO_ROOT / rel
            if not path.is_file():
                stale_allowlist.append(f"{rel} (missing; remove from LARGE_FILE_BUDGET)")
                continue
            lines = len(path.read_text(encoding="utf-8", errors="ignore").splitlines())
            if lines <= MAX_NEW_FILE_LINES:
                stale_allowlist.append(
                    f"{rel} ({lines}L <= {MAX_NEW_FILE_LINES}L; remove from LARGE_FILE_BUDGET)"
                )

        for root_name in ("src", "plugins"):
            root = REPO_ROOT / root_name
            if not root.is_dir():
                continue
            for path in sorted(root.rglob("*")):
                if not path.is_file() or path.suffix not in source_suffixes:
                    continue
                if "fixtures" in path.parts or ".zig-cache" in path.parts:
                    continue
                rel = path.relative_to(REPO_ROOT).as_posix()
                lines = len(path.read_text(encoding="utf-8", errors="ignore").splitlines())
                cap = LARGE_FILE_BUDGET.get(rel, MAX_NEW_FILE_LINES)
                if lines > cap:
                    over_budget.append(f"{rel}: {lines} lines (cap {cap})")

        self.assertEqual(
            over_budget,
            [],
            "Source files exceeded line-count budget (split the module rather than raising caps):\n"
            + "\n".join(over_budget),
        )
        self.assertEqual(
            stale_allowlist,
            [],
            "Tighten LARGE_FILE_BUDGET for removed/shrunk files:\n"
            + "\n".join(stale_allowlist),
        )


if __name__ == "__main__":
    unittest.main()

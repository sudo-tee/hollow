"""Check shell integration activation without requiring a GUI pane ID."""

import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]


class ShellIntegrationTests(unittest.TestCase):
    def check_shell(self, shell, pane_id, transport, active):
        executable = shutil.which(shell)
        env = {key: value for key, value in os.environ.items()
               if not key.startswith(("HOLLOW_", "_HOLLOW_"))}
        if pane_id is not None:
            env["HOLLOW_PANE_ID"] = pane_id
        if transport is not None:
            env["HOLLOW_TRANSPORT"] = transport

        # Discard initial tty reports; capture the real command-start event
        # through the shell's transport helper instead of needing /dev/tty.
        if shell == "fish":
            script = """
source $argv[1] 2>/dev/null
functions -q __hollow_preexec; or exit 0
function __hollow_tty_print
end
function hollow_htp_send_raw
    printf '%s\\n' "$argv[1]"
end
emit fish_preexec ': regression.txt'
"""
            args = ["--no-config", "-c", script, str(ROOT / "shell-integration/fish.fish")]
        else:
            command = "trap '_hollow_preexec' DEBUG; : regression.txt" if shell == "bash" else "_hollow_preexec ': regression.txt'"
            script = """
source "$1" 2>/dev/null
trap - DEBUG 2>/dev/null
type _hollow_preexec >/dev/null 2>&1 || exit 0
_hollow_tty_printf() { :; }
__hollow_tty_print() { :; }
hollow_htp_send_raw() { printf '%s\\n' "$1"; }
_hollow_cmd_started=0
""" + command
            flags = ["--noprofile", "--norc"] if shell == "bash" else ["-f"]
            args = [*flags, "-c", script, "hollow-test", str(ROOT / f"shell-integration/{shell}.{'sh' if shell == 'bash' else 'zsh'}")]

        result = subprocess.run([executable, *args], env=env, capture_output=True,
                                text=True, timeout=10)
        self.assertEqual(result.returncode, 0, result.stderr)
        if active:
            event = json.loads(result.stdout)
            self.assertEqual(event["name"], "command_started")
            self.assertEqual(event["payload"]["command"], ": regression.txt")
            self.assertEqual(event["payload"]["cwd"], os.getcwd())
        else:
            self.assertEqual(result.stdout, "")

    def check_activation(self, shell):
        if shutil.which(shell) is None:
            self.skipTest(f"{shell} is not installed")
        for pane_id, transport, active in (
            (None, "osc", True),
            ("", "osc", True),
            ("42", None, True),
            (None, None, False),
            (None, "socket", False),
        ):
            with self.subTest(pane_id=pane_id, transport=transport):
                self.check_shell(shell, pane_id, transport, active)

    def test_bash_activation(self):
        self.check_activation("bash")

    def test_bash_preexec_hooks_preserve_existing_integration(self):
        for pending in (False, True):
            with self.subTest(pending_install=pending):
                self.check_bash_preexec(pending)

    def check_bash_preexec(self, pending):
        if shutil.which("bash") is None:
            self.skipTest("bash is not installed")
        script = r'''
bash_preexec_imported=defined
preexec_functions=(existing_preexec)
precmd_functions=(existing_precmd)
trap ':' DEBUG
PROMPT_COMMAND=existing_prompt
if [[ $HOLLOW_TEST_PENDING == 1 ]]; then
    __bp_install_string=pending_install
    PROMPT_COMMAND=pending_install
    __bp_install() { PROMPT_COMMAND=installed; }
fi
source "$1" 2>/dev/null
[[ $(trap -p DEBUG) == "trap -- ':' DEBUG" ]] || exit 1
if [[ $HOLLOW_TEST_PENDING == 1 ]]; then
    [[ $PROMPT_COMMAND == installed ]] || exit 2
else
    [[ $PROMPT_COMMAND == existing_prompt ]] || exit 2
fi
[[ ${preexec_functions[*]} == 'existing_preexec _hollow_preexec' ]] || exit 3
[[ ${precmd_functions[*]} == '_hollow_precmd existing_precmd' ]] || exit 4
_hollow_tty_printf() { :; }
hollow_htp_send_raw() { printf '%s\n' "$1"; }
_hollow_preexec 'nvim file.txt'
'''
        result = subprocess.run(
            [shutil.which("bash"), "--noprofile", "--norc", "-c", script,
             "hollow-test", str(ROOT / "shell-integration/bash.sh")],
            env={**os.environ, "HOLLOW_TRANSPORT": "osc",
                 "HOLLOW_TEST_PENDING": "1" if pending else "0"},
            capture_output=True, text=True, timeout=10,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        event = json.loads(result.stdout)
        self.assertEqual(event["payload"]["command"], "nvim file.txt")

    def test_zsh_activation(self):
        self.check_activation("zsh")

    def test_fish_activation(self):
        self.check_activation("fish")

    def check_resume(self, shell):
        executable = shutil.which(shell)
        if executable is None:
            self.skipTest(f"{shell} is not installed")
        arguments = ["$(echo expanded)", "a; b", "", "two words", "  spaced  ", "-n"]
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            handoff = root / "resume file.argv"
            handoff.write_bytes(b"\0".join(word.encode() for word in ["hollow-probe", *arguments]) + b"\0")
            probe = root / "hollow-probe"
            probe.write_text(
                "#!/usr/bin/env python3\n"
                "import json, os, sys\n"
                "print(json.dumps([sys.argv[1:], 'HOLLOW_RESUME_FILE' in os.environ]))\n"
            )
            probe.chmod(0o700)
            env = {key: value for key, value in os.environ.items()
                   if not key.startswith(("HOLLOW_", "_HOLLOW_"))}
            env.update(HOLLOW_TRANSPORT="osc", HOLLOW_RESUME_FILE=str(handoff),
                       PATH=f"{directory}{os.pathsep}{env['PATH']}")
            if shell == "fish":
                snippet = r'''
function hollow-probe
    echo function-was-called
end
source "$argv[1]" 2>/dev/null
set -q HOLLOW_RESUME_FILE; and exit 5
emit fish_prompt
emit fish_prompt
'''
                flags = ["--no-config"]
                suffix = "fish"
                argv = [str(ROOT / f"shell-integration/{shell}.{suffix}")]
            else:
                snippet = r'''
hollow-probe() { echo function-was-called; }
source "$1" 2>/dev/null
[[ -z ${HOLLOW_RESUME_FILE+x} ]] || exit 5
_hollow_resume_once
_hollow_resume_once
'''
                flags = ["--noprofile", "--norc"] if shell == "bash" else ["-f"]
                suffix = "sh" if shell == "bash" else "zsh"
                argv = ["hollow-test", str(ROOT / f"shell-integration/{shell}.{suffix}")]
            result = subprocess.run([executable, *flags, "-c", snippet, *argv], env=env,
                                    capture_output=True, text=True, timeout=10)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(json.loads(result.stdout), [arguments, False])
            self.assertFalse(handoff.exists())

    def test_bash_resume_argv(self):
        self.check_resume("bash")

    def test_zsh_resume_argv(self):
        self.check_resume("zsh")

    def test_fish_resume_argv(self):
        self.check_resume("fish")


if __name__ == "__main__":
    unittest.main()

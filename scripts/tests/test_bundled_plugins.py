import re
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
LITERAL_REQUIRE = re.compile(r"""\brequire\s*\(?\s*(['"])(hollow\.[^'"\r\n]+)\1""")
PUBLIC_MODULES = {"hollow.plugins", "hollow.shape"}


class BundledPluginTests(unittest.TestCase):
    def test_plugins_use_public_hollow_modules(self):
        plugins = ROOT / "plugins"
        violations = []
        for path in sorted(plugins.rglob("*.lua")):
            plugin_id = path.relative_to(plugins).parts[0]
            own_modules = f"hollow.bundled.{plugin_id}."
            for match in LITERAL_REQUIRE.finditer(path.read_text(encoding="utf-8")):
                module = match[2]
                if module not in PUBLIC_MODULES and not module.startswith(own_modules):
                    violations.append(f"{path.relative_to(ROOT)}: {module}")
        self.assertFalse(
            violations,
            "Use the public namespaces on require('hollow') in bundled plugins:\n"
            + "\n".join(violations),
        )

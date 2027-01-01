import os
import subprocess
import sys
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))


class AlkuGramPluginSchemeTests(unittest.TestCase):
    def test_plugins_use_the_current_scheme(self):
        """An API layer update has to renew the scheme of plugins' requests too, or all of them fail."""
        result = subprocess.run(
            [sys.executable, os.path.join(ROOT, "tools/alkugram-plugin-scheme.py"), "--check"],
            capture_output=True, text=True
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()

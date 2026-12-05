#!/usr/bin/env python3
"""Release mode/packaging boundary checks; never imports signing material."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
FIELDS = ("DEVID_CERT_P12_BASE64", "DEVID_CERT_PASSWORD", "DEVID_SIGNING_IDENTITY",
          "APPLE_TEAM_ID", "APPLE_ID", "APPLE_APP_SPECIFIC_PASSWORD")


class ReleaseTests(unittest.TestCase):
    def mode(self, values):
        env = {k: v for k, v in os.environ.items() if k not in FIELDS}
        env.update(values)
        return subprocess.run(["bash", str(ROOT / "Scripts/release_mode.sh")],
                              env=env, text=True, capture_output=True)

    def test_no_credentials_selects_adhoc(self):
        result = self.mode({})
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip(), "adhoc")

    def test_every_partial_configuration_fails(self):
        for missing in FIELDS:
            with self.subTest(missing=missing):
                result = self.mode({k: "non-secret-fixture" for k in FIELDS if k != missing})
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("incomplete", result.stderr)
                self.assertNotIn("non-secret-fixture", result.stdout + result.stderr)

    def test_full_configuration_selects_developer_id(self):
        result = self.mode({k: "non-secret-fixture" for k in FIELDS})
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip(), "developer-id")

    def test_notary_rejects_invalid_result_even_when_tool_exits_zero(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            tool = tmp / "xcrun"
            tool.write_text('#!/bin/bash\nprintf \'%s\\n\' \'{"status":"Invalid"}\'\n')
            tool.chmod(0o755)
            env = dict(os.environ, PATH=str(tmp) + ":" + os.environ["PATH"],
                       APPLE_ID="fixture", APPLE_TEAM_ID="fixture", APPLE_APP_SPECIFIC_PASSWORD="fixture")
            result = subprocess.run(["bash", str(ROOT / "Scripts/notarize.sh"), str(tmp / "input.zip")],
                                    env=env, capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("not accepted", result.stderr)
            tool.write_text('#!/bin/bash\nprintf \'%s\\n\' \'{"status":"Accepted"}\'\n')
            result = subprocess.run(["bash", str(ROOT / "Scripts/notarize.sh"), str(tmp / "input.zip")],
                                    env=env, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)

    def test_package_rejects_unsafe_version_before_creating_output(self):
        with tempfile.TemporaryDirectory() as tmp:
            target = Path(tmp) / "output"
            result = subprocess.run(["bash", str(ROOT / "Scripts/package_dmg.sh"),
                                     "../../bad", "/does/not/exist.app", str(target)],
                                    text=True, capture_output=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("version", result.stderr)
            self.assertFalse(target.exists())

    def test_package_has_app_applications_link_and_matching_checksum(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            app = tmp / "GPro Copilot.app"
            app.mkdir()
            (app / "fixture").write_text("bundle input")
            bin_dir = tmp / "bin"
            bin_dir.mkdir()
            dmgbuild = bin_dir / "dmgbuild"
            dmgbuild.write_text('''#!/bin/bash
set -eu
[ "$1" = -s ]
settings="$2"
volume="$3"
out="$4"
[ "$volume" = "GPro Copilot" ]
[ -s "$settings" ]
grep -q "Applications" "$settings"
! grep -q "LICENSE" "$settings"
! grep -q "THIRD_PARTY_NOTICES" "$settings"
[ -d "$GPRO_DMG_APP" ]
[ -s "$GPRO_DMG_BACKGROUND" ]
printf 'controlled disk image' > "$out"
''')
            dmgbuild.chmod(0o755)
            out = tmp / "output"
            env = dict(os.environ, PATH=str(bin_dir) + ":" + os.environ["PATH"])
            result = subprocess.run(["bash", str(ROOT / "Scripts/package_dmg.sh"),
                                     "1.0.0", str(app), str(out)], env=env,
                                    text=True, capture_output=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertTrue((out / "GProCopilot-1.0.0-arm64.dmg").is_file())
            check = subprocess.run(["shasum", "-a", "256", "-c", "GProCopilot-1.0.0-arm64.dmg.sha256"],
                                   cwd=out, capture_output=True, text=True)
            self.assertEqual(check.returncode, 0, check.stderr)


if __name__ == "__main__":
    unittest.main()

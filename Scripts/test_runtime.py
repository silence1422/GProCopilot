#!/usr/bin/env python3
"""Exercise runtime validation against controlled Android tool boundaries (no keys)."""
import base64
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
AGENT_SECRETS = ("AGENT_KEYSTORE_P12_BASE64", "AGENT_KEYSTORE_PASSWORD", "AGENT_KEY_ALIAS")


class RuntimeValidationTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        (self.root / "Scripts").mkdir()
        for name in ("verify_agent.sh", "android_sdk.sh", "embed_runtime.sh", "fetch_adb.sh",
                     "build_agent.sh", "prepare_agent_release.sh"):
            source = ROOT / "Scripts" / name
            if source.exists():
                shutil.copy2(source, self.root / "Scripts" / name)
        (self.root / "tools/device_agent").mkdir(parents=True)
        (self.root / "tools/device_agent/version.properties").write_text("VERSION_CODE=11\nVERSION_NAME=1.9\n")
        (self.root / "Scripts/release-cert-sha256.txt").write_text("a" * 64 + "\n")
        self.runtime = self.root / "Resources/release_runtime"
        self.runtime.mkdir(parents=True)
        (self.runtime / "GProCopilotAgent.apk").write_bytes(b"controlled APK input")
        (self.runtime / "agent_version.txt").write_text("11\n")
        self.fake_build = self.root / "tools/device_agent/build.sh"
        self.fake_build.write_text('''#!/bin/bash
set -euo pipefail
args="$*"
out=""
while [ "$#" -gt 0 ]; do
    case "$1" in
        --variant) [ "${2:-}" = release ]; shift 2 ;;
        --output) out="${2:-}"; shift 2 ;;
        *) exit 2 ;;
    esac
done
[ -n "$out" ] || exit 2
[ "${FAKE_BUILD_FAIL:-0}" = 1 ] && exit 9
[ -s "${GPRO_RELEASE_KEYSTORE:-}" ] || exit 3
[ -n "${GPRO_RELEASE_KEY_ALIAS:-}" ] || exit 3
[ -s "${GPRO_RELEASE_KEYSTORE_PASS_FILE:-}" ] || exit 3
[ "$(stat -f '%Lp' "$GPRO_RELEASE_KEYSTORE_PASS_FILE")" = 600 ] || exit 4
[ -z "${AGENT_KEYSTORE_PASSWORD:-}" ] || exit 6
[ -z "${AGENT_KEYSTORE_P12_BASE64:-}" ] || exit 6
if [ -n "${AGENT_TEST_PASSWORD:-}" ]; then
    case "$args" in *"$AGENT_TEST_PASSWORD"*) exit 5 ;; esac
fi
mkdir -p "$out"
printf 'controlled APK input' > "$out/GProCopilotAgent.apk"
printf '%s\\n' "$args" > "$out/build-args.txt"
printf '%s\\n' "$GPRO_RELEASE_KEY_ALIAS" > "$out/build-alias.txt"
''')
        self.fake_build.chmod(0o755)
        self.sdk = self.root / "sdk"
        (self.sdk / "platforms/android-34").mkdir(parents=True)
        (self.sdk / "platforms/android-34/android.jar").touch()
        tools = self.sdk / "build-tools/34.0.0"
        tools.mkdir(parents=True)
        (tools / "aapt2").write_text('#!/bin/bash\nprintf "%s\\n" "$BADGING"\n')
        (tools / "apksigner").write_text(
            '#!/bin/bash\n[ "${SIGNATURE_VALID:-yes}" = yes ] || exit 1\n'
            'printf "Signer #1 certificate SHA-256 digest: %s\\n" "$CERT"\n'
            'printf "Signer #1 certificate DN: %s\\n" "$DN"\n')
        for tool in tools.iterdir():
            tool.chmod(0o755)
        self.env = dict(os.environ, ANDROID_HOME=str(self.sdk), ANDROID_SDK_ROOT=str(self.sdk),
                        BADGING="package: name='com.silencelee.agent' versionCode='11' versionName='1.9'",
                        CERT="a" * 64, DN="CN=GProCopilot Agent")

    def run_validation(self, mode="release"):
        return subprocess.run(["bash", str(self.root / "Scripts/verify_agent.sh"), mode, str(self.runtime)],
                              env=self.env, capture_output=True, text=True)

    def test_accepts_signed_release_with_matching_identity(self):
        result = self.run_validation()
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_rejects_missing_apk(self):
        (self.runtime / "GProCopilotAgent.apk").unlink()
        self.assertNotEqual(self.run_validation().returncode, 0)

    def test_rejects_empty_version(self):
        (self.runtime / "agent_version.txt").write_text("")
        self.assertNotEqual(self.run_validation().returncode, 0)

    def test_rejects_debug_package_in_release(self):
        self.env["BADGING"] = "package: name='com.silencelee.agent.debug' versionCode='11'"
        self.assertNotEqual(self.run_validation().returncode, 0)

    def test_rejects_wrong_version(self):
        self.env["BADGING"] = "package: name='com.silencelee.agent' versionCode='8'"
        self.assertNotEqual(self.run_validation().returncode, 0)

    def test_rejects_version_pair_older_than_source(self):
        # APK 与 sidecar 同为旧版 10 也不能通过 v11 源码的一致性校验。
        self.env["BADGING"] = "package: name='com.silencelee.agent' versionCode='10' versionName='1.8'"
        (self.runtime / "agent_version.txt").write_text("10\n")
        self.assertNotEqual(self.run_validation().returncode, 0)

    def test_rejects_wrong_certificate(self):
        self.env["CERT"] = "b" * 64
        self.assertNotEqual(self.run_validation().returncode, 0)

    def test_rejects_wrong_certificate_name(self):
        self.env["DN"] = "CN=Android Debug"
        self.assertNotEqual(self.run_validation().returncode, 0)

    def test_rejects_invalid_signature(self):
        self.env["SIGNATURE_VALID"] = "no"
        self.assertNotEqual(self.run_validation().returncode, 0)

    def test_fetch_copies_sdk_adb_without_network(self):
        platform_tools = self.sdk / "platform-tools"
        platform_tools.mkdir()
        adb = platform_tools / "adb"
        adb.write_bytes(b"installed platform-tools fixture")
        adb.chmod(0o755)
        (platform_tools / "NOTICE.txt").write_text("license fixture\n")
        bin_dir = self.root / "bin"
        bin_dir.mkdir()
        curl = bin_dir / "curl"
        curl.write_text('#!/bin/bash\nexit 97\n')
        curl.chmod(0o755)
        env = dict(self.env, PATH=str(bin_dir) + ":" + self.env["PATH"])
        result = subprocess.run(["bash", str(self.root / "Scripts/fetch_adb.sh")],
                                env=env, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.root / "Resources/runtime/adb").read_bytes(), adb.read_bytes())

    def test_embeds_configuration_specific_apk_and_never_falls_back(self):
        (self.root / "LICENSE").write_text("license fixture\n")
        (self.root / "THIRD_PARTY_NOTICES.md").write_text("notices fixture\n")
        common = self.root / "Resources/runtime"
        common.mkdir()
        (common / "adb").write_bytes(b"adb fixture")
        (common / "adb").chmod(0o755)
        (common / "adb-NOTICE.txt").write_text("license fixture\n")
        debug = self.root / ".build/agent-runtime/debug"
        debug.mkdir(parents=True)
        (debug / "GProCopilotAgent.apk").write_bytes(b"debug fixture")
        (debug / "agent_version.txt").write_text("11\n")
        for config, expected in (("Release", b"controlled APK input"), ("Debug", b"debug fixture")):
            env = dict(self.env)
            if config == "Debug":
                env["BADGING"] = "package: name='com.silencelee.agent.debug' versionCode='11'"
            dest = self.root / "bundles" / config / "runtime"
            result = subprocess.run(["bash", str(self.root / "Scripts/embed_runtime.sh"), config, str(dest)],
                                    env=env, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual((dest / "GProCopilotAgent.apk").read_bytes(), expected)
            self.assertTrue(os.access(dest / "adb", os.X_OK))
            self.assertEqual((dest.parent / "LICENSE").read_text(), "license fixture\n")
            self.assertEqual((dest.parent / "THIRD_PARTY_NOTICES.md").read_text(), "notices fixture\n")
        (self.runtime / "GProCopilotAgent.apk").unlink()
        result = subprocess.run(["bash", str(self.root / "Scripts/embed_runtime.sh"),
                                 "Release", str(self.root / "missing-bundle")],
                                env=self.env, capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((self.root / "missing-bundle").exists())

    def test_debug_accepts_its_own_identity_not_release(self):
        self.assertNotEqual(self.run_validation("debug").returncode, 0)
        self.env["BADGING"] = "package: name='com.silencelee.agent.debug' versionCode='11'"
        self.env["DN"] = "CN=Android Debug"
        self.assertEqual(self.run_validation("debug").returncode, 0)

    def run_prepare(self, credentials=True, extra_env=None, args=()):
        env = {k: v for k, v in self.env.items() if k not in AGENT_SECRETS}
        env["GPRO_AGENT_SIGNING_DIR"] = str(self.root / "signing")
        env["GPRO_RELEASE_RUNTIME_DIR"] = str(self.root / "ci-runtime")
        if credentials:
            env.update({
                "AGENT_KEYSTORE_P12_BASE64": base64.b64encode(b"controlled p12").decode(),
                "AGENT_KEYSTORE_PASSWORD": "fixture-password",
                "AGENT_KEY_ALIAS": "fixture-alias",
                "AGENT_TEST_PASSWORD": "fixture-password",
            })
        if extra_env:
            env.update(extra_env)
        return subprocess.run(["bash", str(self.root / "Scripts/prepare_agent_release.sh"), *args],
                              env=env, capture_output=True, text=True)

    def test_prepare_builds_signed_release_from_source_with_all_credentials(self):
        result = self.run_prepare()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip(), str(self.root / "ci-runtime"))
        self.assertEqual((self.root / "ci-runtime/GProCopilotAgent.apk").read_bytes(),
                         b"controlled APK input")
        self.assertEqual((self.root / "ci-runtime/agent_version.txt").read_text().strip(), "11")
        self.assertFalse((self.root / "signing").exists())
        self.assertNotIn("fixture-password", result.stdout + result.stderr)
        self.assertEqual((self.root / "ci-runtime/build-alias.txt").read_text().strip(),
                         "fixture-alias")
        self.assertIn("--variant release",
                      (self.root / "ci-runtime/build-args.txt").read_text())

    def test_prepare_falls_back_to_presigned_apk_without_credentials(self):
        result = self.run_prepare(credentials=False)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip(), str(self.runtime))
        self.assertFalse((self.root / "ci-runtime").exists())
        self.assertFalse((self.root / "signing").exists())

    def test_prepare_rejects_partial_credentials(self):
        result = self.run_prepare(extra_env={"AGENT_KEY_ALIAS": ""})
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("incomplete", result.stderr)
        self.assertFalse((self.root / "signing").exists())
        self.assertFalse((self.root / "ci-runtime").exists())

    def test_prepare_requires_credentials_when_requested(self):
        result = self.run_prepare(credentials=False, args=("--require-credentials",))
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("required", result.stderr)

    def test_prepare_fails_without_credentials_and_fallback_apk(self):
        (self.runtime / "GProCopilotAgent.apk").unlink()
        result = self.run_prepare(credentials=False)
        self.assertNotEqual(result.returncode, 0)

    def test_prepare_cleans_signing_material_when_build_fails(self):
        result = self.run_prepare(extra_env={"FAKE_BUILD_FAIL": "1"})
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((self.root / "signing").exists())

    def test_prepare_rejects_runtime_inside_signing_directory(self):
        result = self.run_prepare(extra_env={
            "GPRO_RELEASE_RUNTIME_DIR": str(self.root / "signing/runtime"),
        })
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((self.root / "signing").exists())

    def test_build_agent_release_uses_explicit_runtime_directory(self):
        env = dict(self.env, GPRO_RELEASE_RUNTIME_DIR=str(self.runtime))
        result = subprocess.run(["bash", str(self.root / "Scripts/build_agent.sh"), "release"],
                                env=env, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        empty = self.root / "empty-runtime"
        empty.mkdir()
        env["GPRO_RELEASE_RUNTIME_DIR"] = str(empty)
        result = subprocess.run(["bash", str(self.root / "Scripts/build_agent.sh"), "release"],
                                env=env, capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)


if __name__ == "__main__":
    unittest.main()

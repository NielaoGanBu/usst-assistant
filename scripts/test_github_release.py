"""Synthetic fixtures only; never hit GitHub, invoke Gradle or load credentials."""
import hashlib
import json
import os
from pathlib import Path
import secrets
import subprocess
import tempfile
import unittest
import zipfile
from unittest.mock import patch

import github_release as release

SHA = "a" * 40
OLD = {"versionCode": 202, "versionName": "2.0.2"}
META = dict(GITHUB_EVENT_NAME="workflow_dispatch", GITHUB_REPOSITORY=release.REPO,
            GITHUB_REF="refs/heads/main", GITHUB_SHA=SHA, SIGN_ONLY="false")


class ProtectedArtifactTest(unittest.TestCase):
    def test_only_matching_sign_only_apk_can_produce_ciphertext(self):
        # Synthetic bytes and one-time passphrase. Neither Android nor GPG keys are needed.
        script = Path(__file__).resolve().with_name("protect_signed_apk.sh")
        bash = Path(os.environ.get("ProgramFiles", "C:/Program Files")) / "Git/bin/bash.exe" if os.name == "nt" else "bash"
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            work = root / "runner temp"
            work.mkdir()
            apk = root / "app/build/outputs/apk/release/app-release.apk"
            apk.parent.mkdir(parents=True)
            apk.write_bytes(b"test fixture, no real application data" * 100)
            encrypted = work / "app-release.apk.gpg"
            phrase = secrets.token_hex(32)
            env = dict(RUNNER_TEMP=work.as_posix(), SIGN_ONLY="true", SIGN_ONLY_PASSPHRASE=phrase,
                       SIGNED_SHA256=release.sha256(apk))

            def run(**overrides):
                proc = subprocess.run([bash, "--noprofile", "--norc", script.as_posix()], cwd=root,
                                      capture_output=True, env=os.environ | env | overrides)
                self.assertNotIn(phrase.encode(), proc.stdout + proc.stderr)
                return proc

            for bad in (dict(SIGN_ONLY="false"), dict(SIGN_ONLY=""), dict(SIGN_ONLY_PASSPHRASE=""),
                        dict(SIGN_ONLY_PASSPHRASE="abc"), dict(SIGNED_SHA256="0" * 64)):
                self.assertNotEqual(0, run(**bad).returncode)
                self.assertEqual([], list(work.iterdir()))
            result = run()
            self.assertEqual(0, result.returncode, result.stderr)
            self.assertEqual([encrypted], list(work.iterdir()))
            self.assertNotIn(apk.read_bytes()[:32], encrypted.read_bytes())
            self.assertNotEqual(0, run().returncode)  # never overwrite an existing artifact


class GitHubReleaseTest(unittest.TestCase):
    def setUp(self):
        mock = patch.object(release, "gh")
        self.gh = mock.start()
        self.addCleanup(mock.stop)
        # The historical public-release fixtures start just after 2.0.2 / 202.
        reservation = patch.object(release, "SIGN_ONLY_PREVIEW", "2.0.2-preview.202")
        reservation.start()
        self.addCleanup(reservation.stop)
        environment = patch.dict(os.environ, META, clear=True)
        environment.start()
        self.addCleanup(environment.stop)

    def test_private_preview_reservation_and_explicit_public_opt_in(self):
        with patch.object(release, "SIGN_ONLY_PREVIEW", "3.2.3-preview.330"):
            for phase in ("check", "stage"):
                release.check_mode("true", phase, "3.2.3-preview.330", 330)
            for name in ("3.2.3", "3.2.3-preview.331"):
                for phase in ("check", "stage", "publish"):
                    release.check_mode("false", phase, name, 331)
            for mode, phase, name, code in (
                ("true", "publish", "3.2.3-preview.330", 330),
                ("true", "stage", "3.2.3", 330),
                ("true", "check", "3.2.3-preview.331", 331),
                ("false", "stage", "3.2.3-preview.330", 330),
                ("false", "check", "3.2.3", 330),
                ("false", "publish", "3.2.2", 331),
            ):
                with self.subTest(mode=mode, phase=phase, name=name), self.assertRaises(ValueError):
                    release.check_mode(mode, phase, name, code)
            for mode in (None, "", "False", "0", "null", "true"):
                if mode is None:
                    os.environ.pop("SIGN_ONLY", None)
                else:
                    os.environ["SIGN_ONLY"] = mode
                with self.assertRaises(ValueError):
                    release.check_mode(mode, "publish", "3.2.3", 331)
                with self.assertRaises(ValueError):
                    release.publish(SHA, "3.2.3", 331, "notes", [])
            os.environ["SIGN_ONLY"] = "false"
            with self.assertRaises(ValueError):
                release.publish(SHA, "3.2.3", 330, "notes", [])
        self.gh.assert_not_called()

    def test_sign_only_stages_verified_digest_without_tag_release_or_download_manifest(self):
        name = "3.2.3-preview.330"
        prior = {"versionName": "3.2.2", "versionCode": 329}
        relay = "f" * 64
        with tempfile.TemporaryDirectory() as tmp:
            apk = Path(tmp) / "app-release.apk"
            output = Path(tmp) / "outputs"
            with zipfile.ZipFile(apk, "w") as archive:
                archive.writestr("classes.dex", relay)
            os.environ.update(SIGN_ONLY="true", CONFIRM_VERSION=name, CHANGELOG="Testing",
                              ANDROID_HOME=tmp, USST_RELAY_DIGEST=relay, GITHUB_OUTPUT=str(output))
            self.gh.side_effect = [SHA, "v3.2.2", "v3.2.2", "", json.dumps(prior)]
            with patch.object(release, "SIGN_ONLY_PREVIEW", name), \
                    patch.object(release.sys, "argv", ["release", "stage", "--apk", str(apk)]), \
                    patch.object(subprocess, "check_output", return_value=SHA), \
                    patch.object(Path, "read_text", return_value='versionName = "3.2.3"\nversionCode = 330'), \
                    patch.object(release, "verify") as verify, patch.object(release, "publish") as publish:
                release.main()
            publish.assert_not_called()
            verify.assert_called_once()
            self.assertEqual(prior, verify.call_args.args[3])
            self.assertEqual(f"apk_sha={release.sha256(apk)}\n", output.read_text(encoding="ascii"))
            self.assertEqual({apk, output}, set(Path(tmp).iterdir()))
            self.assertEqual(5, self.gh.call_count)
            for call in self.gh.call_args_list:
                self.assertNotIn("--method", call.args)
                self.assertNotIn("--input", call.args)

    def test_only_dispatched_main_at_exact_sha(self):
        self.gh.return_value = SHA + "\n"
        self.assertEqual(SHA, release.check_ref(META, SHA))
        for change in ({"GITHUB_EVENT_NAME": "pull_request"}, {"GITHUB_EVENT_NAME": "push"},
                       {"GITHUB_REF": "refs/tags/main"}, {"GITHUB_REPOSITORY": "other/fork"}):
            with self.assertRaises(ValueError):
                release.check_ref(META | change, SHA)
        with self.assertRaises(ValueError):
            release.check_ref(META, "b" * 40)
        self.gh.return_value = "b" * 40
        with self.assertRaises(ValueError):
            release.check_ref(META, SHA)

    def test_exact_new_version_literals_required(self):
        build = '    versionName = "2.0.3"\n    versionCode = 203\n'
        self.assertEqual(203, release.source_version(build, "2.0.3"))
        for source, name in ((build, "2.0.4"), (build * 2, "2.0.3"),
                             (build.replace("203", "202"), "2.0.3"),
                             (build.replace("2.0.3", "2.0.2"), "2.0.2")):
            with self.assertRaises(ValueError):
                release.source_version(source, name)
        for invalid in ("v2.0.3", "2.0.03", "2.0.3; echo bad", "../test", ""):
            with self.assertRaises(ValueError):
                release.semver(invalid)

    def test_preview_name_must_be_exactly_derived_from_the_reviewed_literals(self):
        build = 'versionName = "3.2.3"\nversionCode = 330\n'
        self.assertEqual(330, release.source_version(build, "3.2.3-preview.330"))
        for candidate in ("3.2.2-preview.330", "3.2.3-preview.331", "3.2.3-beta.330", "v3.2.3-preview.330",
                          "3.2.3-preview.0330", "3.2.3-preview.330/other", "3.2.3-preview.330; echo bad"):
            with self.subTest(candidate=candidate), self.assertRaises(ValueError):
                release.source_version(build, candidate)
        with self.assertRaises(ValueError):
            release.source_version(build.replace("330", "2100000000"), "3.2.3-preview.2100000000")

    def test_stable_and_previews_share_the_highest_tag_or_draft_code(self):
        for name, code, allowed in [
            ("2.0.3-preview.204", 204, True), ("2.0.3", 204, True), ("2.0.4", 207, True),
            ("2.0.3-preview.203", 203, False), ("2.0.3", 203, False), ("2.0.4", 203, False),
        ]:
            for tag, drafts in [("v2.0.3-preview.203", ""), ("", json.dumps([77, "v2.0.3-preview.203"]))]:
                with self.subTest(name=name, code=code, tag=tag):
                    self.gh.side_effect = ["v2.0.2", tag + "\nv3.0.0-beta.5", drafts, json.dumps(OLD)]
                    if allowed:
                        self.assertEqual(OLD, release.previous_release(name, code))
                    else:
                        with self.assertRaises(ValueError):
                            release.previous_release(name, code)
        self.gh.side_effect = ["v2.0.2", "v2.0.4-preview.203", ""]
        with self.assertRaises(ValueError):
            release.previous_release("2.0.3", 204)

    def test_previous_is_the_github_manifest_not_a_stale_checkout(self):
        self.gh.side_effect = ["v2.0.2", "v2.0.1\nv2.0.2", json.dumps([5, "v2.0.2"]), json.dumps(OLD)]
        self.assertEqual(OLD, release.previous_release("2.0.3", 203))
        for call in self.gh.call_args_list[1:3]:
            self.assertIn("--paginate", call.args)

    def test_duplicate_draft_tag_stale_latest_and_reused_code_stop(self):
        for tags, releases, data in (
            ("v2.0.3", "", OLD), ("", json.dumps([7, "v2.0.3"]), OLD), ("v2.0.10", "", OLD),
            ("", "", OLD | {"versionName": "2.0.1"}), ("", "", OLD | {"versionCode": 203}),
            ("", "", OLD | {"versionCode": True}),
        ):
            self.gh.side_effect = ["v2.0.2", tags, releases, json.dumps(data)]
            with self.assertRaises(ValueError):
                release.previous_release("2.0.3", 203)

    def test_stage_exact_assets_and_verify_before_publishing(self):
        with tempfile.TemporaryDirectory() as tmp:
            dest = Path(tmp)
            apk = dest / "sample.bin"
            apk.write_bytes(b"fixture")
            notes = "line 1\n$(this is data, never shell)"
            with patch.object(release, "verify") as verify:
                files = release.prepare(apk, dest, "2.0.3", 203, notes, OLD, Path("mock-tools"))
            verify.assert_called_once()
            self.assertEqual(["TronClass-Lite-2.0.3.apk", "latest.json", "SHA256SUMS"], [p.name for p in files])
            meta = json.loads(files[1].read_text(encoding="utf-8"))
            self.assertEqual(verify.call_args.args[0], meta)
            self.assertEqual("https://github.com/NielaoGanBu/usst-assistant/releases/download/"
                             "v2.0.3/TronClass-Lite-2.0.3.apk", meta["downloadUrl"])
            self.assertEqual(notes, meta["changelog"])
            self.assertEqual(hashlib.sha256(b"fixture").hexdigest(), meta["sha256"])
            sums = files[2].read_text(encoding="ascii")
            for p in files[:2]:
                self.assertIn(f"{release.sha256(p)}  {p.name}\n", sums)
            self.gh.assert_not_called()

    def test_preview_never_stages_a_latest_manifest_or_an_independent_apk(self):
        with tempfile.TemporaryDirectory() as tmp:
            dest = Path(tmp)
            apk = dest / "sample.bin"
            apk.write_bytes(b"fixture")
            with patch.object(release, "verify") as verify:
                files = release.prepare(apk, dest, "2.0.3-preview.203", 203, "notes", OLD, Path("mock-tools"))
            self.assertEqual(["TronClass-Lite-2.0.3-preview.203.apk", "preview.json", "SHA256SUMS"],
                             [p.name for p in files])
            self.assertFalse((dest / "latest.json").exists())
            data = json.loads(files[1].read_text(encoding="utf-8"))
            self.assertEqual(data, verify.call_args.args[0])
            self.assertEqual("top.nyqking.tronclasslite", data["applicationId"])
            self.assertIs(data["prerelease"], True)
            self.assertIs(data["force"], False)
            self.assertEqual(f"https://github.com/{release.REPO}/releases/download/v2.0.3-preview.203/{files[0].name}",
                             data["downloadUrl"])
            # Exercise the full offline verifier against synthetic apksigner/aapt output.
            signer = ("Verified using v2 scheme (APK Signature Scheme v2): true\n"
                      "Verified using v3 scheme (APK Signature Scheme v3): true\n"
                      "Signer #1 certificate SHA-256 digest: "
                      "04a5c995c16be76caa92ee14f7646107d98a0d902f0fae967212188f294dd390\n")
            package = ("package: name='top.nyqking.tronclasslite' versionCode='203' versionName='2.0.3-preview.203'\n"
                       "native-code: 'arm64-v8a'\n")
            with patch.object(subprocess, "check_output", side_effect=[signer, package]) as run, patch("builtins.print"):
                release.verify(data, dest, Path("mock-tools"), OLD)
            self.assertEqual("utf-8", run.call_args.kwargs["encoding"])
            for bad_signer, bad_package in [(signer, package.replace("lite'", "lite.beta'")),
                                            (signer, package.replace("203'", "204'")),
                                            (signer, package.replace("-preview.203", "")),
                                            (signer.replace("04a5c", "99999"), package),
                                            (signer.replace("v3 scheme", "v1 scheme"), package)]:
                with patch.object(subprocess, "check_output", side_effect=[bad_signer, bad_package]), self.assertRaises(ValueError):
                    release.verify(data, dest, Path("mock-tools"), OLD)
            for change in ({"applicationId": "other"}, {"force": True}, {"prerelease": False}, {"sha256": "0" * 64}):
                with self.assertRaises(ValueError):
                    release.verify(data | change, dest, Path("mock-tools"), OLD)
            self.gh.assert_not_called()

    def publication_fixture(self, preview=False):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        name = "2.0.3-preview.203" if preview else "2.0.3"
        filenames = (f"TronClass-Lite-{name}.apk", "preview.json" if preview else "latest.json", "SHA256SUMS")
        files = [Path(temp.name) / item for item in filenames]
        for item in files:
            item.write_bytes(b"fixture")
        draft = dict(id=17, tag_name="v" + name, target_commitish=SHA, draft=True, prerelease=preview, assets=[])
        full = draft | {"assets": [{"name": p.name, "state": "uploaded", "digest": "sha256:" + release.sha256(p)}
                                   for p in files]}
        published = json.dumps(full | {"draft": False})
        tag = json.dumps({"object": {"type": "commit", "sha": SHA}})
        tags = f"v{name}\nv2.0.2"
        ids = json.dumps([17, "v" + name]) + "\n" + json.dumps([16, "v2.0.2"])
        responses = ["", tag, json.dumps(draft), "", "", "", "v2.0.2", tags, ids, json.dumps(OLD),
                     json.dumps(full), tag, SHA, "", published, tag, tags, ids, published]
        if preview:
            responses[-1] = json.dumps(dict(id=16, tag_name="v2.0.2", prerelease=False, draft=False))
        return files, responses

    def test_preview_remains_prerelease_and_never_replaces_stable_latest(self):
        files, responses = self.publication_fixture(preview=True)
        self.gh.side_effect = responses
        with patch("builtins.print"):
            release.publish(SHA, "2.0.3-preview.203", 203, "notes", files)
        calls = self.gh.call_args_list
        self.assertEqual(len(responses), len(calls))
        for idx in (2, 13):
            self.assertIn("prerelease=true", calls[idx].args)
            self.assertIn("make_latest=false", calls[idx].args)
        self.assertIn("PATCH", calls[13].args)
        self.assertIn(release.API + "/releases/latest", calls[-1].args)
        for idx, bad in [(2, responses[2].replace('"prerelease": true', '"prerelease": false')),
                         (7, responses[7] + "\nv2.0.4-preview.204"),
                         (10, responses[10].replace('"prerelease": true', '"prerelease": false')),
                         (14, responses[14].replace('"prerelease": true', '"prerelease": false')),
                         (18, responses[14])]:
            with self.subTest(idx=idx):
                self.gh.reset_mock()
                edited = responses.copy()
                edited[idx] = bad
                self.gh.side_effect = edited
                with self.assertRaises(ValueError):
                    release.publish(SHA, "2.0.3-preview.203", 203, "notes", files)
                self.assertEqual(int(idx > 13), sum("PATCH" in call.args for call in self.gh.call_args_list))

    def test_draft_verified_before_visibility_and_afterwards(self):
        files, responses = self.publication_fixture()
        self.gh.side_effect = responses
        with patch("builtins.print"):
            release.publish(SHA, "2.0.3", 203, "notes", files)
        calls = self.gh.call_args_list
        self.assertEqual(len(responses), len(calls))
        self.assertIn("sha=" + SHA, calls[0].args)
        self.assertIn("draft=true", calls[2].args)
        for call, path in zip(calls[3:6], files):
            self.assertIn(f"https://uploads.github.com/{release.API}/releases/17/assets?name={path.name}", call.args)
        self.assertIn("PATCH", calls[13].args)
        self.assertIn(release.API + "/releases/17", calls[13].args)
        self.assertIn("draft=false", calls[13].args)
        self.assertIn("make_latest=true", calls[13].args)
        self.assertIn("prerelease=false", calls[13].args)

    def test_prepublication_races_and_asset_errors_never_publish(self):
        files, responses = self.publication_fixture()
        full = json.loads(responses[10])
        bad = full["assets"][0] | {"digest": "sha256:changed"}
        cases = [
            (7, "v2.0.3\nv2.0.4"), (7, "2.0.3"),
            (8, responses[8] + "\n" + json.dumps([18, "v2.0.3"])),
            (8, json.dumps([20, "v2.0.4"])), (9, json.dumps(OLD | {"versionCode": 203})),
            (10, json.dumps(full | {"assets": [bad] + full["assets"][1:]})),
            (10, json.dumps(full | {"assets": full["assets"][:2]})),
            (10, json.dumps(full | {"target_commitish": "b" * 40})),
            (10, json.dumps(full | {"draft": False})),
            (11, responses[11].replace(SHA, "b" * 40)), (12, "b" * 40),
        ]
        for index, value in cases:
            with self.subTest(index=index):
                self.gh.reset_mock()
                modified = responses.copy()
                modified[index] = value
                self.gh.side_effect = modified
                with self.assertRaises(ValueError):
                    release.publish(SHA, "2.0.3", 203, "notes", files)
                self.assertFalse(any("PATCH" in c.args or "DELETE" in c.args for c in self.gh.call_args_list))

    def test_postpublication_drift_reported_without_destructive_rollback(self):
        files, responses = self.publication_fixture()
        for index, value in [
            (14, responses[14].replace("sha256:", "sha256:wrong")),
            (15, responses[15].replace(SHA, "b" * 40)),
            (16, "v2.0.4"), (18, responses[18].replace('"id": 17', '"id": 18')),
        ]:
            self.gh.reset_mock()
            modified = responses.copy()
            modified[index] = value
            self.gh.side_effect = modified
            with self.assertRaises(ValueError):
                release.publish(SHA, "2.0.3", 203, "notes", files)
            self.assertEqual(1, sum("PATCH" in c.args for c in self.gh.call_args_list))
            self.assertFalse(any("DELETE" in c.args for c in self.gh.call_args_list))

    def test_invalid_apk_or_cert_cannot_stage_an_update(self):
        with tempfile.TemporaryDirectory() as tmp:
            dest = Path(tmp)
            apk = dest / "sample.bin"
            apk.write_bytes(b"fixture")
            with patch.object(release, "verify", side_effect=ValueError("wrong signer")):
                with self.assertRaises(ValueError):
                    release.prepare(apk, dest, "2.0.3", 203, "notes", OLD, Path("mock-tools"))
            self.assertFalse((dest / "latest.json").exists())
            self.gh.assert_not_called()

    def test_tag_race_is_not_corrected_by_overwriting(self):
        self.gh.side_effect = subprocess.CalledProcessError(1, "mock tag exists")
        with self.assertRaises(subprocess.CalledProcessError):
            release.publish(SHA, "2.0.3", 203, "notes", [])
        self.assertEqual(1, self.gh.call_count)
        self.gh.side_effect = ["", json.dumps({"object": {"type": "commit", "sha": "b" * 40}})]
        with self.assertRaises(ValueError):
            release.publish(SHA, "2.0.3", 203, "notes", [])
        self.assertEqual(3, self.gh.call_count)

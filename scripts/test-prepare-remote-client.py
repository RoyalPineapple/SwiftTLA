"""Offline pin and source-integrity regressions for the remote client rehearsals."""

import contextlib
import io
import json
from pathlib import Path
import runpy
import shutil
import subprocess
import sys
import tempfile
import unittest


verify = runpy.run_path(str(Path(__file__).with_name("prepare-remote-client.py")))["verify"]
REVISION = "a" * 40
STALE_REVISION = "b" * 40
REMOTE = "https://github.com/RoyalPineapple/SwiftTLA.git"


def swift_tla_pin(**changes):
    return {
        "identity": "swifttla",
        "kind": "remoteSourceControl",
        "location": REMOTE,
        "state": {"revision": REVISION},
        **changes,
    }


class RemoteClientLockfileTests(unittest.TestCase):
    def verify_pins(self, *pins):
        with tempfile.TemporaryDirectory() as directory:
            client = Path(directory)
            (client / "Package.resolved").write_text(
                json.dumps({"version": 2, "pins": pins}), encoding="utf-8"
            )
            output = io.StringIO()
            with contextlib.redirect_stdout(output):
                verify(REVISION, client)
            return output.getvalue()

    def test_exact_remote_revision_is_accepted_with_a_versioned_dependency(self):
        syntax = {
            "identity": "swift-syntax",
            "kind": "remoteSourceControl",
            "location": "https://github.com/swiftlang/swift-syntax",
            "state": {"revision": STALE_REVISION, "version": "602.0.0"},
        }
        output = self.verify_pins(syntax, swift_tla_pin())
        self.assertIn(f"SwiftTLA {REVISION} from {REMOTE}", output)

    def test_stale_revision_is_rejected(self):
        with self.assertRaisesRegex(ValueError, "expected only SwiftTLA revision"):
            self.verify_pins(swift_tla_pin(state={"revision": STALE_REVISION}))

    def test_tag_and_branch_are_rejected_even_at_the_requested_revision(self):
        for field, value in [("version", "0.1.0"), ("branch", "main")]:
            with self.subTest(field=field), self.assertRaisesRegex(ValueError, "expected only SwiftTLA revision"):
                self.verify_pins(swift_tla_pin(state={"revision": REVISION, field: value}))

    def test_local_override_is_rejected_at_the_requested_revision(self):
        local = swift_tla_pin(kind="localSourceControl", location="/tmp/local-swifttla")
        with self.assertRaisesRegex(ValueError, "non-HTTPS Git dependency"):
            self.verify_pins(local)

    def test_other_remote_is_rejected_at_the_requested_revision(self):
        fork = swift_tla_pin(location="https://github.com/example/SwiftTLA.git")
        with self.assertRaisesRegex(ValueError, "exactly one SwiftTLA pin"):
            self.verify_pins(fork)

    def test_duplicate_pins_are_rejected_even_when_both_match(self):
        with self.assertRaisesRegex(ValueError, "exactly one SwiftTLA pin"):
            self.verify_pins(swift_tla_pin(), swift_tla_pin())


class RemoteClientCheckoutTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.client = Path(scratch.name)
        self.checkout = self.client / ".build/checkouts/SwiftTLA"
        self.checkout.mkdir(parents=True)
        self.git("init", "-q")
        self.source = self.checkout / "Package.swift"
        self.source.write_text("// first revision\n", encoding="utf-8")
        self.git("add", "Package.swift")
        self.git("commit", "-qm", "Published package")
        self.revision = self.git("rev-parse", "HEAD")
        self.lockfile = self.client / "Package.resolved"
        self.lockfile.write_text(json.dumps({
            "version": 2, "pins": [swift_tla_pin(state={"revision": self.revision})],
        }), encoding="utf-8")
        self.retained_lockfile = self.client / "Package-before.resolved"
        shutil.copyfile(self.lockfile, self.retained_lockfile)

    def git(self, *args):
        return subprocess.check_output(
            ["git", "-C", str(self.checkout), "-c", "user.name=Client Test", "-c", "user.email=test@example.invalid",
             "-c", "core.hooksPath=/dev/null", "-c", "commit.gpgSign=false", *args],
            text=True,
        ).strip()

    def verify(self, checkout=None):
        with contextlib.redirect_stdout(io.StringIO()):
            verify(self.revision, self.client, checkout=checkout or self.checkout,
                   unchanged_lockfile=self.retained_lockfile)

    def test_exact_remote_revision_check_verifies_the_clean_checkout(self):
        self.verify()

    def test_stale_checkout_is_rejected_even_when_lockfile_matches(self):
        self.source.write_text("// different revision\n", encoding="utf-8")
        self.git("commit", "-qam", "Advance checkout")
        with self.assertRaisesRegex(ValueError, "expected"):
            self.verify()

    def test_local_checkout_edits_are_rejected(self):
        self.source.write_text("// unpublished changes\n", encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "local changes"):
            self.verify()

    def test_nested_directory_cannot_borrow_a_parent_checkout_head(self):
        nested = self.checkout / "nested"
        nested.mkdir()
        with self.assertRaisesRegex(ValueError, "not the root"):
            self.verify(checkout=nested)

    def test_changed_transitive_pin_is_rejected_with_unchanged_swifttla_pin(self):
        contents = json.loads(self.lockfile.read_text(encoding="utf-8"))
        contents["pins"].append({
            "identity": "swift-syntax", "kind": "remoteSourceControl",
            "location": "https://github.com/swiftlang/swift-syntax",
            "state": {"revision": STALE_REVISION, "version": "602.0.0"},
        })
        self.lockfile.write_text(json.dumps(contents), encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "changed since resolution"):
            self.verify()


class DraftSaveIOSPreparationTests(unittest.TestCase):
    def test_copied_ios_app_includes_the_license_from_its_selected_revision(self):
        repo = Path(__file__).resolve().parents[1]
        revision = subprocess.check_output(["git", "-C", str(repo), "rev-parse", "HEAD"], text=True).strip()
        license_bytes = subprocess.check_output(["git", "-C", str(repo), "show", f"{revision}:LICENSE"])
        with tempfile.TemporaryDirectory() as directory:
            client = Path(directory) / "DraftSaveDemo"
            subprocess.run([sys.executable, str(repo / "scripts/prepare-draft-save-ios.py"), revision, str(client)],
                           check=True, capture_output=True, text=True)
            self.assertEqual((client / "LICENSE").read_bytes(), license_bytes)
            self.assertIn(revision, (client / "Project.swift").read_text(encoding="utf-8"))


class DraftSavePilotIntegrityTests(unittest.TestCase):
    app_source = Path("Sources/GeneratedMachineDocumentation/DraftSaveClient.swift")

    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.repo = self.root / "repository"
        self.repo.mkdir()
        self.git("init", "-q")
        self.scripts = self.repo / "scripts"
        self.scripts.mkdir()
        for name in ("prepare-draft-save-pilot.py", "prepare-remote-client.py"):
            shutil.copyfile(Path(__file__).with_name(name), self.scripts / name)

        fixture = self.repo / "Tests/Fixtures/GeneratedMachineDocumentation"
        sources = fixture / "Sources/GeneratedMachineDocumentation"
        tests = fixture / "Tests/GeneratedMachineDocumentationTests"
        sources.mkdir(parents=True)
        tests.mkdir(parents=True)
        for directory, names in (
            (sources, ("DraftSave.swift", "DraftSaveClient.swift")),
            (tests, ("PlainDraftReducer.swift", "PlainDraftReducerTests.swift", "DraftSaveShadowTests.swift")),
        ):
            for name in names:
                (directory / name).write_bytes(f"// first tree: {name}\n".encode())
        self.git("add", ".")
        self.git("commit", "-qm", "Published fixture")
        self.revision = self.git("rev-parse", "HEAD").stdout.strip()

        self.new_artifact = b"// second tree: different Draft Save client\n"
        (fixture / self.app_source).write_bytes(self.new_artifact)
        self.git("commit", "-qam", "Move checkout ahead of published fixture")
        self.stale_revision = self.git("rev-parse", "HEAD").stdout.strip()
        self.packet = self.root / "rehearsal"
        self.client = self.packet / "DraftSavePilot"

    def git(self, *args, directory=None):
        return subprocess.run(
            ["git", "-C", str(directory or self.repo), "-c", "user.name=Client Test", "-c", "user.email=test@example.invalid",
             "-c", "core.hooksPath=/dev/null", "-c", "commit.gpgSign=false", *args],
            check=True, capture_output=True, text=True,
        )

    def pilot(self, *args):
        return subprocess.run(
            [sys.executable, str(self.scripts / "prepare-draft-save-pilot.py"), *map(str, args)],
            capture_output=True, text=True,
        )

    def prepare(self):
        result = self.pilot(self.revision, self.packet)
        self.assertEqual(result.returncode, 0, result.stderr)

    def install(self, track_original=False):
        self.prepare()
        if track_original:
            self.git("init", "-q", directory=self.client)
            self.git("add", "--", "Package.swift", "Sources", "Tests", directory=self.client)
            self.git("commit", "-qm", "Original detached client", directory=self.client)
        shutil.copytree(self.packet / "Pilot", self.client, dirs_exist_ok=True)
        (self.client / "Package.resolved").write_text(json.dumps({
            "version": 2, "pins": [swift_tla_pin(state={"revision": self.revision})],
        }), encoding="utf-8")
        result = self.pilot("--verify-installed", self.revision, self.client)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_installed_manifest_cannot_override_the_verified_lockfile_with_a_path(self):
        self.install()
        manifest_path = self.client / "Package.swift"
        manifest = manifest_path.read_text(encoding="utf-8")
        remote = f'.package(url: "{REMOTE}", revision: "{self.revision}")'
        self.assertEqual(manifest.count(remote), 1)
        manifest_path.write_text(manifest.replace(remote, '.package(path: "../local-SwiftTLA")'), encoding="utf-8")
        result = self.pilot("--verify-installed", self.revision, self.client)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Package.swift does not match the prepared client", result.stderr)

        manifest_path.write_text(manifest, encoding="utf-8")
        mirror_path = self.client / ".swiftpm/configuration/mirrors.json"
        mirror_path.parent.mkdir(parents=True)
        mirror_path.write_text(json.dumps({
            "version": 1, "object": [{"original": REMOTE, "mirror": "file:///tmp/local-SwiftTLA"}],
        }), encoding="utf-8")
        result = self.pilot("--verify-installed", self.revision, self.client)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("unexpected client SwiftPM mirrors configuration", result.stderr)

    def test_matching_pin_does_not_allow_checkout_sources_from_another_revision(self):
        self.install()
        self.assertNotEqual(self.revision, self.stale_revision)
        source = self.client / self.app_source
        self.assertEqual(source.read_bytes(), b"// first tree: DraftSaveClient.swift\n")
        source.write_bytes(self.new_artifact)
        result = self.pilot("--verify-installed", self.revision, self.client)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(f"{self.app_source} does not match the prepared client", result.stderr)

    def test_removed_pilot_must_leave_the_original_manifest_and_no_resolution(self):
        self.install(track_original=True)
        installed = ("Package.swift", "Sources/GeneratedMachineDocumentation",
                     "Tests/PlainDraftReducerTests/DraftSaveShadowTests.swift")
        self.git("add", "--", *installed, directory=self.client)
        self.git("restore", "--source=HEAD", "--staged", "--worktree", "--", *installed, directory=self.client)

        result = self.pilot("--verify-removed", self.revision, self.client)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("pilot file remains after removal: Package.resolved", result.stderr)

        lockfile = self.client / "Package.resolved"
        lockfile.unlink()
        result = self.pilot("--verify-removed", self.revision, self.client)
        self.assertEqual(result.returncode, 0, result.stderr)
        manifest = self.client / "Package.swift"
        original = manifest.read_bytes()
        manifest.write_bytes((self.packet / "Pilot/Package.swift").read_bytes())
        result = self.pilot("--verify-removed", self.revision, self.client)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Package.swift does not match the prepared client", result.stderr)

        manifest.write_bytes(original)
        override = self.client / "Package@swift-6.0.swift"
        override.write_bytes((self.packet / "Pilot/Package.swift").read_bytes())
        result = self.pilot("--verify-removed", self.revision, self.client)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("unexpected version-specific manifest", result.stderr)


if __name__ == "__main__":
    unittest.main()

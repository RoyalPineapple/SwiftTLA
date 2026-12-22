#!/usr/bin/env python3
"""Offline pin and source-integrity regressions for the remote client rehearsal."""

import contextlib
import io
import json
from pathlib import Path
import runpy
import shutil
import subprocess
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


if __name__ == "__main__":
    unittest.main()

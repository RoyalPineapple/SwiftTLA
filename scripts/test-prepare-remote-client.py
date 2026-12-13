"""Offline lockfile regression cases for the remote client rehearsal."""

import contextlib
import io
import json
from pathlib import Path
import runpy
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


if __name__ == "__main__":
    unittest.main()

#!/usr/bin/env python3
"""Challenge the external client's build command with a scripted swift. Runs no build and no checker."""

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

COMMAND = Path(__file__).resolve().parents[3] / "Tests/Fixtures/BuildCheckClient/build.py"

# Records the scratch folder of each build and leaves a product there. SWIFT_EDIT runs during the build.
SWIFT = """#!/bin/sh
if [ "$1" = --version ]; then echo "scripted swift"; exit 0; fi
while [ $# -gt 0 ]; do
    if [ "$1" = --scratch-path ]; then scratch=$2; fi
    shift
done
mkdir -p "$scratch"
echo built >> "$scratch/products"
eval "${SWIFT_EDIT:-:}"
exit "${SWIFT_STATUS:-0}"
"""


class ClientBuildTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        # The command resolves its own path, and a temporary directory on macOS is behind a symlink.
        root = Path(directory.name).resolve()
        self.client, self.checkout, self.tools = root / "client", root / "SwiftTLA", root / "tools"
        self.policy = self.client / "Dependencies/SeatPolicy/Sources/SeatPolicy.swift"
        self.model = self.client / "Sources/TicketBooking/TicketOffice.swift"
        for file in (self.policy, self.model, self.client / "Sources/TicketBookingPlugin/Plugin.swift",
                     self.client / "Package.swift", self.client / "Package.resolved", self.checkout / "Package.swift",
                     self.checkout / "Package.resolved", self.checkout / "Sources/Compiler.swift", self.tools / "swift"):
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_text("original\n", encoding="utf-8")
        (self.tools / "swift").write_text(SWIFT, encoding="utf-8")
        (self.tools / "swift").chmod(0o700)
        shutil.copy2(COMMAND, self.client / "build.py")

    def build(self, during="", status=0):
        environment = {**os.environ, "PATH": f"{self.tools}:{os.environ['PATH']}", "SWIFT_EDIT": during,
                       "SWIFT_STATUS": str(status), "SWIFTTLA_PACKAGE_PATH": str(self.checkout)}
        return subprocess.run([sys.executable, str(self.client / "build.py")], env=environment, stdin=subprocess.DEVNULL,
                              capture_output=True, text=True, check=False)

    def assertBuilt(self, times):
        """The number of builds that share the current build products."""
        products = [file for file in self.client.glob(".*/products") if file.parent.name != ".build"]
        self.assertEqual([file.read_text(encoding="utf-8").count("built") for file in products], [times])

    def assertPasses(self, result):
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_unchanged_macro_inputs_and_a_model_edit_keep_the_build_products(self):
        self.assertPasses(self.build())
        self.model.write_text("edited\n", encoding="utf-8")
        self.assertPasses(self.build())
        self.assertBuilt(2)

    def test_a_changed_macro_input_starts_over(self):
        self.assertPasses(self.build())
        for file in (self.policy, self.client / "Package.swift", self.client / "Package.resolved",
                     self.client / "Sources/TicketBookingPlugin/Plugin.swift", self.checkout / "Sources/Compiler.swift"):
            with self.subTest(file.name):
                file.write_text("edited\n", encoding="utf-8")
                self.assertPasses(self.build())
                self.assertBuilt(1)

    def test_products_of_a_plain_build_are_not_used(self):
        plain = self.client / ".build/products"
        plain.parent.mkdir()
        plain.write_text("built\n", encoding="utf-8")
        self.assertPasses(self.build())
        self.assertBuilt(1)
        self.assertEqual(plain.read_text(encoding="utf-8"), "built\n")

    def test_a_macro_input_edited_during_the_build_fails_and_starts_over(self):
        self.assertPasses(self.build())
        edited = self.build(during=f"echo edited > '{self.policy}'")
        self.assertNotEqual(edited.returncode, 0)
        self.assertRegex(edited.stderr, "error: .*changed during the build")
        self.assertPasses(self.build())
        self.assertBuilt(1)

    def test_an_edit_undone_during_the_build_still_counts(self):
        undone = self.build(during=f"echo edited > '{self.policy}'; echo original > '{self.policy}'")
        self.assertNotEqual(undone.returncode, 0)
        self.assertPasses(self.build())
        self.assertBuilt(1)

    def test_a_failed_build_keeps_its_products_unless_an_input_changed(self):
        self.assertEqual(self.build(status=3).returncode, 3)
        self.assertPasses(self.build())
        self.assertBuilt(2)
        self.assertNotEqual(self.build(during=f"echo edited > '{self.policy}'", status=3).returncode, 0)
        self.assertPasses(self.build())
        self.assertBuilt(1)

    def test_an_interrupted_build_starts_over(self):
        self.assertPasses(self.build())
        # The scripted swift stops the build command, its parent, as an interruption would.
        self.assertNotEqual(self.build(during="kill -TERM $PPID").returncode, 0)
        self.assertPasses(self.build())
        self.assertBuilt(1)

    def test_a_linked_source_directory_is_refused(self):
        elsewhere = self.client.parent / "elsewhere"
        elsewhere.mkdir()
        (elsewhere / "Hidden.swift").write_text("original\n", encoding="utf-8")
        for link in (self.client / "Dependencies/Linked", self.checkout / "Sources/Linked"):
            with self.subTest(link.parent.name):
                link.symlink_to(elsewhere)
                refused = self.build()
                self.assertNotEqual(refused.returncode, 0)
                self.assertRegex(refused.stderr, "error: .*Linked")
                self.assertEqual(list(self.client.glob(".*/products")), [])
                link.unlink()

    def test_a_linked_directory_of_a_dependency_build_is_ignored(self):
        products = self.client / "Dependencies/SeatPolicy/.build"
        (products / "arm64").mkdir(parents=True)
        (products / "debug").symlink_to("arm64")
        self.assertPasses(self.build())


if __name__ == "__main__":
    unittest.main()

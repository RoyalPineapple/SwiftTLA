#!/usr/bin/env python3
"""Exercise validator publication and graph restoration through the hosted CLI."""
import hashlib
import json
import os
from pathlib import Path
import runpy
import shutil
import subprocess
import sys
import tempfile
import unittest


class PairingTests(unittest.TestCase):
    script = Path(__file__).resolve().with_name("validation-provenance.py")

    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()
        self.binary = self.root / "built" / "tlc-validate"
        self.binary.parent.mkdir()
        self.compiler = self.root / "compiler.json"
        api = runpy.run_path(str(self.script))
        compiler = dict(api["host"](), swift="test", release="test", xcode="test")
        compiler["toolchainKey"] = api["toolchain_key"](compiler)
        self.compiler.write_text(json.dumps(compiler))

        def git(*args):
            return subprocess.check_output(["git", "rev-parse", *args], cwd=self.script.parent, text=True).strip()

        self.env = dict(os.environ, GIT_DIR=git("--absolute-git-dir"), SWIFT_TLA_SHA=git("HEAD"),
                        VALIDATOR_INPUTS_KEY="compiled-target-inputs", VALIDATOR_TOOLCHAIN_KEY=compiler["toolchainKey"],
                        GITHUB_RUN_ID="17", GITHUB_RUN_ATTEMPT="2")
        self.selected = {}
        self.left = Path(".build/plugins/Left/Exported")
        self.right = Path(".build/plugins/Right/Exported")
        for target in [self.left, self.right]:
            files = {}
            for name in ["M.tla", "M.cfg", "M.names.json", "M.reach.goal.cfg"]:
                path = self.root / target / "Nested" / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(str(target / name))
                files["Nested/" + name] = self.digest(path)
            self.register(target, files)
        self.names = Path("Nested/M.names.json")

    @staticmethod
    def digest(path):
        return hashlib.sha256(path.read_bytes()).hexdigest()

    def register(self, target, files):
        path = target / "M.checked.json"
        (self.root / path).write_text(json.dumps({"outputs": files}))
        self.selected[str(path)] = self.digest(self.root / path)

    def invoke(self, operation, error=None):
        args = [sys.executable, self.script, operation, self.binary]
        if operation == "seal":
            # This executable names only the target paths and digests it was built against.
            self.binary.write_text("#!/usr/bin/env python3\nimport sys\n"
                                   "assert sys.argv[1:] == ['comparison-inputs']\n"
                                   f"print({json.dumps(self.selected)!r})\n")
            self.binary.chmod(0o755)
            args.append(self.compiler)
        self.paired = self.binary.with_name("comparisons")
        result = subprocess.run(args, cwd=self.root, capture_output=True, text=True,
                                env=dict(self.env, SWIFTTLA_COMPARISON_ROOT=str(self.paired)))
        if error is None:
            self.assertEqual(result.returncode, 0, result.stderr)
        else:
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(error, result.stderr)
            if operation == "seal":
                self.assertFalse(self.paired.exists())
                self.assertFalse(self.binary.with_name("validator-origin.json").exists())

    def test_isolated_download_rejects_stale_extra_missing_or_swapped_siblings(self):
        (self.root / self.left / "Removed.tla").write_bytes(b"stale")
        self.invoke("seal")
        self.assertFalse((self.paired / self.left / "Removed.tla").exists())
        self.invoke("verify")
        shutil.copytree(self.binary.parent, self.root / "download")
        shutil.rmtree(self.binary.parent)
        shutil.rmtree(self.root / ".build")
        self.binary = self.root / "download" / "tlc-validate"
        self.invoke("verify")
        left = self.paired / self.left / self.names
        right = self.paired / self.right / self.names
        original = left.read_bytes()
        left.write_bytes(right.read_bytes())
        self.invoke("verify", "comparison digest differs")
        left.write_bytes(original + b" ")
        self.invoke("verify", "comparison digest differs")
        left.unlink()
        self.invoke("verify", "expected regular comparison file")
        left.write_bytes(original)
        (left.parent / "Removed.cfg").touch()
        self.invoke("verify", "unexpected comparison files")

    def test_changed_selection_or_wrong_successful_build(self):
        self.invoke("seal")
        receipt = self.binary.with_name("validator-origin.json")
        original = json.loads(receipt.read_text())
        for field, failure in [("producerSHA", "revision differs"), ("inputsKey", "inputs differ"),
                               ("comparisonSHA256", "inventory differs"), ("binarySHA256", "validator digest differs")]:
            receipt.write_text(json.dumps({**original, field: "another-build"}))
            self.invoke("verify", failure)
        receipt.write_text(json.dumps(original))
        (self.paired / self.left / "M.checked.json").write_bytes(b"{}")
        self.invoke("verify", "comparison digest differs")

    def test_partial_target_is_never_published(self):
        (self.root / self.right / "Nested/M.reach.goal.cfg").unlink()
        self.invoke("seal", "expected regular comparison file")

    def test_paths_must_remain_inside_each_target(self):
        left = self.root / self.left / self.names
        right = self.root / self.right / self.names
        left.unlink()
        left.symlink_to(right)
        self.invoke("seal", "expected regular comparison file")
        self.register(self.left, {"../../Right/Exported/Nested/M.names.json": self.digest(right)})
        self.invoke("seal", "unsafe comparison path")
        self.selected = {"../M.checked.json": "outside"}
        self.invoke("seal", "unsafe comparison path")


class RestoreGraphTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        root = Path(temporary.name)
        self.oracle = root / "oracle"
        self.generated = root / "generated"
        self.graph = self.oracle / "tlc-graph"
        self.graph.mkdir(parents=True)
        self.generated.mkdir()
        (self.graph / "graph-events.bin.gz").write_bytes(b"first graph")
        for directory in (self.graph, self.generated):
            (directory / "tlc-process.json").write_bytes(b"first receipt")
        self.report = dict(schema="swifttla.generated-tlc-oracle", caseID="clock", graphComplete=True,
                           capture=dict(graphSHA256=hashlib.sha256(b"first graph").hexdigest(),
                                        processSHA256=hashlib.sha256(b"first receipt").hexdigest()))
        self.write_reports()

    def write_reports(self):
        for directory in (self.oracle, self.generated):
            (directory / "oracle.json").write_text(json.dumps(self.report))

    def verify(self, error=None, *, comparison=True):
        command = [sys.executable, Path(__file__).with_name("validation-provenance.py"),
                   "verify-graph", "clock", self.oracle]
        if comparison:
            command.append(self.generated)
        result = subprocess.run(command, capture_output=True, text=True)
        if error is None:
            self.assertEqual(result.returncode, 0, result.stderr)
        else:
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(error, result.stderr)

    def test_missing_graph_with_complete_receipt(self):
        self.verify()
        (self.graph / "graph-events.bin.gz").unlink()
        self.verify("expected regular graph-events.bin.gz")
        self.verify("expected regular graph-events.bin.gz", comparison=False)

    def test_malformed_oracle_receipt(self):
        self.verify()
        (self.oracle / "oracle.json").write_text("{")
        self.verify("JSONDecodeError")
        self.verify("JSONDecodeError", comparison=False)

    def test_graph_substitution(self):
        self.verify()
        self.verify(comparison=False)
        (self.graph / "graph-events.bin.gz").write_bytes(b"second graph")
        self.verify("digest differs for graph-events.bin.gz")
        self.verify("digest differs for graph-events.bin.gz", comparison=False)

    def test_changed_process_in_either_artifact(self):
        (self.generated / "tlc-process.json").write_bytes(b"second receipt")
        self.verify("another TLC process")
        (self.graph / "tlc-process.json").write_bytes(b"second receipt")
        self.verify("digest differs for tlc-process.json")

    def test_identical_manifests_are_insufficient(self):
        del self.report["capture"]
        self.write_reports()
        self.verify("no capture digests")
        self.report["graphComplete"] = False
        self.write_reports()
        self.verify("wrong or incomplete")


if __name__ == "__main__":
    unittest.main()

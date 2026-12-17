#!/usr/bin/env python3
"""Challenge the build supervisor with scripted hosts. Runs no build and no checker."""

import contextlib
import importlib.util
import io
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest
from unittest import mock

SUPERVISOR = Path(__file__).with_name("run-ticket-office-build-check.py")

# Answers with the evidence a completed exact search of the repaired office would return.
HOST = """#!{python}
import json, sys
request = json.load(sys.stdin)
expected = request["expectation"]
output = {{
    "source": "fresh", "severity": "success",
    "receipt": {{
        "schemaVersion": 1, "exactIssues": [], "propertyLocations": {{}}, "startingPopulationDigest": "a" * 64,
        "summary": "Selected checks held",
        "origin": {{"runID": request.get("runID", "unbound"), "toolVersions": request["toolVersions"], "startedAt": 0}},
        "properties": {{request["property"]: {{"expected": expected, "observed": expected}}}},
        "request": {{
            "name": request["property"], "model": "TicketOffice", "scenario": "ticket-office",
            "compilationIdentity": "identity", "properties": {{request["property"]: expected}},
            "configuration": [{{"name": "reserveFirst",
                                "value": {{"version": 1, "tag": "bool", "value": request["reserveFirst"]}}}}],
            "stateComparison": request["comparison"], "maximumStates": request["maximumStates"]}},
        "scope": {{
            "stop": "exhausted", "identity": "fullSnapshot", "comparison": request["comparison"],
            "behavior": "specification", "startingSelection": "configuredCandidates",
            "enumeratesAllInitialStates": True, "startingCandidates": 1, "maximumStates": request["maximumStates"],
            "traversal": {{
                "identity": "fullSnapshot", "comparison": request["comparison"], "initialIdentities": 1,
                "distinctStates": 5, "retainedTransitions": 6, "dependsOnTraversal": False,
                "exclusions": {{"initialStateCandidates": 0, "successorStateCandidates": 0, "actionCandidates": 0,
                                "frozenCandidates": 0}}}}}}}}}}
receipt = output["receipt"]
{change}
print(json.dumps(output))
"""


class SupervisorTests(unittest.TestCase):
    def supervise(self, change="", *flags):
        with tempfile.TemporaryDirectory() as directory:
            host = Path(directory) / "host"
            host.write_text(HOST.format(python=sys.executable, change=change), encoding="utf-8")
            host.chmod(0o700)
            return subprocess.run([sys.executable, str(SUPERVISOR), "--host", str(host), "--tool-version", "swift=test",
                                   "--policy", "strict", *flags], capture_output=True, text=True, check=False)

    def assertRejected(self, change, message):
        result = self.supervise(change)
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertRegex(result.stderr, rf"error: .*{message}")
        self.assertEqual(result.stdout, "")

    def test_accepts_complete_evidence_for_this_invocation(self):
        result = self.supervise()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout)["severity"], "success")

    def test_rejects_fresh_evidence_from_an_earlier_invocation(self):
        self.assertRejected('receipt["origin"]["runID"] = "an earlier run"', "another run")

    def test_rejects_a_bounded_search_reported_as_success(self):
        self.assertRejected('receipt["scope"]["stop"] = "stateLimit"', "disposition")

    def test_rejects_an_undetermined_property_reported_as_success(self):
        self.assertRejected('del receipt["properties"]["oneSeat"]["observed"]', "disposition")

    def test_rejects_a_full_queue_reported_as_success(self):
        self.assertRejected('receipt["scope"]["traversal"]["queueCapacityRejections"] = 1', "lacks exact completion")
        self.assertRejected('receipt["exactIssues"] = ["a full message queue rejected steps"]', "disposition")

    def test_rejects_a_success_whose_traversal_contradicts_it(self):
        for change in ('["exclusions"]["initialStateCandidates"] = 1', '["exclusions"]["successorStateCandidates"] = 1',
                       '["exclusions"]["actionCandidates"] = 1', '["exclusions"]["frozenCandidates"] = 1',
                       '["identity"] = "view"', '["comparison"] = "fingerprint64"', '["initialIdentities"] = 0',
                       '["initialIdentities"] = 2', '["distinctStates"] = 33', '["distinctStates"] = True',
                       '["retainedTransitions"] = -1', '["dependsOnTraversal"] = True', '["viewOmittedSnapshots"] = True',
                       '["fingerprintOmittedSnapshots"] = True'):
            with self.subTest(change):
                self.assertRejected('receipt["scope"]["traversal"]' + change, "lacks exact completion")

    def test_rejects_every_stated_reason_reported_as_success(self):
        for reason in ("the scenario fairness could not be evaluated", "the search excluded candidates", "a reason added later"):
            with self.subTest(reason):
                self.assertRejected(f'receipt["exactIssues"] = ["{reason}"]', "disposition")

    def test_a_full_queue_warns_only_under_the_warn_policy(self):
        issue = ('receipt["exactIssues"] = ["a full message queue rejected steps"]; output["severity"] = "warning"\n'
                 'receipt["scope"]["traversal"]["queueCapacityRejections"] = 1')
        self.assertRejected(issue, "disposition")
        warned = self.supervise(issue, "--policy", "warn")
        self.assertEqual(warned.returncode, 0, warned.stderr)
        self.assertRegex(warned.stderr, "(?m)^warning: .*exact completion evidence is incomplete")

    def test_rejects_a_deadline_it_cannot_enforce(self):
        for seconds in ("0", "-1", "inf", "nan"):
            with self.subTest(seconds):
                result = self.supervise("", f"--timeout={seconds}")
                self.assertEqual(result.returncode, 2, result.stderr)
                self.assertIn("must be positive finite limits", result.stderr)

    def test_rejects_a_missing_requested_property(self):
        self.assertRejected('receipt["properties"] = {}', "incomplete or inconsistent scope")

    def test_rejects_reuse_that_was_not_enabled(self):
        self.assertRejected('output["source"] = "reused"', "unexpected reused")

    def test_rejects_a_host_that_stops_before_reporting(self):
        for ending in ("sys.exit(0)", "import os, signal; os.kill(os.getpid(), signal.SIGTERM)", "sys.exit(3)"):
            with self.subTest(ending):
                self.assertNotEqual(self.supervise(ending).returncode, 0)


class ForcedRunTests(unittest.TestCase):
    """A forced run leaves no earlier success to reuse, however it ends."""

    def supervise(self, *flags, ending="", host=True, stage=True, entry_is_file=True):
        """The status, standard error, the cache's entries afterwards, and whether the host ran."""
        load = importlib.util.spec_from_file_location("supervisor", SUPERVISOR)
        supervisor = importlib.util.module_from_spec(load)
        with mock.patch.object(sys, "dont_write_bytecode", True):
            load.loader.exec_module(supervisor)
        temporary = tempfile.TemporaryDirectory

        def make_directory(*arguments, **options):
            if not stage and options.get("prefix") == ".pending-":
                raise PermissionError("no staging directory")
            return temporary(*arguments, **options)

        with temporary() as directory:
            root = Path(directory)
            program, cache, ran = root / "host", root / "cache", root / "ran"
            if host:
                program.write_text(HOST.format(python=sys.executable, change=f"open({str(ran)!r}, 'w').close()\n{ending}"),
                                   encoding="utf-8")
                program.chmod(0o700)
            cache.mkdir()
            entry = cache / ("a" * 64 + ".json")
            if entry_is_file:
                entry.write_text("an earlier success", encoding="utf-8")
            else:
                entry.mkdir()
            (cache / "notes.json").write_text("not an entry", encoding="utf-8")
            command = [str(SUPERVISOR), "--host", str(program), "--tool-version", "swift=test", "--timeout", "5",
                       "--manifest", str(root / "missing-manifest.json"), "--cache", str(cache), *flags]
            err = io.StringIO()
            with mock.patch.object(sys, "argv", command), mock.patch.object(tempfile, "TemporaryDirectory", make_directory), \
                    contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(err):
                status = supervisor.main()
            self.assertTrue((cache / "notes.json").exists())
            return status, err.getvalue(), entry.exists(), ran.exists()

    def test_an_ordinary_run_keeps_the_earlier_success(self):
        for options in ({}, {"stage": False}):
            with self.subTest(options):
                status, err, kept, ran = self.supervise(**options)
                self.assertEqual((status, kept, ran), (0, True, True), err)

    def test_a_forced_run_that_computes_no_key_leaves_nothing_to_reuse(self):
        # This host succeeds and stages nothing, as when it cannot read an input.
        status, err, kept, ran = self.supervise("--fresh")
        self.assertEqual((status, kept, ran), (0, False, True), err)

    def test_a_forced_run_that_stops_early_leaves_nothing_to_reuse(self):
        for options in ({"host": False}, {"ending": "sys.exit(3)"}, {"ending": "import os, signal; os.kill(os.getpid(), signal.SIGTERM)"}):
            with self.subTest(options):
                status, err, kept, _ = self.supervise("--fresh", **options)
                self.assertNotEqual(status, 0, err)
                self.assertFalse(kept)

    def test_a_forced_run_without_a_staging_directory_fails_and_leaves_nothing_to_reuse(self):
        status, err, kept, ran = self.supervise("--fresh", stage=False)
        self.assertEqual((status, kept, ran), (1, False, False), err)
        self.assertRegex(err, "(?m)^error: .*no staging directory")

    def test_a_forced_run_that_cannot_withdraw_fails_before_the_host_runs(self):
        status, err, kept, ran = self.supervise("--fresh", entry_is_file=False)
        self.assertEqual((status, kept, ran), (1, True, False), err)
        self.assertRegex(err, "(?m)^error: .*withdraw")


VIOLATION = "/model/TicketOffice.swift:31:5: error: oneSeat: oneSeat was violated, expected satisfied."


class DeadlineTests(unittest.TestCase):
    """A host that outlives the deadline, and one whose launch alone takes longer than the deadline."""

    def supervise(self, ending, policy="warn", launch_seconds=0.0):
        specification = importlib.util.spec_from_file_location("supervisor", SUPERVISOR)
        supervisor = importlib.util.module_from_spec(specification)
        with mock.patch.object(sys, "dont_write_bytecode", True):
            specification.loader.exec_module(supervisor)
        launch = subprocess.Popen.__init__

        def slow_launch(process, *arguments, **options):
            launch(process, *arguments, **options)
            time.sleep(launch_seconds)

        out, err = io.StringIO(), io.StringIO()
        with tempfile.TemporaryDirectory() as directory:
            host = Path(directory) / "host"
            host.write_text(f"#!/bin/sh\ncat >/dev/null\n{ending}\n", encoding="utf-8")
            host.chmod(0o700)
            command = [str(SUPERVISOR), "--host", str(host), "--tool-version", "swift=test", "--timeout", "1", "--policy", policy]
            with mock.patch.object(sys, "argv", command), mock.patch.object(subprocess.Popen, "__init__", slow_launch), \
                    contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
                status = supervisor.main()
        return status, out.getvalue(), err.getvalue()

    def test_a_slow_launch_does_not_hide_a_finished_violation(self):
        status, _, err = self.supervise(f"echo '{VIOLATION}' >&2; exit 1", launch_seconds=1.2)
        self.assertEqual(status, 1, err)
        self.assertIn(VIOLATION, err)
        self.assertNotIn("timed out", err)

    def test_a_slow_launch_does_not_hide_a_host_stopped_by_a_signal(self):
        status, _, err = self.supervise("kill -TERM $$", launch_seconds=1.2)
        self.assertEqual(status, 1, err)
        self.assertIn("stopped with signal", err)

    def test_a_late_success_is_a_timeout(self):
        for policy, expected in (("warn", 0), ("strict", 1)):
            with self.subTest(policy):
                status, out, err = self.supervise("exit 0", policy, launch_seconds=1.2)
                self.assertEqual(status, expected, err)
                self.assertEqual(json.loads(out)["outcome"], "timeout")
                self.assertIn("timed out", err)

    def test_a_violation_reported_before_the_deadline_fails_the_build(self):
        status, out, err = self.supervise(f"echo '{VIOLATION}' >&2; exec sleep 30")
        self.assertEqual(status, 1, err)
        self.assertIn(VIOLATION, err)
        self.assertRegex(err, "(?m)^error: .*timed out")
        self.assertEqual(json.loads(out)["outcome"], "timeout")

    def test_a_crash_reported_before_the_deadline_fails_the_build(self):
        for report in ("TicketBooking/TicketOffice.swift:12: Fatal error: Index out of range",
                       "TicketBooking/TicketOffice.swift:12: Fatal error: warning: not a diagnostic", "Fatal error",
                       "Fatal access conflict detected.", "libc++abi: terminating due to uncaught exception",
                       "warning: oneSeat: state limit reached.\nTicketOffice.swift:12: Assertion failed"):
            with self.subTest(report):
                status, out, err = self.supervise(f"printf '%s\\n' '{report}' >&2; exec sleep 30")
                self.assertEqual(status, 1, err)
                self.assertIn(report, err)
                self.assertRegex(err, "(?m)^error: .*timed out")
                self.assertEqual(json.loads(out)["outcome"], "timeout")

    def test_a_timeout_prints_what_the_host_reported(self):
        for report in ("", "warning: oneSeat: state limit reached.", "/a model/TicketOffice.swift:31:5: warning: oneSeat: limited."):
            with self.subTest(report):
                status, _, err = self.supervise(f"printf '%s\\n' '{report}' >&2; exec sleep 30")
                self.assertEqual(status, 0, err)
                self.assertIn(report, err)
                self.assertRegex(err, "(?m)^warning: .*timed out")


class XcodePhaseTests(unittest.TestCase):
    """The shell phase of the TicketOfficeBuildCheck target, run with scripted tools."""

    def arguments(self, **settings):
        """The exit status, the arguments the supervisor received, and standard error."""
        project = SUPERVISOR.parents[1] / "Apps/TicketOffice/Project.swift"
        phase = project.read_text(encoding="utf-8").split('#"""')[1].split('"""#')[0]
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            source = root / "Apps/TicketOffice"
            source.mkdir(parents=True)
            (root / "Tools").mkdir()
            (root / "Tools" / SUPERVISOR.name).write_text("import json, sys\nprint(json.dumps(sys.argv[1:]))\n", encoding="utf-8")
            (root / "host").write_text("host", encoding="utf-8")
            for tool in ("codesign", "xcrun"):
                (root / tool).write_text("#!/bin/sh\necho scripted\n", encoding="utf-8")
                (root / tool).chmod(0o700)
            environment = {
                "PATH": f"{root}:{Path(sys.executable).parent}:/usr/bin:/bin", "SRCROOT": str(source), "TARGET_TEMP_DIR": directory,
                "TARGET_BUILD_DIR": directory, "EXECUTABLE_PATH": "host", "EXECUTABLE_NAME": "host", "XCODE_VERSION_ACTUAL": "1",
                "SDK_VERSION": "1", "TICKET_CHECK_RESERVE_FIRST": "true", "TICKET_CHECK_PROPERTY": "oneSeat",
                "TICKET_CHECK_EXPECT": "satisfied", "TICKET_CHECK_MAXIMUM_STATES": "32", "TICKET_CHECK_TIMEOUT": "15",
                "TICKET_CHECK_COMPARISON": "exact", "TICKET_CHECK_POLICY": "warn", **settings}
            result = subprocess.run(["/bin/sh", "-c", phase.replace("/usr/bin/codesign", "codesign")], env=environment,
                                    stdin=subprocess.DEVNULL, capture_output=True, text=True, check=False)
        lines = result.stdout.splitlines()
        return result.returncode, json.loads(lines[-1]) if result.returncode == 0 else None, result.stderr

    def test_a_forced_check_accepts_the_usual_spellings(self):
        for value in ("YES", "yes", "true", "TRUE", "1"):
            with self.subTest(value):
                status, arguments, err = self.arguments(TICKET_CHECK_FRESH=value)
                self.assertEqual(status, 0, err)
                self.assertIn("--fresh", arguments)
        for value in ("NO", "no", "false", "FALSE", "0", ""):
            with self.subTest(value):
                status, arguments, err = self.arguments(TICKET_CHECK_FRESH=value)
                self.assertEqual(status, 0, err)
                self.assertNotIn("--fresh", arguments)
        self.assertNotIn("--fresh", self.arguments()[1])

    def test_the_reservation_accepts_the_usual_spellings(self):
        for value, expected in (("YES", "true"), ("true", "true"), ("1", "true"), ("NO", "false"), ("false", "false"), ("0", "false")):
            with self.subTest(value):
                _, arguments, err = self.arguments(TICKET_CHECK_RESERVE_FIRST=value)
                self.assertIsNotNone(arguments, err)
                self.assertEqual(arguments[arguments.index("--reserve-first") + 1], expected)

    def test_an_unknown_spelling_fails_the_build(self):
        for name in ("TICKET_CHECK_FRESH", "TICKET_CHECK_RESERVE_FIRST"):
            with self.subTest(name):
                status, _, err = self.arguments(**{name: "maybe"})
                self.assertNotEqual(status, 0)
                self.assertIn(f"error: Invalid {name} setting", err)


if __name__ == "__main__":
    unittest.main()

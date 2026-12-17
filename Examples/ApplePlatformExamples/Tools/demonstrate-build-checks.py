#!/usr/bin/env python3
"""Show an opt-in build check failing, passing, reusing evidence and failing again, in a client outside the checkout.

swiftpm  an external Swift 6 package whose model calls a policy in another package
xcode    the Ticket Office schemes, built from a copy of the committed tree
"""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[3]
EXAMPLE = ROOT / "Examples/ApplePlatformExamples"
TOOLS = ("run-ticket-office-build-check.py", "check-ticket-office-build-client.py")
COPIED_TARGETS = ("TicketOfficeCheckCommand", "TicketOfficeBuildCheck")


def require(condition, message):
    if not condition:
        raise SystemExit(f"demonstration failed: {message}")


def edit(path, old, new):
    text = path.read_text(encoding="utf-8")
    require(text.count(old) == 1, f"{path.name} must contain {old!r} once")
    path.write_text(text.replace(old, new), encoding="utf-8")


def line_of(path, text):
    lines = [number for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1) if text in line]
    require(len(lines) == 1, f"{path.name} must contain {text!r} on one line")
    return lines[0]


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def run(command, **options):
    print("+ " + " ".join(map(str, command)), file=sys.stderr, flush=True)
    return subprocess.run([str(part) for part in command], text=True, check=False, **options)


class Build:
    """One finished build command and the evidence its check printed."""

    def __init__(self, name, process):
        self.name = name
        self.status = process.returncode
        self.log = process.stdout + (process.stderr or "")
        reports = [json.loads(line) for line in process.stdout.splitlines() if line.strip().startswith('{"receipt"')]
        self.require(len(reports) <= 1, "more than one check ran")
        self.source = reports[0]["source"] if reports else None
        self.receipt = reports[0]["receipt"] if reports else None
        print(json.dumps({"step": name, "exit": self.status, "source": self.source,
                          "stop": self.receipt and self.receipt["scope"]["stop"],
                          "runID": self.receipt and self.receipt["origin"]["runID"]}), flush=True)

    def require(self, condition, message):
        if not condition:
            # Compiler command lines can fill the end of the log, so print the diagnostics first.
            lines = self.log.splitlines()
            for number, line in enumerate(lines):
                if re.search(r"\berror: ", line):
                    print("\n".join(text[:600] for text in lines[number:number + 6]), file=sys.stderr)
            print(self.log[-4000:], file=sys.stderr)
        require(condition, f"{self.name}: {message}")

    def ran_no_check(self):
        self.require(self.status == 0 and self.receipt is None, "a disabled check must leave the build alone")

    def failed(self, model, actions):
        line = line_of(model, '@Invariant("oneSeat")')
        self.require(self.status != 0, "the defect must fail the build")
        self.require(re.search(rf"TicketOffice\.swift:{line}:[1-9]\d*: error: .*oneSeat was violated", self.log),
                     f"expected an error at TicketOffice.swift:{line}")
        self.require(self.source == "fresh", "a failure must come from a fresh search")
        witness = self.receipt["counterexample"]
        found = [step["action"] for step in witness["steps"] if step.get("action")]
        self.require(witness["publicSendReplay"] and len(found) == actions, f"unexpected replay: {witness}")
        self.require(" → ".join(found) in self.log, "the diagnostic must print the replay")

    def passed(self, source="fresh"):
        self.require(self.status == 0 and self.source == source, f"expected {source} success")
        self.require(self.receipt["scope"]["stop"] == "exhausted" and not self.receipt["exactIssues"],
                     "success needs complete evidence")
        return self.receipt

    def insufficient(self, strict):
        self.require((self.status != 0) == strict, "only strict mode rejects insufficient evidence")
        severity = "error" if strict else "warning"
        self.require(re.search(rf"{severity}: .*reached its state limit", self.log), f"expected a state limit {severity}")


def prepare_client(work):
    client = work / "client"
    shutil.copytree(ROOT / "Tests/Fixtures/BuildCheckClient", client,
                    ignore=shutil.ignore_patterns(".build", ".check-*", ".expansion-inputs"))
    for target in COPIED_TARGETS:
        shutil.copytree(EXAMPLE / "Sources" / target, client / "Sources" / target)
    (client / "Tools").mkdir()
    for tool in TOOLS:
        shutil.copy2(EXAMPLE / "Tools" / tool, client / "Tools" / tool)
    shutil.copy2(EXAMPLE / "Package.resolved", client / "Package.resolved")
    return client


def swiftpm(work, jobs):
    client = prepare_client(work)
    environment = {**os.environ, "SWIFTTLA_PACKAGE_PATH": str(ROOT)}
    resolved = run(["swift", "package", "--package-path", client, "--scratch-path", client / ".build", "resolve"],
                   env=environment)
    require(resolved.returncode == 0, "the client did not resolve")
    model = client / "Sources/TicketBooking/TicketOffice.swift"
    policy = client / "Dependencies/SeatPolicy/Sources/SeatPolicyLibrary/SeatPolicy.swift"
    guard = "        require(SeatPolicy.mayBegin(reserveFirst, pending.isEmpty))\n"
    authored = model.read_text(encoding="utf-8")

    def build(name, *flags):
        return Build(name, run([sys.executable, client / "build.py", "--jobs", jobs, *flags], env=environment,
                               stdout=subprocess.PIPE, stderr=subprocess.PIPE))

    edit(model, guard, "")
    disabled = build("disabled")
    disabled.ran_no_check()
    hosts = [path for path in (client / ".check-build").rglob("ticket-office-build-check") if path.is_file()]
    disabled.require(not hosts and not (client / ".check-cache").exists(), "a disabled build must not even link the checker")

    build("seeded defect", "--verify").failed(model, actions=4)
    model.write_text(authored, encoding="utf-8")
    repaired = build("repaired", "--verify").passed()
    require(build("unchanged", "--verify").passed(source="reused") == repaired, "reuse must return the original receipt")
    build("state limit, strict", "--verify", "--maximum-states", "1").insufficient(strict=True)
    build("state limit, warn", "--verify", "--maximum-states", "1", "--policy", "warn").insufficient(strict=False)

    edit(model, "booked: Set<Int> = []", "booked: Set<Int> = [1, 2]")
    build("changed initializer", "--verify").failed(model, actions=0)
    model.write_text(authored, encoding="utf-8")
    # The sources are the repaired ones again, but the linker can stamp new object file times into the host. Its bytes are
    # part of the key, so a reused and a fresh result are both valid. Either way the violation must leave no trace.
    restored = build("restored", "--verify")
    again = restored.passed(source="reused" if restored.source == "reused" else "fresh")
    if restored.source == "reused":
        restored.require(again == repaired, "reuse must return the repaired receipt")
    else:
        restored.require({**again, "origin": None} == {**repaired, "origin": None}, "the same sources gave other evidence")

    flags = ["--configuration", "debug", "-Xswiftc", "-warnings-as-errors"]
    binaries = run(["swift", "build", "--package-path", client, "--scratch-path", client / ".check-build",
                    "--disable-automatic-resolution", *flags, "--show-bin-path"], env=environment, stdout=subprocess.PIPE)
    require(binaries.returncode == 0, "the client has no products")
    binaries = Path(binaries.stdout.strip())
    harness = run([sys.executable, client / "Tools" / TOOLS[1], "--host", binaries / "ticket-office-build-check",
                   "--tool-version", "swift=demonstration", "--manifest", client / ".check-inputs.json"])
    require(harness.returncode == 0, "the interruption, corruption and invalidation controls failed")

    build("Swift 6 surface", "--product", "swift6-surface").ran_no_check()
    for product in ("ticket-office-client", "swift6-surface"):
        require(run([binaries / product]).returncode == 0, f"{product} failed")

    require(build("warm before the transitive defect", "--verify").passed(source="reused"), "the cache must be warm")
    before = digest(model)
    edit(policy, "!reserveFirst || nobodyIsPaying", "reserveFirst || nobodyIsPaying")
    build("transitive defect", "--verify").failed(model, actions=4)
    require(digest(model) == before, "the transitive step must not touch the model")


def xcode(work):
    checkout = work / "checkout"
    checkout.mkdir()
    archive = subprocess.run(["git", "-C", str(ROOT), "archive", "HEAD"], check=True, capture_output=True).stdout
    subprocess.run(["tar", "-x", "-C", str(checkout)], input=archive, check=True)
    package = checkout / "Examples/ApplePlatformExamples"
    project = package / "Apps/TicketOffice"
    model = package / "Sources/TicketBooking/TicketOffice.swift"
    authored = model.read_text(encoding="utf-8")
    guard = "        require(!reserveFirst || pending.isEmpty)\n"
    # The copied tree carries the repository's own pinned Tuist version.
    environment = {**os.environ, "MISE_TRUSTED_CONFIG_PATHS": str(checkout)}
    require(run(["tuist", "generate", "--no-open"], cwd=project, env=environment).returncode == 0, "Tuist did not generate")
    products = work / "DerivedData/Build/Products/Debug"
    manifest = work / "inputs.json"

    def build(name, scheme, *settings):
        roots = [checkout / "Package.swift", checkout / "Package.resolved", checkout / "Sources", project / "Project.swift",
                 package / "Package.swift", package / "Package.resolved", package / "Sources"]
        files = {str(file.relative_to(checkout)): str(file)
                 for root in roots for file in ([root] if root.is_file() else sorted(root.rglob("*"))) if file.is_file()}
        # A forced run must meet the entry it withdraws, so the request to force it is not part of the key.
        flags = ["Debug", *(setting for setting in settings if not setting.startswith("TICKET_CHECK_FRESH="))]
        manifest.write_text(json.dumps({"target": f"macOS {scheme}", "compilerFlags": flags,
                                        "files": files, "environmentKeys": []}), encoding="utf-8")
        return Build(name, run([
            "xcodebuild", "build", "-project", "TicketOffice.xcodeproj", "-scheme", scheme, "-destination", "platform=macOS",
            "-skipMacroValidation", "-jobs", "1", "-derivedDataPath", work / "DerivedData",
            "SWIFT_TREAT_WARNINGS_AS_ERRORS=YES", "SWIFT_SUPPRESS_WARNINGS=NO", *settings
        ], cwd=project, env=environment, stdout=subprocess.PIPE, stderr=subprocess.STDOUT))

    def check(name, *settings):
        return build(name, "TicketOfficeBuildCheck", "TICKET_CHECK_POLICY=strict", f"TICKET_CHECK_MANIFEST={manifest}",
                     f"TICKET_CHECK_CACHE={work / 'cache'}", *settings)

    edit(model, guard, "")
    disabled = build("disabled", "TicketOffice")
    disabled.ran_no_check()
    disabled.require(not (products / "TicketOfficeBuildCheck").exists(), "the app scheme must not link the checker")
    check("seeded defect").failed(model, actions=4)
    model.write_text(authored, encoding="utf-8")
    check("repaired").passed()
    # Xcode signs the product after the check, so the second build can be the first to see its final bytes.
    unchanged = check("unchanged")
    if unchanged.source == "fresh":
        unchanged.passed()
        unchanged = check("unchanged again")
    unchanged.passed(source="reused")
    check("forced", "TICKET_CHECK_FRESH=true").passed()
    misspelled = check("misspelled force", "TICKET_CHECK_FRESH=maybe")
    misspelled.require(misspelled.status != 0 and misspelled.receipt is None and "Invalid TICKET_CHECK_FRESH" in misspelled.log,
                       "an unknown setting must fail the build")
    check("state limit, strict", "TICKET_CHECK_MAXIMUM_STATES=1").insufficient(strict=True)
    # The check target reaches this model through two package products.
    edit(model, guard, "")
    check("transitive defect").failed(model, actions=4)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("route", choices=("swiftpm", "xcode"))
    parser.add_argument("--work", required=True, type=Path, help="new directory outside the checkout")
    parser.add_argument("--jobs", default="1")
    args = parser.parse_args()
    work = args.work.resolve()
    require(ROOT != work and ROOT not in work.parents, "choose a directory outside the checkout")
    work.mkdir(parents=True)
    if args.route == "swiftpm":
        swiftpm(work, args.jobs)
    else:
        xcode(work)
    print(f"{args.route} demonstration passed")


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Qualify all 1,728 Inventory cells on the current commit. Run from a clean checkout."""
import csv
import hashlib
import itertools
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parents[1]
CLIENT = Path("Tests/Fixtures/RenamedHolder")
MATRIX = CLIENT.with_name("InventoryMatrix")
SURFACES = ("direct", "machine", "check", "TLC")
CONTROLS = {"always": ("deliveryEnabled", 2), "twice": ("deliveryEnabled", 2), "misroute": ("exactState", 3)}
VERSIONS = ("clean", *CONTROLS)


def require(ok, message):
    if not ok:
        raise SystemExit(f"Inventory: {message}")


def git(root, *args):
    return subprocess.check_output(["git", "-C", root, *args], text=True).strip()


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def reference(tree):
    # Packet 7 fixtures/expected-only.tsv (delivery) and evidence/tickets/matrix.tsv
    # (expected claim only). Only a deliveryEnabled finding suppresses a legal move.
    source = tree / MATRIX / "expected.tsv"
    require(digest(source) == "347332972a54fa9d456efd16f55c6d640db056813b6e6a0d5b746998478f1ca3",
            "review changed Packet 7 expectations")
    expected = {}
    with source.open() as stream:
        for row in csv.DictReader(stream, delimiter="\t"):
            key = tuple(row[name] for name in ("code", "stock", "capacity", "proposal"))
            for version in VERSIONS:
                claim = row[version]
                delivery = "notReached" if claim == "deliveryEnabled" else row["delivery"]
                require((version, *key) not in expected, f"duplicate expectation {version} {key}")
                expected[(version, *key)] = delivery, claim
    require(set(expected) == set(itertools.product(VERSIONS, "37", "012", "123", "123456")), "incomplete oracle")
    return expected


def stage(tree, packages):
    # The same relative SwiftPM dependency (../../..) resolves to this detached tree
    # for every subject. Only the external FIFO source varies between the four.
    base = tree / CLIENT
    fixture = tree / MATRIX
    files = {path.relative_to(base): path for path in base.rglob("*") if path.is_file()}
    for name in ("ScopedTicketTrials", "TicketRowTests", "PhysicalTicketRows"):
        folder = "Sources/DoorClient" if name == "ScopedTicketTrials" else "Tests/DoorTests"
        key = Path(folder) / (name + ".swift")
        require(key not in files, f"unexpected input collision {key}")
        files[key] = fixture / key.name
    for version in VERSIONS:
        package = base.with_name(f"RenamedHolder-{version}")
        package.mkdir()
        packages[version] = package
        inputs = files.copy()
        if version != "clean":
            inputs[Path("Sources/RelayKit/FIFO.swift")] = fixture / version / "FIFO.swift"
        for path, original in inputs.items():
            dest = package / path
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(original, dest)


def fingerprints(tree, clients):
    return {path.relative_to(tree): digest(path) for client in clients
            for folder in ("Sources", "Tests") for path in (client / folder).rglob("*.swift")}


def check_gate(cache, client, out):
    # Verify both plugin products against every actual input, including the imported
    # library. The plugin's own exporter checks the existing files without rewriting.
    tools = [p for p in cache.glob("**/swifttla-export*")
             if p.name in ("swifttla-export", "swifttla-export-tool")
             and re.fullmatch(r"debug(?:-linux-[a-z0-9_]+)?", p.parent.name.lower()) and p.is_file()]
    require(len(tools) == 1, f"expected one built gate exporter, got {tools}")
    sources = client / "Sources"
    for module in ("RelayKit", "DoorClient"):
        outputs = list((cache / "plugins/outputs" / client.name.lower() / module).rglob("SwiftTLABindings.swift"))
        require(len(outputs) == 1, f"{client.name}/{module} missing or duplicate bindings: {outputs}")
        bindings = outputs[0]
        command = [tools[0], "--replace-target", "--output", bindings.parent / "Exported",
                   "--emit-swift", bindings, "--module", module]
        if module == "DoorClient":
            for path in sorted((sources / "RelayKit").rglob("*.swift")):
                command.extend(["--library-source", "RelayKit", path])
        command.extend(sorted((sources / module).rglob("*.swift")))
        with (out / f"{client.name}-{module}.log").open("w") as log:
            print(digest(tools[0]), digest(bindings), flush=True, file=log)
            subprocess.run([*command, "--check"], cwd=client, stdout=log, stderr=subprocess.STDOUT, check=True)
        shutil.copytree(bindings.parent, out / client.name / module)


def run(tree, out, cwd, name, selector, env):
    print(f"Running {name} ({selector})", flush=True)
    if sys.platform == "darwin":
        cache = Path(git(tree, "rev-parse", "--absolute-git-dir")) / "swifttla-product-cache/.build"
        command = [tree / "scripts/local-validation.sh", "swiftpm-test", selector, "4"]
    else:
        cache = tree / ".build"
        flags = ["--configuration", "debug", "--disable-automatic-resolution",
                 "-Xswiftc", "-assert-config", "-Xswiftc", "Debug", "-Xswiftc", "-warnings-as-errors",
                 "--scratch-path", cache, "-j", "4"]
        # The downstream packages have just one test target. For the root, build
        # the Linux runner once before selecting its product across all subjects.
        command = ["swift", "test", *flags, "--filter", selector]
        if cwd == tree:
            if name == "tlc-" + VERSIONS[0]:
                with (out / "build-tests.log").open("w") as log:
                    subprocess.run(["swift", "build", "--build-tests", *flags], cwd=cwd, env=env,
                                   stdout=log, stderr=subprocess.STDOUT, check=True)
            command += ["--skip-build", "--test-product", "SwiftTLATests"]
    path = out / (name + ".log")
    with path.open("w") as log:
        process = subprocess.run(command, cwd=cwd, env=env, stdout=log, stderr=subprocess.STDOUT)
    (out / (name + ".status")).write_text(f"{process.returncode}\n")
    require(process.returncode == 0, f"{name} exited {process.returncode}, see {path}")
    if cwd != tree:
        check_gate(cache, cwd, out)
    text = path.read_text(errors="replace")
    require(re.search(r"Test run with [1-9]\d* tests? .*passed after", text)
            and "recorded an issue" not in text and "known issue" not in text, f"no clean pass in {path}")
    skipped = re.findall(r"Test (\w+)\([^)]*\) skipped", text)
    # This one test is meaningful only on bad subjects. Require it on all three below.
    require(skipped == (["changedTicketWitness"] if name == "client" else []), f"{name} skipped {skipped}")
    return text


def receipts(text, marker):
    for line in text.splitlines():
        if marker + "\t" in line:
            yield line.split(marker + "\t", 1)[1].split("\t")


def check_client(text, expected):
    completed = re.findall(r"Test (\w+)\([^)]*\)(?: with \d+ test cases)? passed after", text)
    require(len(set(completed)) == len(completed) == 29, f"unfiltered downstream completions: {completed}")
    for test, n in [("addressedDelivery", 72), ("ownerEventWithoutReply", 36), ("configuredDeliveryUsesTheOutbox", 2)]:
        require(f"Test {test}(_:) with {n} test cases passed after" in text, test)
    seen = set()
    for leg, code, stock, cap, amount, ticket, post, result in receipts(text, "R3"):
        proposal = 3 * (int(amount) - 1) + {"None": 1, "1": 2, "2": 3}[ticket]
        key = ("clean", code, stock, cap, str(proposal))
        require(leg in SURFACES[:3] and post == "reached" and result == expected[key][0]
                and (key, leg) not in seen, f"wrong or repeated clean client receipt {key} {leg}")
        seen.add((key, leg))
    require(len(seen) == 324, f"unfiltered downstream rows: {len(seen)}")


def collect(text, version, legs, observed):
    if legs == ("TLC",):
        require("Test isolatedOffers() passed after" in text, f"{version} TLC did not complete")
    else:
        require("Test isolated(_:) with 108 test cases passed after" in text
                and "Test physicalTicketRows() passed after" in text, f"{version} missing client tests")
        if version in CONTROLS:
            claim, steps = CONTROLS[version]
            require("Test changedTicketWitness() passed after" in text and
                    list(receipts(text, "R3Control")) == [[version, "Swift", claim, str(steps)]],
                    f"{version} missing or incorrect violation witness")
    for subject, leg, code, stock, cap, proposal, result, verdict in receipts(text, "R3Row"):
        key = subject, code, stock, cap, proposal
        require(subject == version and leg in legs and (key, leg) not in observed, f"unexpected or duplicate {key} {leg}")
        observed[key, leg] = result, verdict


def qualify(tree, out, packages):
    expected = reference(tree)
    clients = [tree / CLIENT, *packages.values()]
    inputs = fingerprints(tree, clients)
    (out / "inputs.sha256").write_text("".join(f"{h}  {p}\n" for p, h in sorted(inputs.items())))
    env = os.environ.copy()
    for name in ("R3_MATRIX", "R3_CONTROL", "FINITE_GRAPH_PROJECT_ROOT", "SWIFTTLA_UPSTREAM_REFERENCE_CACHE"):
        env.pop(name, None)
    tools = out / "tools"
    subprocess.run([tree / "scripts/setup-finite-graph-tools.sh", "--tool-root", tools, "--skip-inputs"],
                   cwd=tree, env=env, check=True)
    env["FINITE_GRAPH_TOOL_ROOT"] = str(tools)
    env.setdefault("SWIFTTLA_LOCAL_VALIDATION_LOCK_WAIT_SECONDS", "600")
    check_client(run(tree, out, tree / CLIENT, "client", ".*", env), expected)
    observed = {}
    for version, client in packages.items():
        settings = dict(env, R3_MATRIX=version)
        selector = "TicketRowTests|physicalTicketRows"
        if version in CONTROLS:
            settings["R3_CONTROL"] = version
            selector += "|changedTicketWitness"
        collect(run(tree, out, client, version, selector, settings), version, SURFACES[:3], observed)
    for version in VERSIONS:
        log = run(tree, out, tree, "tlc-" + version, "TicketTrialExportTests/isolatedOffers",
                  dict(env, R3_MATRIX=version))
        collect(log, version, ("TLC",), observed)
    require(fingerprints(tree, clients) == inputs and not git(tree, "diff", "--name-only", "HEAD", "--"),
            "subject or product files changed during the run")
    wanted = {(key, leg): answer for key, answer in expected.items() for leg in SURFACES}
    with (out / "four-legs.tsv").open("w") as stream:
        writer = csv.writer(stream, delimiter="\t", lineterminator="\n")
        writer.writerow("version leg code stock capacity proposal observed finding expected expected_finding status".split())
        for (key, leg), answer in wanted.items():
            actual = observed.get((key, leg))
            status = "missing" if actual is None else "matched" if actual == answer else "mismatched"
            writer.writerow([key[0], leg, *key[1:], *(actual or ("", "")), *answer, status])
    require(observed == wanted, f"incomplete or unexpected receipts, see {out}/four-legs.tsv")


def main():
    require(sys.platform in ("darwin", "linux"), "requires macOS or Linux")
    pin = git(ROOT, "rev-parse", "HEAD")
    require(not git(ROOT, "diff", "--name-only", pin, "--"), "commit tracked edits before qualifying HEAD")
    build = ROOT / ".build"
    build.mkdir(exist_ok=True)
    out = Path(tempfile.mkdtemp(prefix=f"inventory-{pin[:12]}-", dir=build)).resolve()
    print(f"Inventory {pin}, evidence at {out}", flush=True)
    (out / "revision.txt").write_text(pin + "\n" + git(ROOT, "rev-parse", "HEAD^{tree}") + "\n")
    tree = out / "SwiftTLA"
    git(ROOT, "worktree", "add", "--quiet", "--detach", tree, pin)
    packages = {}
    try:
        stage(tree, packages)
        qualify(tree, out, packages)
    finally:
        for directory in packages.values():
            shutil.rmtree(directory)
        git(ROOT, "worktree", "remove", tree)
    print("Inventory matched 1,728/1,728 cells across direct Swift, generated machines, #check and pinned TLC.")


if __name__ == "__main__":
    main()

#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
SETUP="$ROOT/scripts/setup-finite-graph-tools.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

expect_failure() {
    local expected="$1"
    shift
    if "$@" >"$TMP/stdout" 2>"$TMP/stderr"; then
        echo "expected command to fail: $*" >&2
        exit 1
    fi
    grep -F "$expected" "$TMP/stderr" >/dev/null
}

mkdir -p "$TMP/project/Examples/Verification/FiniteGraph/fixtures/local" "$TMP/project/Verification" "$TMP/tool-root"
ln -s ../Examples/Verification/FiniteGraph "$TMP/project/Verification/FiniteGraph"
printf '%s\n' '---- MODULE LocalFixture ----' '====' >"$TMP/project/Verification/FiniteGraph/fixtures/local/LocalFixture.tla"
printf '%s\n' 'SPECIFICATION Spec' >"$TMP/project/Verification/FiniteGraph/fixtures/local/LocalFixture.cfg"
printf '%s\n' '---- MODULE LocalImport ----' '====' >"$TMP/project/Verification/FiniteGraph/fixtures/local/LocalImport.tla"
cat >"$TMP/local-fixtures.json" <<JSON
{
  "schema": "FiniteGraphCases",
  "cases": [{
    "id": "local-fixture-small",
    "sourceModel": "local-fixture",
    "module": "local/LocalFixture.tla",
    "configuration": "local/LocalFixture.cfg",
    "imports": ["local/LocalImport.tla"],
    "dependencies": [{
      "importingModule": "LocalFixture",
      "importedModule": "LocalImport"
    }]
  }]
}
JSON
FINITE_GRAPH_PROJECT_ROOT="$TMP/project" "$SETUP" --cases "$TMP/local-fixtures.json" --tool-root "$TMP/tool-root" --stage-inputs-only >/dev/null
cmp "$TMP/project/Verification/FiniteGraph/fixtures/local/LocalFixture.tla" "$TMP/tool-root/inputs/local/LocalFixture.tla"
cmp "$TMP/project/Verification/FiniteGraph/fixtures/local/LocalFixture.cfg" "$TMP/tool-root/inputs/local/LocalFixture.cfg"
cmp "$TMP/project/Verification/FiniteGraph/fixtures/local/LocalImport.tla" "$TMP/tool-root/inputs/local/LocalImport.tla"

python3 - "$TMP/local-fixtures.json" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as source:
    manifest = json.load(source)
manifest["cases"][0]["module"] = "../../outside.tla"
with open(sys.argv[1], "w", encoding="utf-8") as destination:
    json.dump(manifest, destination)
PY
expect_failure "escapes retained fixtures" \
    env FINITE_GRAPH_PROJECT_ROOT="$TMP/project" "$SETUP" --cases "$TMP/local-fixtures.json" --tool-root "$TMP/tool-root" --stage-inputs-only

cp "$ROOT/Verification/FiniteGraph/toolchain.json" "$TMP/invalid-toolchain.json"
python3 - "$TMP/invalid-toolchain.json" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as source:
    toolchain = json.load(source)
toolchain["tlc"]["jar"]["artifactID"] = 0
with open(sys.argv[1], "w", encoding="utf-8") as destination:
    json.dump(toolchain, destination)
PY
expect_failure "invalid value: tlc.jar.artifactID" \
    "$SETUP" --toolchain "$TMP/invalid-toolchain.json" --tool-root "$TMP/invalid-tools"

mkdir -p "$TMP/option-url-tools/downloads" "$TMP/bin"
: >"$TMP/empty-download"
cp "$ROOT/Verification/FiniteGraph/toolchain.json" "$TMP/option-url-toolchain.json"
python3 - "$TMP/option-url-toolchain.json" "$(uname -m)" \
    "$(shasum -a 256 "$TMP/empty-download" | awk '{print $1}')" "$TMP/build.zip" <<'PY'
import hashlib
import json
import platform
import sys
import zipfile

with open(sys.argv[1], encoding="utf-8") as source:
    toolchain = json.load(source)
toolchain["tlc"]["jar"]["sha256"] = sys.argv[3]
with zipfile.ZipFile(sys.argv[4], "w") as archive:
    archive.writestr("tla2tools.jar", b"")
    archive.writestr("source-revision.txt", toolchain["tlc"]["commit"] + "\n")
with open(sys.argv[4], "rb") as archive:
    toolchain["tlc"]["jar"]["archiveSHA256"] = hashlib.sha256(archive.read()).hexdigest()
archive_key = "linuxArchives" if platform.system() == "Linux" else "archives"
architecture = {"aarch64": "arm64", "amd64": "x86_64"}.get(sys.argv[2], sys.argv[2])
java = toolchain["java"][archive_key][architecture]
java["url"] = "-K"
java["sha256"] = sys.argv[3]
with open(sys.argv[1], "w", encoding="utf-8") as destination:
    json.dump(toolchain, destination)
PY
cat >"$TMP/bin/curl" <<'SH'
#!/bin/bash
destination=""
url=""
authorization=""
accept=""
while [ "$#" -gt 0 ]; do
    case "$1" in
        --output) destination="$2"; shift 2 ;;
        --url) url="$2"; shift 2 ;;
        --header)
            case "$2" in
                Authorization:*) authorization="$2" ;;
                Accept:*) accept="$2" ;;
            esac
            shift 2
            ;;
        --proto) shift 2 ;;
        *) shift ;;
    esac
done
case "$url" in
    https://github.com/RoyalPineapple/SwiftTLA/releases/download/*)
        [ "$authorization" = "Authorization: Bearer fixture-token" ] || exit 3
        [ "$accept" = "Accept: application/vnd.github+json" ] || exit 6
        cp "$FIXTURE_TLC_ARCHIVE" "$destination"
        ;;
    -K)
        [ -z "$authorization" ] || exit 4
        echo "token stayed on the TLC request and option-shaped URL remained a URL value" >&2
        exit 2
        ;;
    *) exit 5 ;;
esac
SH
chmod +x "$TMP/bin/curl"
expect_failure "token stayed on the TLC request and option-shaped URL remained a URL value" \
    env PATH="$TMP/bin:$PATH" FINITE_GRAPH_GITHUB_TOKEN=fixture-token FIXTURE_TLC_ARCHIVE="$TMP/build.zip" \
        "$SETUP" --toolchain "$TMP/option-url-toolchain.json" \
        --tool-root "$TMP/option-url-tools"

mkdir -p "$TMP/wrappers/scripts"
cp "$ROOT/scripts/run_temporal_symmetry_conformance.sh" "$TMP/wrappers/scripts"
cat >"$TMP/wrappers/scripts/setup-finite-graph-tools.sh" <<'SH'
#!/bin/bash
[ "$FINITE_GRAPH_GITHUB_TOKEN" = fixture-token ]
SH
cat >"$TMP/bin/swift" <<'SH'
#!/bin/bash
[ -z "${FINITE_GRAPH_GITHUB_TOKEN+x}" ]
SH
chmod +x "$TMP/wrappers/scripts/setup-finite-graph-tools.sh" "$TMP/bin/swift"
env PATH="$TMP/bin:$PATH" FINITE_GRAPH_GITHUB_TOKEN=fixture-token \
    "$TMP/wrappers/scripts/run_temporal_symmetry_conformance.sh" --output "$TMP/temporal-output"

cat >"$TMP/bin/prepared-validator" <<'SH'
#!/bin/bash
set -eu
[ -z "${FINITE_GRAPH_GITHUB_TOKEN+x}" ]
test "$#:$1:$2:$3" = "4:temporal-symmetry:run:--output"
touch "$4"
SH
chmod +x "$TMP/bin/prepared-validator"
env PATH="$TMP/bin:$PATH" FINITE_GRAPH_GITHUB_TOKEN=fixture-token \
    "$TMP/wrappers/scripts/run_temporal_symmetry_conformance.sh" --validator "$TMP/bin/prepared-validator" --output "$TMP/prepared-output"
test -f "$TMP/prepared-output"

echo "finite-graph command checks passed"

#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/../../.." && pwd)"
runner="$root/scripts/local-validation.sh"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/swifttla-lock-test.XXXXXX")"
repo="$tmp/repo"
lock_file=""
unrelated_lock_dir=""
holder_ready_file="$tmp/holder-ready"

# Print each process in the tree rooted at $1: pid, parent, elapsed time, command.
process_tree() {
    ps -axo pid=,ppid=,etime=,command= | awk -v root="$1" '
        { line[$1] = $0; parent[$1] = $2 }
        END {
            tree[root] = 1
            do {
                changed = 0
                for (pid in parent) if ((parent[pid] in tree) && !(pid in tree)) { tree[pid] = 1; changed = 1 }
            } while (changed)
            for (pid in tree) if (pid in line) print line[pid]
        }'
}

# A failed run must not leave its background wrapper jobs running.
cleanup() {
    local job tree_pids=()
    for job in $(jobs -p); do
        tree_pids+=($(process_tree "$job" | awk '{ print $1 }'))
    done
    [[ ${#tree_pids[@]} -eq 0 ]] || kill -TERM "${tree_pids[@]}" 2>/dev/null || true
    rm -rf -- "$tmp"
}
trap cleanup EXIT
# A failed command must say where: the hosted runner shows only the exit status.
err_trap='err_status=$?; echo "assert_lock.sh: line $LINENO: \`$BASH_COMMAND\` failed (status $err_status)" >&2'
trap "$err_trap" ERR
set -E

# Report the failing line and its callers, then stop.
fail() {
    local where="line ${BASH_LINENO[0]}" depth
    for ((depth = 1; depth < ${#BASH_LINENO[@]} - 1; depth++)); do
        where+=" <- line ${BASH_LINENO[depth]}"
    done
    echo "assert_lock.sh: $where: $*" >&2
    exit 1
}

git init -q "$repo"
git -C "$repo" config user.email lock-test@example.invalid
git -C "$repo" config user.name lock-test
printf 'clean\n' > "$repo/source.txt"
git -C "$repo" add source.txt
git -C "$repo" commit -qm fixture
printf 'trailing whitespace \n' > "$repo/source.txt"

# Static checks take a worktree-local lock; hold it to exercise the wait and its diagnostics.
worktree_git_dir="$(git -C "$repo" rev-parse --absolute-git-dir)"
lock_file="$worktree_git_dir/swifttla-static.advisory.lock"
unrelated_lock_dir="$worktree_git_dir/swifttla-static.lock"

run_validation() {
    local started=$SECONDS
    # Expected wrapper failures are checked by the caller, so they do not trip the ERR trap.
    set +e
    trap - ERR
    output="$(cd "${probe_package:-$repo}" && SWIFTTLA_LOCAL_VALIDATION_LOCK_WAIT_SECONDS=1 "$runner" "$@" 2>&1)"
    status=$?
    trap "$err_trap" ERR
    set -e
    elapsed=$((SECONDS - started))
}

assert_wait_timeout() {
    local expected_owner="$1"
    run_validation static
    [[ "$status" -eq 64 ]] || fail "expected timeout exit 64, got $status"
    [[ "$elapsed" -ge 1 && "$elapsed" -le 3 ]] || fail "expected bounded one-second wait, observed ${elapsed}s"
    [[ "$output" == *"timed out after 1s waiting for validation lock"* ]] || fail "missing timeout diagnostic: $output"
    [[ "$output" == *"$expected_owner"* ]] || fail "missing owner diagnostic: $output"
    [[ "$output" != *"trailing whitespace"* ]] || fail "a concurrent validation command started: $output"
}

assert_static_started() {
    run_validation static
    [[ "$status" -eq 2 ]] || fail "expected git diff --check exit 2, got $status: $output"
    [[ "$elapsed" -le 1 ]] || fail "uncontended validation took ${elapsed}s"
    [[ "$output" == *"trailing whitespace"* ]] || fail "validation command did not start: $output"
}

start_lock_holder() {
    : > "$lock_file"
    rm -f -- "$holder_ready_file"
    # Hold until released. The EXIT trap removes the ready file, and a holder
    # whose test is gone lets go, so no fixed lifetime is needed.
    /usr/bin/lockf -s -k -w -t 0 "$lock_file" sh -c '
        touch "$1"
        while [ -e "$1" ] && kill -0 "$2" 2>/dev/null; do
            sleep 0.1
        done
    ' sh "$holder_ready_file" "$$" &
    holder_pid=$!
    for _ in {1..20}; do
        [[ -f "$holder_ready_file" ]] && return
        sleep 0.1
    done
    fail "lock holder did not acquire $lock_file"
}

release_lock_holder() {
    rm -f -- "$holder_ready_file"
    wait "$holder_pid"
}

# Background wrapper jobs prepare for an unbounded time before their command
# starts (port-build hashes sources and asks xcrun for the toolchain). Wait for
# the command's marker or for the job to exit. The wrapper's own lock and
# capacity waits time out after 30s with a message, so the 60s limit only
# catches a hang, and it lists what the job was running.
await_started() {
    local marker="$1" job_pid="$2" log="$3" job="$4" started=$SECONDS job_status=0
    until [[ -s "$marker" ]]; do
        if ! kill -0 "$job_pid" 2>/dev/null && [[ ! -s "$marker" ]]; then
            wait "$job_pid" || job_status=$?
            fail "$job exited with status $job_status before its command started; log: $(<"$log")"
        fi
        if ((SECONDS - started >= 60)); then
            fail "$job did not start its command within 60s; log: $(<"$log"); processes:
$(process_tree "$job_pid")"
        fi
        sleep 0.1
    done
}

start_lock_holder
assert_wait_timeout "lock owner data is unavailable"
release_lock_holder
assert_static_started

start_lock_holder
printf '%s\n' "$holder_pid" > "$lock_file"
assert_wait_timeout "lock owner appears active (pid $holder_pid"
release_lock_holder

start_lock_holder
stale_pid=2147483647
printf '%s\n' "$stale_pid" > "$lock_file"
assert_wait_timeout "lock owner is likely stale (pid $stale_pid"
release_lock_holder

mkdir "$unrelated_lock_dir"
assert_static_started
[[ -d "$unrelated_lock_dir" ]] || fail "validation changed unrelated lock directory"

# Probe routing through the real wrapper without building an Xcode project.
mkdir -p "$tmp/bin"
printf '#!/bin/sh\necho xcode-probe-ran\n' > "$tmp/bin/xcodebuild"
chmod +x "$tmp/bin/xcodebuild"
export PATH="$tmp/bin:$PATH"
# Stubs that hold a job open run until the test removes `hold` or the test is gone.
export ASSERT_LOCK_TEST_PID=$$
touch "$repo/Package.swift"

start_lock_holder
run_validation xcode-test Probe/test
[[ "$status" -eq 0 && "$output" == *xcode-probe-ran* ]] || fail "isolated Xcode check failed to overlap the original lane: $output"
release_lock_holder

shared_lock_file="$lock_file"
lock_file="$(dirname "$lock_file")/swifttla-xcode-validation.advisory.lock"
start_lock_holder
run_validation xcode-test Probe/test
[[ "$status" -eq 64 && "$output" == *"waiting for exclusive Xcode validation"* && "$output" != *xcode-probe-ran* ]]
release_lock_holder
xcode_gate="$lock_file"
lock_file="$shared_lock_file"

# Model a four-CPU host and hold three real wrapper jobs open in different packages.
cat > "$tmp/bin/sysctl" <<'STUB'
#!/bin/sh
case "$*" in
    '-n hw.logicalcpu') echo 4 ;;
    '-n hw.memsize') echo 103079215104 ;;
    *) exec /usr/sbin/sysctl "$@" ;;
esac
STUB
cat > "$tmp/bin/memory_pressure" <<'STUB'
#!/bin/sh
printf 'System-wide memory free percentage: %s%%\n' "${PROBE_FREE_PERCENT:-90}"
STUB
cat > "$tmp/bin/xcodebuild" <<'STUB'
#!/bin/sh
set -eu
printf '%s\n' "$@" > xcode-arguments
while [ "$1" != -derivedDataPath ]; do shift; done
printf '%s\n' "$2" > started
while [ -f hold ] && kill -0 "$ASSERT_LOCK_TEST_PID" 2>/dev/null; do
    sleep 0.1
done
[ ! -f hold ] && echo xcode-probe-ran
STUB
# A busy process in an unrelated tree must not consume a validation job's RSS allowance.
cat > "$tmp/bin/ps" <<'STUB'
#!/bin/sh
/bin/ps "$@" || exit $?
if [ "$*" = "-axo pid=,ppid=,rss=,pgid=" ]; then
    printf '%s\n' '900000 1 41943040 900000' '900001 900000 1024 900000'
fi
STUB
chmod +x "$tmp/bin/"{sysctl,memory_pressure,xcodebuild,ps}
probe_pids=()
for n in 1 2 3 4; do
    mkdir "$repo/pkg$n"
    touch "$repo/pkg$n/Package.swift"
done
for n in 1 2 3; do
    touch "$repo/pkg$n/hold"
    (cd "$repo/pkg$n" && exec "$runner" xcode-test Probe/test) > "$tmp/pkg$n.log" 2>&1 &
    probe_pids+=("$!")
    await_started "$repo/pkg$n/started" "$!" "$tmp/pkg$n.log" "xcode-test in pkg$n"
    if [[ "$n" == 1 ]]; then
        probe_package="$repo/pkg4" PROBE_FREE_PERCENT=10 run_validation xcode-test Probe/test
        [[ "$status" -eq 64 && "$output" == *"waiting for validation capacity"* && ! -e "$repo/pkg4/started" ]]
        mkdir "$repo/pkg1/nested"
        probe_package="$repo/pkg1/nested" run_validation xcode-test Probe/test
        [[ "$status" -eq 64 && "$output" == *"waiting for validation lock"* ]]
    fi
done
[[ "$(sort -u "$repo"/pkg[123]/started | wc -l | tr -d ' ')" == 3 ]]
probe_package="$repo/pkg4" run_validation xcode-test Probe/test
[[ "$status" -eq 64 && "$output" == *"waiting for validation capacity"* && ! -e "$repo/pkg4/started" ]]
rm "$repo/pkg1/hold"
wait "${probe_pids[0]}"
if /usr/bin/lockf -s -k -t 0 "$xcode_gate" true; then
    fail "exclusive Xcode validation started while other packages were active"
fi
probe_package="$repo/pkg4" run_validation xcode-test Probe/test
[[ "$status" -eq 0 && "$output" == *xcode-probe-ran* ]]
rm "$repo/pkg2/hold" "$repo/pkg3/hold"
wait "${probe_pids[1]}"
wait "${probe_pids[2]}"

# The prepared iOS app has no Git checkout. Its guard still shares the script checkout's Xcode gate.
mkdir "$repo/scripts"
cp "$runner" "$root/scripts/prepare-remote-client.py" "$repo/scripts/"
ios_runner="$repo/scripts/local-validation.sh"
ios_client="$tmp/DraftSaveDemo"
ios_workspace="$ios_client/DraftSaveDemo.xcworkspace"
ios_packages="$ios_workspace/xcshareddata/swiftpm"
ios_revision=0123456789abcdef0123456789abcdef01234567
ios_device=01234567-89AB-CDEF-0123-456789ABCDEF
mkdir -p "$ios_packages"
touch "$ios_client/Project.swift" "$ios_workspace/contents.xcworkspacedata"
legacy_packages="$ios_client/DraftSaveDemo.xcodeproj/project.xcworkspace/xcshareddata/swiftpm"
mkdir -p "$legacy_packages"
cat > "$legacy_packages/Package.resolved" <<JSON
{"pins":[{"identity":"swifttla","kind":"remoteSourceControl","location":"https://github.com/RoyalPineapple/SwiftTLA.git","state":{"revision":"$ios_revision"}}]}
JSON
probe_package="$ios_client" runner="$ios_runner" run_validation draft-save-ios "$ios_revision" "$ios_device"
[[ "$status" -eq 64 && "$output" == *"resolve the packages in the real DraftSaveDemo.xcworkspace"* && ! -e "$ios_client/started" ]]
cp "$legacy_packages/Package.resolved" "$ios_packages/"
probe_package="$ios_client" runner="$ios_runner" run_validation draft-save-ios bad "$ios_device"
[[ "$status" -eq 64 && "$output" == *"requires a full lowercase SwiftTLA SHA"* && ! -e "$ios_client/started" ]]
probe_package="$ios_client" runner="$ios_runner" run_validation draft-save-ios "$ios_revision" 'platform=iOS'
[[ "$status" -eq 64 && "$output" == *"requires an iOS simulator UDID"* && ! -e "$ios_client/started" ]]
probe_package="$ios_client" runner="$ios_runner" run_validation draft-save-ios "a${ios_revision:1}" "$ios_device"
[[ "$status" -eq 64 && "$output" == *"expected only SwiftTLA revision"* && ! -e "$ios_client/started" ]]
mv "$ios_workspace" "$tmp/moved-workspace"
ln -s "$tmp/moved-workspace" "$ios_workspace"
probe_package="$ios_client" runner="$ios_runner" run_validation draft-save-ios "$ios_revision" "$ios_device"
[[ "$status" -eq 64 && "$output" == *"resolve the packages in the real DraftSaveDemo.xcworkspace"* && ! -e "$ios_client/started" ]]
rm "$ios_workspace"
mv "$tmp/moved-workspace" "$ios_workspace"

lock_file="$xcode_gate"
start_lock_holder
probe_package="$ios_client" runner="$ios_runner" run_validation draft-save-ios "$ios_revision" "$ios_device"
[[ "$status" -eq 64 && "$output" == *"waiting for exclusive Xcode validation"* && ! -e "$ios_client/started" ]]
release_lock_holder
lock_file="$shared_lock_file"
probe_package="$ios_client" runner="$ios_runner" run_validation draft-save-ios "$ios_revision" "$ios_device"
[[ "$status" -eq 0 && "$output" == *xcode-probe-ran* ]]
arguments="$(<"$ios_client/xcode-arguments")"
[[ "$arguments" == *$'-workspace\n'"$(cd "$ios_workspace" && pwd -P)"$'\n-scheme\nDraftSaveDemo\n'* ]]
[[ "$arguments" == *$'-destination\n'"platform=iOS Simulator,id=$ios_device"$'\n-only-testing:DraftSaveDemoUITests\n'* ]]
[[ "$arguments" == *$'-disableAutomaticPackageResolution\n-onlyUsePackageVersionsFromResolvedFile\n'* ]]
[[ "$arguments" != *skipMacroValidation* && "$arguments" != *CODE_SIGNING* ]]
ios_derived_data="$(<"$ios_client/started")"
[[ "$ios_derived_data" == *swifttla-local-validation.*/DerivedData && ! -d "$(dirname "$ios_derived_data")" ]]

# Both product modes write the same cache. Exercise real wrapper locks and scratch paths.
git -C "$repo" worktree add -q --detach "$tmp/peer" HEAD
for dir in "$repo" "$tmp/peer"; do touch "$dir/Package.swift" "$dir/Package.resolved"; done
cat > "$tmp/bin/swift" <<'STUB'
#!/bin/bash
case "$1" in
    --version) echo fixture; exit ;;
    test)
        for ((arg=1; arg <= $#; arg++)); do
            case "${!arg}" in
                --configuration) next=$((arg + 1)); configuration="${!next}" ;;
                --filter) next=$((arg + 1)); filter="${!next}" ;;
                -j) next=$((arg + 1)); jobs="${!next}" ;;
            esac
        done
        echo "product-test-ran filter=$filter jobs=$jobs configuration=$configuration"
        exit
        ;;
esac
while [[ "$1" != --scratch-path ]]; do shift; done
cache="$2"
if [[ "${3:-}" == --show-bin-path ]]; then echo "$cache"; exit; fi
mkdir -p "$cache"
touch "$cache/tlc-validate"
chmod +x "$cache/tlc-validate"
echo "$cache" > cache-path
while [[ -e hold ]] && kill -0 "$ASSERT_LOCK_TEST_PID" 2>/dev/null; do sleep 0.1; done
[[ ! -e hold ]]
STUB
chmod +x "$tmp/bin/swift"
start_lock_holder
touch "$repo/hold"
(cd "$repo" && exec "$runner" port-build) > "$tmp/product.log" 2>&1 &
product_pid=$!
await_started "$repo/cache-path" "$product_pid" "$tmp/product.log" "port-build"
run_validation swiftpm-test Probe
[[ "$status" -eq 64 && "$output" == *"waiting for validation lock"* && "$output" != *product-test-ran* ]]
probe_package="$tmp/peer" PROBE_FREE_PERCENT=10 run_validation port-build
[[ "$status" -eq 64 && "$output" == *"waiting for validation capacity"* && ! -e "$tmp/peer/cache-path" ]]
probe_package="$tmp/peer" run_validation port-build
[[ "$status" -eq 0 && -x "$(<"$tmp/peer/cache-path")/tlc-validate" ]]
[[ ! "$(<"$tmp/peer/cache-path")" -ef "$(<"$repo/cache-path")" ]]
release_lock_holder
rm "$repo/hold"
wait "$product_pid"
for jobs in 1 4; do
    if [[ "$jobs" == 1 ]]; then run_validation swiftpm-test Probe
    else run_validation swiftpm-test Probe "$jobs"
    fi
    [[ "$status" -eq 0 && "$output" == *"product-test-ran filter=Probe jobs=$jobs configuration=debug"* ]]
    run_validation swiftpm-test Probe "$jobs" --release
    [[ "$status" -eq 0 && "$output" == *"product-test-ran filter=Probe jobs=$jobs configuration=release"* ]]
done
run_validation swiftpm-test Probe 8
[[ "$status" -eq 64 && "$output" != *product-test-ran* ]]
run_validation swiftpm-test Probe
[[ "$status" -eq 0 && "$output" == *product-test-ran* ]]

# A new validation can reclaim old peer builds. Exercise the real worktree paths
# and locks, including a busy peer whose build has lasted beyond the grace period.
for name in old busy warm1 warm2 warm3 recent redirected unmarked; do
    git -C "$repo" worktree add -q --detach "$tmp/$name" HEAD
    meta="$(git -C "$tmp/$name" rev-parse --absolute-git-dir)"
    build="$meta/swifttla-product-cache/.build"
    mkdir -p "$build/checkouts" "$build/out"
    touch "$build/checkouts/keep" "$build/out/product"
    echo 'Signature: 8a477f597d28d172789f06886806bc55' > "$build/CACHEDIR.TAG"
    lock_file="$meta/swifttla-product-cache.advisory.lock"
    case "$name" in
        busy) start_lock_holder ;;
        redirected) mv "$build/out" "$tmp/outside"; ln -s "$tmp/outside" "$build/out" ;;
        unmarked) rm "$build/CACHEDIR.TAG" ;;
    esac
    touch -t 202001010000 "$lock_file"
    touch -h -t 202001010000 "$build/out"
    [[ -f "$lock_file" && -f "$build/out/product" ]]
done
peers="$worktree_git_dir/worktrees"
# Four recently reused builds exceed the normal retention count. Protect all four.
for name in warm1 warm2 warm3 recent; do
    touch "$peers/$name/swifttla-product-cache.advisory.lock"
done
run_validation swiftpm-test Probe
[[ "$status" -eq 0 && "$output" == *product-test-ran* ]]
[[ "$output" == *"removed inactive build outputs at $peers/old/"* ]]
[[ ! -e "$peers/old/swifttla-product-cache/.build/out" ]]
[[ -f "$peers/old/swifttla-product-cache/.build/checkouts/keep" ]]
for name in busy warm1 warm2 warm3 recent redirected unmarked; do
    [[ -f "$peers/$name/swifttla-product-cache/.build/out/product" ]]
done
release_lock_holder
# After the grace period, keep the three newest cold builds.
touch -t 202101010000 "$peers/recent/swifttla-product-cache.advisory.lock"
for name in warm1 warm2 warm3; do
    touch -t 202201010000 "$peers/$name/swifttla-product-cache.advisory.lock"
done
run_validation swiftpm-test Probe
[[ "$status" -eq 0 && ! -e "$peers/busy/swifttla-product-cache/.build/out" ]]
[[ ! -e "$peers/recent/swifttla-product-cache/.build/out" && -f "$tmp/outside/product" ]]
for name in warm1 warm2 warm3; do
    [[ -f "$peers/$name/swifttla-product-cache/.build/out/product" ]]
done
echo "worktree cache retention checks passed"

#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/../../.." && pwd)"
runner="$root/scripts/local-validation.sh"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/swifttla-lock-test.XXXXXX")"
repo="$tmp/repo"
lock_file=""
unrelated_lock_dir=""
holder_ready_file="$tmp/holder-ready"

cleanup() {
    rm -rf -- "$tmp"
}
trap cleanup EXIT
# A failed command must say where: the hosted runner shows only the exit status.
trap 'echo "assert_lock.sh: command failed at line $LINENO (status $?)" >&2' ERR
set -E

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
    set +e
    output="$(cd "${probe_package:-$repo}" && SWIFTTLA_LOCAL_VALIDATION_LOCK_WAIT_SECONDS=1 "$runner" "$@" 2>&1)"
    status=$?
    set -e
    elapsed=$((SECONDS - started))
}

assert_wait_timeout() {
    local expected_owner="$1"
    run_validation static
    [[ "$status" -eq 64 ]] || { echo "expected timeout exit 64, got $status" >&2; exit 1; }
    [[ "$elapsed" -ge 1 && "$elapsed" -le 3 ]] || {
        echo "expected bounded one-second wait, observed ${elapsed}s" >&2
        exit 1
    }
    [[ "$output" == *"timed out after 1s waiting for validation lock"* ]] || {
        echo "missing timeout diagnostic: $output" >&2
        exit 1
    }
    [[ "$output" == *"$expected_owner"* ]] || {
        echo "missing owner diagnostic: $output" >&2
        exit 1
    }
    [[ "$output" != *"trailing whitespace"* ]] || {
        echo "a concurrent validation command started: $output" >&2
        exit 1
    }
}

assert_static_started() {
    run_validation static
    [[ "$status" -eq 2 ]] || { echo "expected git diff --check exit 2 at line ${BASH_LINENO[0]}, got $status: $output" >&2; exit 1; }
    [[ "$elapsed" -le 1 ]] || { echo "uncontended validation took ${elapsed}s" >&2; exit 1; }
    [[ "$output" == *"trailing whitespace"* ]] || {
        echo "validation command did not start: $output" >&2
        exit 1
    }
}

start_lock_holder() {
    : > "$lock_file"
    rm -f -- "$holder_ready_file"
    /usr/bin/lockf -s -k -w -t 0 "$lock_file" sh -c '
        touch "$1"
        for _ in $(seq 1 150); do
            [ -e "$1" ] || exit 0
            sleep 0.1
        done
        exit 1
    ' sh "$holder_ready_file" &
    holder_pid=$!
    for _ in {1..20}; do
        [[ -f "$holder_ready_file" ]] && return
        sleep 0.1
    done
    echo "lock holder did not acquire $lock_file" >&2
    exit 1
}

release_lock_holder() {
    rm -f -- "$holder_ready_file"
    wait "$holder_pid"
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
[[ -d "$unrelated_lock_dir" ]] || { echo "validation changed unrelated lock directory" >&2; exit 1; }

# Probe routing through the real wrapper without building an Xcode project.
mkdir -p "$tmp/bin"
printf '#!/bin/sh\necho xcode-probe-ran\n' > "$tmp/bin/xcodebuild"
chmod +x "$tmp/bin/xcodebuild"
export PATH="$tmp/bin:$PATH"
touch "$repo/Package.swift"

start_lock_holder
run_validation xcode-test Probe/test
[[ "$status" -eq 0 && "$output" == *xcode-probe-ran* ]] || {
    echo "isolated Xcode check failed to overlap the original lane: $output" >&2
    exit 1
}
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
while [ "$1" != -derivedDataPath ]; do shift; done
printf '%s\n' "$2" > started
for i in $(seq 1 300); do
    [ ! -f hold ] && break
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
    for _ in {1..100}; do [[ -s "$repo/pkg$n/started" ]] && break; sleep 0.1; done
    [[ -s "$repo/pkg$n/started" ]] || { cat "$tmp/pkg$n.log" >&2; exit 1; }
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
    echo "exclusive Xcode validation started while other packages were active" >&2
    exit 1
fi
probe_package="$repo/pkg4" run_validation xcode-test Probe/test
[[ "$status" -eq 0 && "$output" == *xcode-probe-ran* ]]
rm "$repo/pkg2/hold" "$repo/pkg3/hold"
wait "${probe_pids[1]}"
wait "${probe_pids[2]}"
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
                --filter) next=$((arg + 1)); filter="${!next}" ;;
                -j) next=$((arg + 1)); jobs="${!next}" ;;
            esac
        done
        echo "product-test-ran filter=$filter jobs=$jobs"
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
for _ in {1..100}; do [[ ! -e hold ]] && exit 0; sleep 0.1; done
exit 1
STUB
chmod +x "$tmp/bin/swift"
start_lock_holder
touch "$repo/hold"
(cd "$repo" && exec "$runner" port-build) > "$tmp/product.log" 2>&1 &
product_pid=$!
for _ in {1..80}; do [[ -s "$repo/cache-path" ]] && break; sleep 0.1; done
[[ -s "$repo/cache-path" ]] || { cat "$tmp/product.log" >&2; exit 1; }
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
    [[ "$status" -eq 0 && "$output" == *"product-test-ran filter=Probe jobs=$jobs"* ]]
done
run_validation swiftpm-test Probe 8
[[ "$status" -eq 64 && "$output" != *product-test-ran* ]]
run_validation swiftpm-test Probe
[[ "$status" -eq 0 && "$output" == *product-test-ran* ]]

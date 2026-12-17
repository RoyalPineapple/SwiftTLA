#!/usr/bin/env bash
set -euo pipefail

# macOS-only, deliberately narrow local diagnostic runner. Hosted Actions is
# the admission authority; this only bounds a focused command's host impact.
readonly max_rss_mib=32768
readonly min_available_mib=768
readonly poll_seconds=2
# The environment override keeps the shell-level contention regression fast.
readonly lock_wait_seconds="${SWIFTTLA_LOCAL_VALIDATION_LOCK_WAIT_SECONDS:-30}"

usage() {
    cat >&2 <<'EOF'
usage: scripts/local-validation.sh static
       scripts/local-validation.sh port-build [1|4] [debug|release]
       scripts/local-validation.sh swiftpm-test <test-filter> [1|4] [attachments-directory]
       scripts/local-validation.sh xcode-test <test-identifier> [release]
       scripts/local-validation.sh ticket-office-host [1|4]
       scripts/local-validation.sh ticket-office-xcode <plain|check> [TICKET_CHECK_SETTING=value ...]
       scripts/local-validation.sh build-check-demo <swiftpm|xcode> [1|4]
       /path/to/SwiftTLA/scripts/local-validation.sh draft-save-ios <swifttla-sha> <simulator-udid>
EOF
    exit 64
}

fail() {
    echo "local-validation: $*" >&2
    exit 64
}

require_positive_integer() {
    local name="$1"
    local value="$2"
    [[ "$value" =~ ^[1-9][0-9]*$ ]] || fail "$name must be a positive integer"
}

[[ "$(uname -s)" == "Darwin" ]] || fail "macOS is required"

mode="${1:-}"
case "$mode" in
    port-build)
        [[ $# -le 3 && "${2-1}" =~ ^(1|4)$ && "${3-debug}" =~ ^(debug|release)$ ]] || usage
        build_jobs="${2-1}"
        build_configuration="${3-debug}"
        ;;
    static)
        [[ $# -eq 1 ]] || usage
        ;;
    swiftpm-test)
        [[ $# -ge 2 && $# -le 4 && -n "${2:-}" && "$2" != -* && "${3-1}" =~ ^(1|4)$ ]] || usage
        selector="$2"
        build_jobs="${3-1}"
        attachment_arguments=()
        if [[ $# -eq 4 ]]; then
            [[ -d "$4" && ! -L "$4" ]] || fail "attachments directory must exist and must not be a symlink"
            attachments_dir="$(cd -- "$4" && pwd -P)"
            attachment_arguments=(--attachments-path "$attachments_dir")
        fi
        ;;
    xcode-test)
        [[ $# -ge 2 && $# -le 3 && -n "${2:-}" && "${2:-}" != -* ]] || usage
        selector="$2"
        xcode_configuration=()
        if [[ $# -eq 3 ]]; then
            [[ "$3" == release ]] || usage
            xcode_configuration=(-configuration Release ENABLE_TESTABILITY=YES)
        fi
        ;;
    ticket-office-host)
        [[ $# -le 2 && "${2-1}" =~ ^(1|4)$ ]] || usage
        build_jobs="${2-1}"
        ;;
    ticket-office-xcode)
        [[ $# -ge 2 && "${2:-}" =~ ^(plain|check)$ ]] || usage
        ticket_office_scheme="TicketOffice"
        if [[ "$2" == check ]]; then ticket_office_scheme="TicketOfficeBuildCheck"; fi
        ticket_office_settings=()
        for setting in "${@:3}"; do
            [[ "$setting" =~ ^TICKET_CHECK_(RESERVE_FIRST|PROPERTY|EXPECT|MAXIMUM_STATES|TIMEOUT|COMPARISON|POLICY|MANIFEST|CACHE|FRESH)= ]] || usage
            ticket_office_settings+=("$setting")
        done
        ;;
    build-check-demo)
        [[ $# -ge 2 && $# -le 3 && "$2" =~ ^(swiftpm|xcode)$ && "${3-1}" =~ ^(1|4)$ ]] || usage
        demo_route="$2"
        build_jobs="${3-1}"
        ;;
    draft-save-ios)
        [[ $# -eq 3 ]] || usage
        [[ "$2" =~ ^[0-9a-f]{40}$ ]] || fail "draft-save-ios requires a full lowercase SwiftTLA SHA"
        [[ "$3" =~ ^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$ ]] || fail "draft-save-ios requires an iOS simulator UDID"
        ios_revision="$2"
        ios_simulator="$3"
        ;;
    *)
        usage
        ;;
esac

if [[ "$mode" == draft-save-ios ]]; then
    script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
    script_repo="$(git -C "$script_dir" rev-parse --show-toplevel)" || fail "use the guard from a SwiftTLA checkout"
    common_git_dir="$(git -C "$script_repo" rev-parse --path-format=absolute --git-common-dir)" || fail "could not locate the checkout's shared validation locks"
    worktree_git_dir="$(git -C "$script_repo" rev-parse --absolute-git-dir)" || fail "could not locate the guard's checkout"
    package_dir="$(pwd -P)"
    [[ "$package_dir/" != "$(cd -- "$script_repo" && pwd -P)/"* ]] || fail "prepare the Draft Save app outside the SwiftTLA checkout"
    ios_workspace="$package_dir/DraftSaveDemo.xcworkspace"
    ios_packages="$ios_workspace/xcshareddata/swiftpm"
    [[ -f "$package_dir/Project.swift" && ! -L "$package_dir/Project.swift" &&
        -f "$ios_workspace/contents.xcworkspacedata" && ! -L "$ios_workspace/contents.xcworkspacedata" ]] ||
        fail "run draft-save-ios from the prepared app root after generating DraftSaveDemo.xcworkspace"
    [[ -d "$ios_packages" && "$(cd -- "$ios_packages" && pwd -P)" == "$ios_packages" &&
        -f "$ios_packages/Package.resolved" && ! -L "$ios_packages/Package.resolved" ]] ||
        fail "resolve the packages in the real DraftSaveDemo.xcworkspace before testing"
else
    common_git_dir="$(git rev-parse --git-common-dir)"
    worktree_git_dir="$(git rev-parse --absolute-git-dir)"
fi
readonly common_git_dir worktree_git_dir
readonly product_lock="$worktree_git_dir/swifttla-product-cache.advisory.lock"
# The Xcode demonstration takes the same locks as any other Xcode check of the example package.
lock_mode="$mode"
if [[ "$mode" == build-check-demo && "$demo_route" == xcode ]]; then lock_mode=ticket-office-xcode; fi
readonly lock_mode
if [[ "$lock_mode" == ticket-office-host || "$lock_mode" == ticket-office-xcode ]]; then
    readonly ticket_office_package="$(git rev-parse --show-toplevel)/Examples/ApplePlatformExamples"
    [[ -f "$ticket_office_package/Package.swift" ]] || fail "Ticket Office example package is missing"
fi
if [[ "$lock_mode" == xcode-test || "$lock_mode" == draft-save-ios || "$lock_mode" == ticket-office-xcode ]]; then
    readonly xcode_gate="$common_git_dir/swifttla-xcode-validation.advisory.lock"
    exec 7>>"$xcode_gate"
    if [[ "$mode" == xcode-test ]]; then
        package_dir="$(pwd -P)"
        while [[ ! -f "$package_dir/Package.swift" ]]; do
            parent_dir="$(dirname "$package_dir")"
            [[ "$parent_dir" != "$package_dir" ]] || fail "xcode-test requires a Swift package directory"
            package_dir="$parent_dir"
        done
    elif [[ "$lock_mode" == ticket-office-xcode ]]; then
        package_dir="$ticket_office_package"
    fi
    package_key="$(printf '%s' "$package_dir" | shasum -a 256 | cut -d' ' -f1)"
    readonly lock_file="$common_git_dir/swifttla-xcode-package-$package_key.advisory.lock"
elif [[ "$mode" == port-build || "$mode" == swiftpm-test || "$mode" == ticket-office-host || "$mode" == build-check-demo ]]; then
    readonly lock_file="$product_lock"
else
    readonly lock_file="$worktree_git_dir/swifttla-static.advisory.lock"
fi
require_positive_integer "SWIFTTLA_LOCAL_VALIDATION_LOCK_WAIT_SECONDS" "$lock_wait_seconds"
scratch_dir=""
build_dir=""
command_pid=""
command_group=""
watchdog_pid=""

terminate_group() {
    [[ -n "$command_group" ]] || return 0
    kill -TERM "-$command_group" 2>/dev/null || true
}

cleanup() {
    terminate_group
    if [[ -n "$watchdog_pid" ]]; then
        kill "$watchdog_pid" 2>/dev/null || true
        wait "$watchdog_pid" 2>/dev/null || true
    fi
    [[ -z "$scratch_dir" ]] || rm -rf -- "$scratch_dir"
    exec 9>&- 2>/dev/null || true
}
trap 'status=$?; cleanup; exit "$status"' EXIT
trap 'exit 130' HUP INT TERM

lock_owner_diagnostics() {
    local owner_pid="" owner_command=""
    if [[ ! -r "$lock_file" ]]; then
        printf '%s' 'lock owner data is unavailable (metadata is missing or unreadable)'
        return
    fi
    IFS= read -r owner_pid < "$lock_file" || true
    if [[ ! "$owner_pid" =~ ^[1-9][0-9]*$ ]]; then
        printf '%s' 'lock owner data is unavailable (pid is missing or invalid)'
        return
    fi
    if ! kill -0 "$owner_pid" 2>/dev/null; then
        printf 'lock owner is likely stale (pid %s has no running process)' "$owner_pid"
        return
    fi
    owner_command="$(ps -p "$owner_pid" -o command= 2>/dev/null | tr '\n' ' ' | sed 's/[[:space:]]\\+/ /g; s/^ //; s/ $//')"
    if [[ -n "$owner_command" ]]; then
        printf 'lock owner appears active (pid %s, process %s)' "$owner_pid" "$owner_command"
    else
        printf 'lock owner appears active (pid %s, process identity unavailable)' "$owner_pid"
    fi
}

lock_started=$SECONDS
exec 9>>"$lock_file"
set +e
# Block in the kernel. The lock stays on the shell's open file description.
python3 - "$lock_wait_seconds" "$lock_mode" <<'PYTHON'
import fcntl
import signal
import sys

def timeout(signum, frame):
    sys.exit(timeout_status)

timeout_status = 75
signal.signal(signal.SIGALRM, timeout)
signal.alarm(int(sys.argv[1]))
fcntl.flock(9, fcntl.LOCK_EX)
if sys.argv[2] in ("xcode-test", "draft-save-ios", "ticket-office-xcode"):
    # Repository-wide exclusive callers must drain every parallel Xcode check.
    timeout_status = 76
    fcntl.flock(7, fcntl.LOCK_SH)
PYTHON
lock_status=$?
set -e
if [[ "$lock_status" -ne 0 ]]; then
    if [[ "$lock_status" -eq 76 ]]; then
        fail "timed out after ${lock_wait_seconds}s waiting for exclusive Xcode validation to finish ($xcode_gate)"
    fi
    owner="$(lock_owner_diagnostics)"
    if [[ "$lock_status" -eq 75 ]]; then
        fail "timed out after ${lock_wait_seconds}s waiting for validation lock ($lock_file); ${owner}; lock was not changed"
    fi
    fail "could not acquire validation lock ($lock_file; flock status $lock_status); ${owner}; lock was not changed"
fi

printf '%s\n' "$$" > "$lock_file"

tree_rss_mib() {
    ps -axo pid=,ppid=,rss=,pgid= | awk -v root="$1" '
        { parent[$1] = $2; rss[$1] = $3 }
        END {
            present[root] = 1
            do {
                changed = 0
                for (pid in parent) {
                    if ((parent[pid] in present) && !(pid in present)) {
                        present[pid] = 1
                        changed = 1
                    }
                }
            } while (changed)
            for (pid in present) total += rss[pid]
            printf "%d\n", total / 1024
        }
    '
}

reclaimable_memory_mib() {
    local total_bytes free_percent
    total_bytes="$(sysctl -n hw.memsize)"
    free_percent="$(memory_pressure -Q | awk '/System-wide memory free percentage:/ { gsub(/[^0-9]/, "", $NF); print $NF }')"
    [[ "$free_percent" =~ ^[0-9]+$ ]] || return 1
    printf '%d\n' "$((total_bytes * free_percent / 100 / 1048576))"
}

acquire_capacity_slot() {
    local cpus slots slot available file status
    cpus="$(sysctl -n hw.logicalcpu)"
    require_positive_integer hw.logicalcpu "$cpus"
    slots=$((cpus > 1 ? cpus - 1 : 1))
    while true; do
        available="$(reclaimable_memory_mib)" || fail "cannot measure host memory for validation admission"
        for ((slot=1; slot<=slots; slot++)); do
            if ((available < min_available_mib || (slot > 1 && available < max_rss_mib + min_available_mib))); then
                break
            fi
            file="$common_git_dir/swifttla-xcode-validation-$slot.advisory.lock"
            exec 8>>"$file"
            if python3 -c 'import fcntl, sys
try: fcntl.flock(8, fcntl.LOCK_EX | fcntl.LOCK_NB)
except BlockingIOError: sys.exit(75)'; then
                printf '%s\n' "$$" > "$file"
                return
            else
                status=$?
                [[ "$status" -eq 75 ]] || fail "could not acquire validation slot $slot (flock status $status)"
            fi
            exec 8>&-
        done
        ((SECONDS - lock_started < lock_wait_seconds)) ||
            fail "timed out waiting for validation capacity ($slots CPU slots, ${available} MiB reclaimable)"
        sleep 0.25
    done
}

watchdog() {
    local rss_mib reclaimable_mib reason
    while kill -0 "$command_pid" 2>/dev/null; do
        rss_mib="$(tree_rss_mib "$command_pid")"
        reclaimable_mib="$(reclaimable_memory_mib)"
        reason=""
        [[ "$rss_mib" -le "$max_rss_mib" ]] || reason="process-tree-rss"
        [[ "$reclaimable_mib" -ge "$min_available_mib" ]] || reason="reclaimable-memory"
        if [[ -n "$reason" ]]; then
            terminate_group
            printf '%s\n' \
                'guard_trip=local-validation' \
                "reason=$reason" \
                "root_pid=$command_pid" \
                "tree_rss_mib=$rss_mib" \
                "reclaimable_memory_mib=$reclaimable_mib" \
                "limits=max_rss_mib:$max_rss_mib,min_available_mib:$min_available_mib" >&2
            return
        fi
        sleep "$poll_seconds"
    done
}

verify_ios_packages() {
    python3 "$script_dir/prepare-remote-client.py" --verify "$@" "$ios_revision" "$ios_packages"
}

run_guarded() {
    local status=0
    if [[ "$mode" == "static" ]]; then
        git diff --check
        ruby -e 'require "yaml"; ARGV.each { |path| YAML.parse_file(path) }' \
            .github/workflows/ci.yml .github/workflows/validation-pipeline.yml \
            .github/workflows/validation-batch.yml .github/workflows/validation-case.yml
        bash Tests/Fixtures/LocalValidation/assert_lock.sh
        bash Tests/Fixtures/FiniteGraph/Command/assert_command.sh
        "$(dirname "$0")/setup-finite-graph-tools.sh" --verify-bridge-sources
        bash "$(dirname "$0")/verify-finite-graph-input-pins.sh"
        return
    fi

    if [[ "$mode" == draft-save-ios ]]; then
        verify_ios_packages || fail "the workspace must resolve the requested remote SwiftTLA commit"
    fi
    acquire_capacity_slot
    scratch_dir="$(mktemp -d "${TMPDIR:-/tmp}/swifttla-local-validation.XXXXXX")"
    export SWIFTTLA_VALIDATION_SCRATCH_PATH="$scratch_dir"
    if [[ "$mode" == draft-save-ios ]]; then
        cp "$ios_packages/Package.resolved" "$scratch_dir/Package-before.resolved" ||
            fail "could not retain the pre-build workspace lockfile"
    fi
    if [[ "$mode" == port-build || "$mode" == swiftpm-test || "$mode" == ticket-office-host ]]; then
        local worktree_cache="$worktree_git_dir/swifttla-product-cache"
        local cache_key cache_key_file toolchain_key toolchain_key_file macro_key macro_key_file
        local cache_manifests=(Package.swift Package.resolved)
        [[ ! -L "$worktree_cache" ]] || fail "worktree cache directory must not be a symlink"
        if [[ "$mode" == ticket-office-host ]]; then
            worktree_cache="$worktree_cache/ticket-office"
            [[ ! -L "$worktree_cache" ]] || fail "Ticket Office cache directory must not be a symlink"
            cache_manifests+=("$ticket_office_package/Package.swift" "$ticket_office_package/Package.resolved")
        fi
        mkdir -p "$worktree_cache"
        cache_key_file="$worktree_cache/source-key"
        toolchain_key_file="$worktree_cache/toolchain-key"
        macro_key_file="$worktree_cache/macro-source-key"
        toolchain_key="$({
            printf '%s\n' \
                'swiftpm-local-validation-toolchain-v1' \
                "$(xcrun --find swift)" \
                "$(swift --version 2>&1)" \
                "$(xcrun --show-sdk-version)" \
                "${DEVELOPER_DIR:-}" \
                "${SDKROOT:-}" \
                "${SWIFT_EXEC:-}" \
                "${SWIFTFLAGS:-}"
            shasum -a 256 -- "${cache_manifests[@]}"
        } | shasum -a 256 | awk '{print $1}')"
        cache_key="$({
            printf '%s\n' \
                'swiftpm-local-validation-v1' \
                "$(git rev-parse --show-toplevel)" \
                "$(xcrun --find swift)" \
                "$(swift --version 2>&1)" \
                "$(xcrun --show-sdk-version)" \
                "${DEVELOPER_DIR:-}" \
                "${SDKROOT:-}" \
                "${SWIFT_EXEC:-}" \
                "${SWIFTFLAGS:-}"
            git ls-files --cached --others --exclude-standard -z |
                while IFS= read -r -d '' input_path; do
                    if [[ -f "$input_path" && ! -L "$input_path" ]]; then
                        printf '%s\0' "$input_path"
                    fi
                done | xargs -0 shasum -a 256 --
            git ls-files --cached --others --exclude-standard -z |
                while IFS= read -r -d '' input_path; do
                    if [[ -L "$input_path" ]]; then
                        printf 'symlink:%s:%s\n' "$input_path" "$(readlink "$input_path")"
                        if [[ -f "$input_path" ]]; then
                            shasum -a 256 -- "$input_path"
                        fi
                    fi
                done
        } | shasum -a 256 | awk '{print $1}')"
        macro_key="$({
            printf '%s\n' 'swiftpm-local-validation-macro-sources-v1'
            git ls-files --cached --others --exclude-standard -z -- \
                Sources/SwiftTLA Sources/SwiftTLACompiler Sources/SwiftTLAModelPlugin Sources/SwiftTLADeclarationPlugin Sources/SwiftTLAMacros Sources/SwiftTLADeclarations \
                Sources/SwiftTLACompilerSupport Sources/SwiftTLAModelExpansion Sources/SwiftTLADeclarationExpansion Sources/SwiftTLAStandardLibraries \
                Ports/Plugins Ports/Sources/UpstreamPorts/KeyValueStore/Modules |
                while IFS= read -r -d '' input_path; do
                    if [[ -f "$input_path" && ! -L "$input_path" ]]; then
                        shasum -a 256 -- "$input_path"
                    elif [[ -L "$input_path" ]]; then
                        printf 'symlink:%s:%s\n' "$input_path" "$(readlink "$input_path")"
                    fi
                done
        } | shasum -a 256 | awk '{print $1}')"
        [[ "$cache_key" =~ ^[0-9a-f]{64}$ ]] || fail "could not compute source cache key"
        [[ "$toolchain_key" =~ ^[0-9a-f]{64}$ ]] || fail "could not compute toolchain cache key"
        [[ "$macro_key" =~ ^[0-9a-f]{64}$ ]] || fail "could not compute macro source cache key"
        build_dir="$worktree_cache/.build"
        [[ ! -L "$build_dir" ]] || fail "cache build directory must not be a symlink"
        [[ ! -L "$cache_key_file" ]] || fail "cache key file must not be a symlink"
        [[ ! -L "$toolchain_key_file" ]] || fail "toolchain key file must not be a symlink"
        [[ ! -L "$macro_key_file" ]] || fail "macro key file must not be a symlink"
        if [[ -e "$build_dir" ]]; then
            [[ -d "$build_dir" ]] || fail "cache build path is not a directory"
            # SwiftPM does not always re-expand unchanged model files when the
            # compiler or macro implementation changes. Keep incremental test
            # edits, but invalidate generated consumers with their producer.
            if [[ ! -r "$toolchain_key_file" || "$(<"$toolchain_key_file")" != "$toolchain_key" ||
                  ! -r "$macro_key_file" || "$(<"$macro_key_file")" != "$macro_key" ]]; then
                rm -rf -- "$build_dir"
            fi
        fi
        printf '%s\n' "$toolchain_key" > "$toolchain_key_file"
        printf '%s\n' "$macro_key" > "$macro_key_file"
        printf '%s\n' "$cache_key" > "$cache_key_file"
    fi
    set -m
    case "$mode" in
        port-build)
            (
                # Package.swift builds the upstream ports only on request.
                export SWIFTTLA_UPSTREAM_EXAMPLES=1
                options=(--configuration "$build_configuration" -Xswiftc -warnings-as-errors --disable-automatic-resolution -j "$build_jobs" --scratch-path "$build_dir")
                swift build "${options[@]}" --product tlc-validate >&2 || exit $?
                bin_dir="$(swift build "${options[@]}" --show-bin-path)" || exit $?
                [[ -x "$bin_dir/tlc-validate" ]] || fail "built tlc-validate missing from $bin_dir"
                printf '%s\n' "$bin_dir/tlc-validate"
            ) &
            ;;
        swiftpm-test)
            swift test -Xswiftc -warnings-as-errors --disable-automatic-resolution --filter "$selector" -j "$build_jobs" \
                --scratch-path "$build_dir" ${attachment_arguments[@]+"${attachment_arguments[@]}"} &
            ;;
        xcode-test)
            package_scheme="$(basename "$package_dir")-Package"
            (
                cd "$package_dir"
                xcodebuild test SWIFT_TREAT_WARNINGS_AS_ERRORS=YES SWIFT_SUPPRESS_WARNINGS=NO -scheme "$package_scheme" -destination 'platform=macOS' \
                    "-only-testing:$selector" ${xcode_configuration[@]+"${xcode_configuration[@]}"} -parallel-testing-enabled NO \
                    -parallel-testing-worker-count 1 -jobs 1 \
                    -derivedDataPath "$scratch_dir/DerivedData"
            ) &
            ;;
        ticket-office-host)
            (
                options=(--package-path "$ticket_office_package" --configuration debug -Xswiftc -warnings-as-errors
                    --disable-automatic-resolution -j "$build_jobs" --scratch-path "$build_dir")
                swift build "${options[@]}" --product ticket-office-build-check >&2 || exit $?
                bin_dir="$(swift build "${options[@]}" --show-bin-path)" || exit $?
                [[ -x "$bin_dir/ticket-office-build-check" ]] || fail "compiled Ticket Office checker missing from $bin_dir"
                printf '%s\n' "$bin_dir/ticket-office-build-check"
            ) &
            ;;
        ticket-office-xcode)
            (
                cd "$ticket_office_package/Apps/TicketOffice"
                tuist generate --no-open || exit $?
                xcodebuild build -project TicketOffice.xcodeproj -scheme "$ticket_office_scheme" -destination 'platform=macOS' \
                    SWIFT_TREAT_WARNINGS_AS_ERRORS=YES SWIFT_SUPPRESS_WARNINGS=NO -jobs 1 \
                    -derivedDataPath "$scratch_dir/DerivedData" ${ticket_office_settings[@]+"${ticket_office_settings[@]}"}
            ) &
            ;;
        build-check-demo)
            python3 "$(git rev-parse --show-toplevel)/Examples/ApplePlatformExamples/Tools/demonstrate-build-checks.py" \
                "$demo_route" --work "$scratch_dir/demonstration" --jobs "$build_jobs" &
            ;;
        draft-save-ios)
            xcodebuild test SWIFT_TREAT_WARNINGS_AS_ERRORS=YES SWIFT_SUPPRESS_WARNINGS=NO \
                -workspace "$ios_workspace" -scheme DraftSaveDemo -destination "platform=iOS Simulator,id=$ios_simulator" \
                -only-testing:DraftSaveDemoUITests -parallel-testing-enabled NO -parallel-testing-worker-count 1 -jobs 1 \
                -disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile \
                -derivedDataPath "$scratch_dir/DerivedData" &
            ;;
    esac
    command_pid=$!
    command_group="$command_pid"
    # The watchdog sleep can outlive its shell during cancellation.
    watchdog 7>&- 8>&- 9>&- &
    watchdog_pid=$!
    wait "$command_pid" || status=$?
    terminate_group
    command_group=""
    wait "$watchdog_pid" 2>/dev/null || true
    watchdog_pid=""
    if [[ "$mode" == draft-save-ios ]]; then
        if [[ "$status" == 0 ]]; then
            verify_ios_packages --unchanged-lockfile "$scratch_dir/Package-before.resolved" \
                --checkout "$scratch_dir/DerivedData/SourcePackages/checkouts/SwiftTLA" ||
                fail "the app did not use the requested clean remote SwiftTLA checkout and lockfile"
        else
            verify_ios_packages --unchanged-lockfile "$scratch_dir/Package-before.resolved" ||
                printf '%s\n' 'The workspace lockfile changed during the failed app test.' >&2
        fi
    fi
    return "$status"
}

case "$mode" in
    static|port-build|swiftpm-test|xcode-test|ticket-office-host|ticket-office-xcode|build-check-demo|draft-save-ios) run_guarded ;;
esac

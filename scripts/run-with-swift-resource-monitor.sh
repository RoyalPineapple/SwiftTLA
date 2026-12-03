#!/usr/bin/env bash
set -euo pipefail

# Send bounded samples to the job log even when a build produces no output.
(
  delay_pid=
  trap 'if [ -n "$delay_pid" ]; then kill "$delay_pid" 2>/dev/null || true; fi' EXIT
  trap 'exit 0' TERM
  cgroup=$(awk -F: '$1 == "0" {print $3}' /proc/self/cgroup 2>/dev/null || true)
  while :; do
    {
      printf 'Swift build resources at %s\n' "$(date -u +%FT%TZ)"
      awk '/^(MemTotal|MemAvailable|SwapFree):/' /proc/meminfo
      df -Pk "$PWD" "${TMPDIR:-/tmp}"
      if [ -r /proc/loadavg ]; then
        awk '{print "host load averages:", $1, $2, $3}' /proc/loadavg
      fi
      if [ -r "/sys/fs/cgroup$cgroup/memory.events" ]; then
        awk '$1 == "oom" || $1 == "oom_kill" {print "cgroup", $1, $2}' "/sys/fs/cgroup$cgroup/memory.events"
      fi
      ps -eo rss=,pid=,ppid=,etime=,pcpu=,comm=,args= --sort=-rss | awk '
        $6 ~ /^(swift|swiftc|swift-build|swift-driver|swift-frontend|SwiftBuildServi)/ {
          rss += $1
          if (++count <= 6) {
            module = ""
            for (i = 7; i < NF; i++) if ($i == "-module-name") module = $(i+1)
            printf "compiler pid=%s parent=%s elapsed=%s cpu=%s%% rss=%s KiB %s %s\n", $2, $3, $4, $5, $1, $6, module
          }
        }
        END {printf "Swift processes=%d summed RSS=%d KiB\n", count, rss}
      '
    } || true
    sleep 60 &
    delay_pid=$!
    wait "$delay_pid"
  done
) &
monitor_pid=$!
trap 'kill "$monitor_pid" 2>/dev/null || true; wait "$monitor_pid" || true' EXIT
"$@"

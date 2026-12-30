#!/usr/bin/env bash
# shellcheck disable=SC1090,SC1091,SC2016,SC2153

set -euo pipefail

DOTFILES_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT_UNDER_TEST="$DOTFILES_ROOT/bin/podman_troubleshoot"

source "$DOTFILES_ROOT/bin/lib/bash_test.sh"

# Global cleanup: remove any temp directories left behind by interrupted tests
cleanup_test_temps() {
  find . -maxdepth 1 -type d -name "ptest_*" -exec rm -rf {} + 2>/dev/null || true
  rm -rf "${SCENARIO_DIR:-}"
}
trap cleanup_test_temps EXIT

# The stability probe sleeps 10s by default; stubs need no settle time
export PODMAN_TROUBLESHOOT_STABILITY_SLEEP_SECONDS=0
export PODMAN_TROUBLESHOOT_START_POLL_SECONDS=0

make_stub_dir() {
  local stub_dir="$1"
  mkdir -p "$stub_dir"
}

write_fast_rootless_test_stub() {
  local file_path="$1"
  write_stub "$file_path" '
printf "Docker socket rootless routing is working on port 8080\n"
exit 0
'
}

write_stub() {
  local file_path="$1"
  shift
  local body="$1"
  { echo '#!/bin/bash'; echo 'set -euo pipefail'; echo "$body"; } >"$file_path"
  chmod +x "$file_path"
}

# Shared fixture setup: creates the common stubs used by most tests
setup_common_stubs() {
  local stub_dir="$1"

  write_stub "$stub_dir/docker" '
case "$1" in
  version)
    printf "Client 27.0.0\n"
    ;;
  info)
    printf "Docker Engine: ok\n"
    ;;
  system)
    exit 0
    ;;
  context)
    exit 0
    ;;
esac
exit 0
'

  write_stub "$stub_dir/curl" 'exit 0'

  # No listener on host ports; avoids a real, slow lsof scan of the host.
  write_stub "$stub_dir/lsof" 'exit 1'

  write_stub "$stub_dir/strings" 'cat "$1"'

  write_stub "$stub_dir/rg" '
pattern=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    -n|-i|-N)
      shift
      ;;
    *)
      pattern="$1"
      shift
      break
      ;;
  esac
done
grep -Ein "$pattern"
'
}

# Shared fixture setup: basic podman stub (healthy state)
setup_basic_podman_stub() {
  local stub_dir="$1"

  write_stub "$stub_dir/podman" '
case "$1" in
  ps)
    exit 0
    ;;
  version)
    printf "Client 5.6.1\n"
    exit 0
    ;;
  info)
    printf "host: ok\n"
    exit 0
    ;;
  run)
    exit 0
    ;;
  machine)
    case "$2" in
      list)
        printf "[{\"Name\":\"podman-machine-default\",\"Default\":true,\"Running\":true,\"Starting\":false,\"State\":\"running\"}]\n"
        ;;
      inspect)
        printf "{\"Name\":\"podman-machine-default\"}\n"
        ;;
      ssh)
        case "$3" in
          *"registry-1.docker.io"*) printf "resolved\n"; exit 0 ;;
          *"date +%s"*) printf "%s %s\n" "$(date +%s)" "$(date)"; exit 0 ;;
          *) exit 0 ;;
        esac
        ;;
      connection)
        exit 0
        ;;
      *)
        exit 0
        ;;
    esac
    exit 0
    ;;
  system)
    case "$2" in
      connection)
        printf "[{\"Name\":\"podman-machine-default\",\"Default\":true}]\n"
        ;;
      *)
        exit 0
        ;;
    esac
    exit 0
    ;;
  *)
    exit 0
    ;;
esac
'
}


# Fixture group 1: Log analysis tests (shared invocation, different log content)
# Running this fixture sets: FIXTURE1_OUTPUT, FIXTURE1_STATUS
# Scenario runs: each scenario executes the script once (it costs ~1.5s of process
# spawns) and every test that asserts on it reuses the captured variables. With no
# test names on the command line all scenarios are started in parallel up front.
SCENARIO_DIR="$(mktemp -d)"
declare -A SCENARIO_PID=() SCENARIO_LOADED=()

# A full run executes ~26 checks (~2s of process spawns), so scenarios that only
# assert on one or two sections run just those checks plus the closing summary.
# The default and --fix runs still execute the real script end to end.
# Usage inside a scenario: "$CHECK_RUNNER" "check_a check_b" [script args]
CHECK_RUNNER="$SCENARIO_DIR/run_checks"
sed '/^run_main "\$@"$/d' "$SCRIPT_UNDER_TEST" >"$SCENARIO_DIR/podman_troubleshoot.lib"
# Not write_stub: the script needs bash 5 (env bash), and must not run under set -e.
printf '%s\n' '#!/usr/bin/env bash' "
checks=\$1
shift
source '$SCENARIO_DIR/podman_troubleshoot.lib'
SCRIPT_NAME=podman_troubleshoot
SCRIPT_DIR='$DOTFILES_ROOT/bin'
run_main() {
  require_podman
  parse_args \"\$@\"
  local check
  for check in \$checks; do \"\$check\"; done
  print_recovery_hints
}
run_main \"\$@\"
" >"$CHECK_RUNNER"
chmod +x "$CHECK_RUNNER"

# scenario_key <fn> [arg]  ->  "<fn>:<arg>"
scenario_key() { printf '%s:%s' "$1" "${2:-}"; }

# scenario_vars <fn> -> variables the scenario function sets
scenario_vars() {
  case "$1" in
    run_fixture7_fix_force) echo "FIXTURE7_OUTPUT FIXTURE7_STATUS FIXTURE7_START_TMPDIR FIXTURE7_SHORT_TMPDIR" ;;
    run_fixture8_fix_force_lowmem) echo "FIXTURE8_OUTPUT FIXTURE8_STATUS FIXTURE8_CALLS" ;;
    run_fixture_var) echo "VAR_OUTPUT VAR_STATUS VAR_GROW_CALLS" ;;
    run_fixture_vm_aaaa) echo "VMAAAA_OUTPUT VMAAAA_STATUS" ;;
    run_fixture[0-9]*) local n="${1#run_fixture}"; n="${n%%_*}"; echo "FIXTURE${n}_OUTPUT FIXTURE${n}_STATUS" ;;
  esac
}

scenario_run_to_file() {
  local fn="$1" arg="${2:-}" file="$3" var=""
  "${fn}_uncached" ${arg:+"$arg"}
  : >"$file.tmp"
  for var in $(scenario_vars "$fn"); do
    printf '%s=%q\n' "$var" "${!var}" >>"$file.tmp"
  done
  mv "$file.tmp" "$file"
}

scenario_file() { printf '%s/%s' "$SCENARIO_DIR" "$(scenario_key "$@" | tr '/:' '__')"; }

# Parallelism is capped: the script has 2s test-mode timeouts, which flake when
# the machine is oversubscribed.
SCENARIO_JOBS="${PODMAN_TROUBLESHOOT_TEST_JOBS:-4}"

scenario_start() {
  local file=""
  while (( $(jobs -rp | wc -l) >= SCENARIO_JOBS )); do
    wait -n || true
  done
  file="$(scenario_file "$@")"
  scenario_run_to_file "$1" "${2:-}" "$file" &
  SCENARIO_PID[$(scenario_key "$@")]=$!
}

scenario_get() {
  local key="" file=""
  key="$(scenario_key "$@")"
  file="$(scenario_file "$@")"
  if [[ -z "${SCENARIO_LOADED[$key]+x}" ]]; then
    if [[ -n "${SCENARIO_PID[$key]+x}" ]]; then
      wait "${SCENARIO_PID[$key]}" || true
    else
      scenario_run_to_file "$1" "${2:-}" "$file"
    fi
    SCENARIO_LOADED[$key]=1
  fi
  # Re-read on every call: scenarios share variable names, so a later scenario
  # may have overwritten the values a test is about to assert on.
  # shellcheck disable=SC1090
  source "$file"
}

run_fixture7_fix_force() { scenario_get run_fixture7_fix_force "$@"; }
run_fixture_vm_aaaa() { scenario_get run_fixture_vm_aaaa "$@"; }
run_fixture1_log_health_healthy() { scenario_get run_fixture1_log_health_healthy; }
run_fixture2_log_health_journald() { scenario_get run_fixture2_log_health_journald; }
run_fixture3_log_health_emergency() { scenario_get run_fixture3_log_health_emergency; }
run_fixture4_port389_blocked() { scenario_get run_fixture4_port389_blocked; }
run_fixture5_starting_machine() { scenario_get run_fixture5_starting_machine; }
run_fixture6_verbose() { scenario_get run_fixture6_verbose; }
run_fixture8_fix_force_lowmem() { scenario_get run_fixture8_fix_force_lowmem; }

run_fixture1_log_health_healthy_uncached() {
  local work_dir=""
  local stub_dir=""

  work_dir="$(mktemp -d)"
  stub_dir="$work_dir/stub-bin"
  make_stub_dir "$stub_dir"
  mkdir -p "$work_dir/home" "$work_dir/podman"

  setup_basic_podman_stub "$stub_dir"
  setup_common_stubs "$stub_dir"

  cat >"$work_dir/podman/podman-machine-default.log" <<'EOF'
systemd[1]: Starting coreos-ignition-unique-boot.service - CoreOS Ignition Ensure Unique Boot Filesystem...
systemd[1]: Finished coreos-ignition-unique-boot.service - CoreOS Ignition Ensure Unique Boot Filesystem.
[    4.102150] systemd[1]: coreos-ignition-unique-boot.service: Deactivated successfully.
systemd[1]: Stopped coreos-ignition-unique-boot.service - CoreOS Ignition Ensure Unique Boot Filesystem.
EOF

  write_fast_rootless_test_stub "$stub_dir/docker_socket_rootless_test"

  capture_command FIXTURE1_OUTPUT FIXTURE1_STATUS env \
    NO_COLOR=1 \
    HOME="$work_dir/home" \
    TMPDIR="$work_dir" \
    PATH="$stub_dir:$PATH" \
    PODMAN_TROUBLESHOOT_STABILITY_SLEEP_SECONDS=0 \
    PODMAN_TROUBLESHOOT_DOCKER_SOCK="$work_dir/home/docker.sock" \
    PODMAN_TROUBLESHOOT_DOCKER_SOCKET_TEST_BIN="$stub_dir/docker_socket_rootless_test" \
    bash --noprofile --norc -c "cd '$work_dir' && '$CHECK_RUNNER' 'check_machine_log_health'"

  rm -rf "$work_dir"
}

# Fixture group 2: Log analysis - journald I/O errors
run_fixture2_log_health_journald_uncached() {
  local work_dir=""
  local stub_dir=""

  work_dir="$(mktemp -d)"
  stub_dir="$work_dir/stub-bin"
  make_stub_dir "$stub_dir"
  mkdir -p "$work_dir/home" "$work_dir/podman"

  setup_basic_podman_stub "$stub_dir"
  setup_common_stubs "$stub_dir"

  cat >"$work_dir/podman/podman-machine-default.log" <<'EOF'
[435791.625125] systemd-journald[770]: Failed to open /var/log/journal/ad209d968eb84885b8fc2b9f8e277dd3: Input/output error
[435792.875597] systemd-journald[770]: Failed to rotate /var/log/journal/ad209d968eb84885b8fc2b9f8e277dd3/system.journal: Input/output error
EOF

  write_fast_rootless_test_stub "$stub_dir/docker_socket_rootless_test"

  capture_command FIXTURE2_OUTPUT FIXTURE2_STATUS env \
    NO_COLOR=1 \
    HOME="$work_dir/home" \
    TMPDIR="$work_dir" \
    PATH="$stub_dir:$PATH" \
    PODMAN_TROUBLESHOOT_STABILITY_SLEEP_SECONDS=0 \
    PODMAN_TROUBLESHOOT_DOCKER_SOCK="$work_dir/home/docker.sock" \
    PODMAN_TROUBLESHOOT_DOCKER_SOCKET_TEST_BIN="$stub_dir/docker_socket_rootless_test" \
    bash --noprofile --norc -c "cd '$work_dir' && '$CHECK_RUNNER' 'check_docker_socket_rootless check_machine_log_health'"

  rm -rf "$work_dir"
}

# Fixture group 3: Log analysis - emergency mode
run_fixture3_log_health_emergency_uncached() {
  local work_dir=""
  local stub_dir=""

  work_dir="$(mktemp -d)"
  stub_dir="$work_dir/stub-bin"
  make_stub_dir "$stub_dir"
  mkdir -p "$work_dir/home" "$work_dir/podman"

  setup_basic_podman_stub "$stub_dir"
  setup_common_stubs "$stub_dir"

  cat >"$work_dir/podman/podman-machine-default.log" <<'EOF'
Ignition has failed. Please ensure your config is valid.
Failed to start systemd-fsck-root.service - File System Check on /dev/disk/by-uuid/example.
Entering emergency mode. Exit the shell to continue.
Press Enter for system maintenance
EOF

  write_fast_rootless_test_stub "$stub_dir/docker_socket_rootless_test"

  capture_command FIXTURE3_OUTPUT FIXTURE3_STATUS env \
    NO_COLOR=1 \
    HOME="$work_dir/home" \
    TMPDIR="$work_dir" \
    PATH="$stub_dir:$PATH" \
    PODMAN_TROUBLESHOOT_STABILITY_SLEEP_SECONDS=0 \
    PODMAN_TROUBLESHOOT_DOCKER_SOCK="$work_dir/home/docker.sock" \
    PODMAN_TROUBLESHOOT_DOCKER_SOCKET_TEST_BIN="$stub_dir/docker_socket_rootless_test" \
    bash --noprofile --norc -c "cd '$work_dir' && '$CHECK_RUNNER' 'check_machine_log_health'"

  rm -rf "$work_dir"
}

# Fixture group 4: Port 389 policy test
run_fixture4_port389_blocked_uncached() {
  local work_dir=""
  local stub_dir=""

  work_dir="$(mktemp -d)"
  stub_dir="$work_dir/stub-bin"
  make_stub_dir "$stub_dir"
  mkdir -p "$work_dir/home"

  write_stub "$stub_dir/podman" '
case "$1" in
  ps)
    printf "CONTAINER ID  IMAGE\n"
    exit 0
    ;;
  version)
    printf "Client 5.6.1\n"
    exit 0
    ;;
  info)
    printf "host: ok\n"
    exit 0
    ;;
  machine)
    case "$2" in
      list)
        printf "[{\"Name\":\"podman-machine-default\",\"Default\":true,\"Running\":true,\"Starting\":false}]\n"
        ;;
      inspect)
        if [[ "$4" == "{{.Rootful}}" ]]; then
          printf "false\n"
        else
          printf "{\"Name\":\"podman-machine-default\",\"Rootful\":false}\n"
        fi
        ;;
      ssh)
        if [[ "$3" == "sysctl -n net.ipv4.ip_unprivileged_port_start" ]]; then
          printf "1024\n"
        else
          exit 0
        fi
        ;;
      *)
        exit 0
        ;;
    esac
    exit 0
    ;;
  system)
    case "$2" in
      connection)
        printf "[{\"Name\":\"podman-machine-default\",\"Default\":true}]\n"
        ;;
      *)
        exit 0
        ;;
    esac
    exit 0
    ;;
  *)
    exit 0
    ;;
esac
'

  setup_common_stubs "$stub_dir"

  write_fast_rootless_test_stub "$stub_dir/docker_socket_rootless_test"

  capture_command FIXTURE4_OUTPUT FIXTURE4_STATUS env \
    NO_COLOR=1 \
    HOME="$work_dir/home" \
    TMPDIR="$work_dir" \
    PATH="$stub_dir:$PATH" \
    PODMAN_TROUBLESHOOT_STABILITY_SLEEP_SECONDS=0 \
    PODMAN_TROUBLESHOOT_DOCKER_SOCK="$work_dir/home/docker.sock" \
    PODMAN_TROUBLESHOOT_DOCKER_SOCKET_TEST_BIN="$stub_dir/docker_socket_rootless_test" \
    bash --noprofile --norc -c "cd '$work_dir' && '$CHECK_RUNNER' 'check_rootless_privileged_port_policy'"

  rm -rf "$work_dir"
}

# Fixture group 5: Starting machine
run_fixture5_starting_machine_uncached() {
  local work_dir=""
  local stub_dir=""

  work_dir="$(mktemp -d)"
  stub_dir="$work_dir/stub-bin"
  make_stub_dir "$stub_dir"
  mkdir -p "$work_dir/home"

  write_stub "$stub_dir/podman" '
case "$1" in
  ps)
    printf "Cannot connect to Podman. Please verify your connection to the Linux system using `podman system connection list`, or try `podman machine init` and `podman machine start` to manage a new Linux VM\n" >&2
    printf "Error: unable to connect to Podman socket: failed to connect: dial tcp 127.0.0.1:58715: connect: connection refused\n" >&2
    exit 125
    ;;
  version)
    printf "Client 5.6.1\n"
    exit 0
    ;;
  info)
    printf "host: ok\n"
    exit 0
    ;;
  machine)
    case "$2" in
      list)
        printf "[{\"Name\":\"podman-machine-default\",\"Default\":true,\"Running\":true,\"Starting\":true}]\n"
        ;;
      inspect)
        printf "{\"Name\":\"podman-machine-default\"}\n"
        ;;
      ssh)
        exit 0
        ;;
      *)
        exit 0
        ;;
    esac
    exit 0
    ;;
  system)
    case "$2" in
      connection)
        printf "[{\"Name\":\"podman-machine-default\",\"Default\":true}]\n"
        ;;
      *)
        exit 0
        ;;
    esac
    exit 0
    ;;
  *)
    exit 0
    ;;
esac
'

  setup_common_stubs "$stub_dir"

  write_fast_rootless_test_stub "$stub_dir/docker_socket_rootless_test"

  capture_command FIXTURE5_OUTPUT FIXTURE5_STATUS env \
    NO_COLOR=1 \
    HOME="$work_dir/home" \
    TMPDIR="$work_dir" \
    PATH="$stub_dir:$PATH" \
    PODMAN_TROUBLESHOOT_STABILITY_SLEEP_SECONDS=0 \
    PODMAN_TROUBLESHOOT_DOCKER_SOCK="$work_dir/home/docker.sock" \
    PODMAN_TROUBLESHOOT_DOCKER_SOCKET_TEST_BIN="$stub_dir/docker_socket_rootless_test" \
    bash --noprofile --norc -c "cd '$work_dir' && '$CHECK_RUNNER' 'check_podman_machine_running_state'"

  rm -rf "$work_dir"
}

# Fixture group 6: Verbose flag
run_fixture6_verbose_uncached() {
  local work_dir=""
  local stub_dir=""

  work_dir="$(mktemp -d)"
  stub_dir="$work_dir/stub-bin"
  make_stub_dir "$stub_dir"
  mkdir -p "$work_dir/home"

  setup_basic_podman_stub "$stub_dir"
  setup_common_stubs "$stub_dir"
  write_fast_rootless_test_stub "$stub_dir/docker_socket_rootless_test"

  capture_command FIXTURE6_OUTPUT FIXTURE6_STATUS env \
    NO_COLOR=1 \
    HOME="$work_dir/home" \
    TMPDIR="$work_dir" \
    PATH="$stub_dir:$PATH" \
    PODMAN_TROUBLESHOOT_STABILITY_SLEEP_SECONDS=0 \
    PODMAN_TROUBLESHOOT_DOCKER_SOCK="$work_dir/home/docker.sock" \
    PODMAN_TROUBLESHOOT_DOCKER_SOCKET_TEST_BIN="$stub_dir/docker_socket_rootless_test" \
    bash --noprofile --norc -c "cd '$work_dir' && '$CHECK_RUNNER' 'check_local_client_versions check_vm_registry_ips' --verbose"

  rm -rf "$work_dir"
}

# Fixture group 7: --fix --force mode (starts machine)
run_fixture7_fix_force_uncached() {
  local mode="${1:-stopped}"
  local work_dir=""
  local stub_dir=""
  local long_tmp=""

  work_dir="$(mktemp -d /tmp/dotfiles-podman.XXXXXX)"
  stub_dir="$work_dir/stub-bin"
  make_stub_dir "$stub_dir"
  mkdir -p "$work_dir/home/.local/share/containers/podman/machine" "$work_dir/state"
  if [[ "$mode" == "longtmp" ]]; then
    # healthy running machine, but the caller TMPDIR makes the socket path too long
    : >"$work_dir/state/running"
    long_tmp="$work_dir/$(printf 'x%.0s' {1..90})"
    mkdir -p "$long_tmp"
  fi
  if [[ "$mode" == "hung" ]]; then
    # machine reports running, but the API is dead until it is restarted
    : >"$work_dir/state/running"
    : >"$work_dir/state/hung"
  fi

  write_stub "$stub_dir/podman" '
state_dir="${PODMAN_TEST_STATE_DIR:?}"
running_file="$state_dir/running"
default_file="$state_dir/default_connection"

case "$1" in
  ps)
    if [[ -f "$running_file" && ! -f "$state_dir/hung" ]]; then
      printf "CONTAINER ID  IMAGE\n"
      exit 0
    fi
    printf "Cannot connect to Podman. Please verify your connection to the Linux system using `podman system connection list`, or try `podman machine init` and `podman machine start` to manage a new Linux VM\n" >&2
    printf "Error: unable to connect to Podman socket: failed to connect: dial tcp 127.0.0.1:58715: connect: connection refused\n" >&2
    exit 125
    ;;
  info|version)
    if [[ -f "$running_file" ]]; then
      printf "host: ok\n"
      exit 0
    fi
    printf "Error: machine is stopped\n" >&2
    exit 125
    ;;
  machine)
    case "$2" in
      list)
        if [[ -f "$running_file" ]]; then
          printf "[{\"Name\":\"podman-machine-default\",\"Default\":true,\"Running\":true,\"Starting\":false}]\n"
        else
          printf "[{\"Name\":\"podman-machine-default\",\"Default\":true,\"Running\":false,\"Starting\":false}]\n"
        fi
        ;;
      inspect)
        if [[ "${5:-}" == "{{.Rootful}}" ]]; then
          printf "false\n"
        elif [[ "${5:-}" == "{{.ConnectionInfo.PodmanSocket.Path}}" ]]; then
          sock="${TMPDIR:-/tmp}/podman/podman-machine-default-api.sock"
          mkdir -p "$(dirname "$sock")" && : >"$sock"
          printf "%s\n" "$sock"
        else
          printf "{\"Name\":\"podman-machine-default\",\"Rootful\":false}\n"
        fi
        ;;
      ssh)
        if [[ "$3" == "sysctl -n net.ipv4.ip_unprivileged_port_start" ]]; then
          if [[ -f "$state_dir/port389" ]]; then
            printf "389\n"
          else
            printf "1024\n"
          fi
        else
          : >"$state_dir/port389"
          printf "net.ipv4.ip_unprivileged_port_start = 389\n"
        fi
        ;;
      start)
        printf "%s\n" "${TMPDIR:-}" >"$state_dir/start_tmpdir"
        : >"$running_file"
        rm -f "$state_dir/hung"
        printf "Machine started\n"
        ;;
      stop)
        rm -f "$running_file"
        printf "Machine stopped\n"
        ;;
      set)
        printf "rootful updated\n"
        ;;
      *)
        exit 0
        ;;
    esac
    exit 0
    ;;
  system)
    case "$2" in
      connection)
        if [[ "$3" == "list" ]]; then
          current_default="podman-machine-default"
          if [[ -f "$default_file" ]]; then
            current_default="$(cat "$default_file")"
          fi
          printf "[{\"Name\":\"%s\",\"Default\":true}]\n" "$current_default"
        elif [[ "$3" == "default" ]]; then
          printf "%s\n" "$4" >"$default_file"
          printf "Default connection set to %s\n" "$4"
        fi
        ;;
      *)
        exit 0
        ;;
    esac
    exit 0
    ;;
  *)
    exit 0
    ;;
esac
'

  write_fast_rootless_test_stub "$stub_dir/docker_socket_rootless_test"

  capture_command FIXTURE7_OUTPUT FIXTURE7_STATUS env \
    NO_COLOR=1 \
    HOME="$work_dir/home" \
    TMPDIR="${long_tmp:-$work_dir}" \
    PODMAN_TROUBLESHOOT_SHORT_TMPDIR="$work_dir" \
    PODMAN_TEST_STATE_DIR="$work_dir/state" \
    PATH="$stub_dir:$PATH" \
    PODMAN_TROUBLESHOOT_STABILITY_SLEEP_SECONDS=0 \
    PODMAN_TROUBLESHOOT_DOCKER_SOCK="$work_dir/home/docker.sock" \
    PODMAN_TROUBLESHOOT_DOCKER_SOCKET_TEST_BIN="$stub_dir/docker_socket_rootless_test" \
    bash --noprofile --norc -c "cd '$work_dir' && '$SCRIPT_UNDER_TEST' --fix --force"

  FIXTURE7_SHORT_TMPDIR="$work_dir"
  FIXTURE7_START_TMPDIR="$(cat "$work_dir/state/start_tmpdir" 2>/dev/null || true)"
  rm -rf "$work_dir"
}

# Fixture group 8: --fix --force with low memory machine
run_fixture8_fix_force_lowmem_uncached() {
  local work_dir=""
  local stub_dir=""

  work_dir="$(mktemp -d)"
  stub_dir="$work_dir/stub-bin"
  make_stub_dir "$stub_dir"
  mkdir -p "$work_dir/home/.local/share/containers/podman/machine" "$work_dir/state"
  printf '2048\n' >"$work_dir/state/memory"

  write_stub "$stub_dir/podman" '
state_dir="${PODMAN_TEST_STATE_DIR:?}"
running_file="$state_dir/running"
default_file="$state_dir/default_connection"
memory_file="$state_dir/memory"
calls_file="$state_dir/calls.log"

case "$1" in
  ps)
    printf "CONTAINER ID  IMAGE\n"
    exit 0
    ;;
  info|version)
    printf "host: ok\n"
    exit 0
    ;;
  machine)
    printf "%s\n" "$*" >>"$calls_file"
    case "$2" in
      list)
        printf "[{\"Name\":\"podman-machine-default\",\"Default\":true,\"Running\":true,\"Starting\":false}]\n"
        ;;
      inspect)
        if [[ "$5" == "{{.Rootful}}" ]]; then
          printf "false\n"
        elif [[ "$5" == "{{.ConnectionInfo.PodmanSocket.Path}}" ]]; then
          sock="${TMPDIR:-/tmp}/podman/podman-machine-default-api.sock"
          mkdir -p "$(dirname "$sock")" && : >"$sock"
          printf "%s\n" "$sock"
        elif [[ "$5" == "{{.Resources.Memory}}" ]]; then
          cat "$memory_file"
        elif [[ "$5" == "{{.Resources.DiskSize}}" ]]; then
          printf "100\n"
        else
          printf "{\"Name\":\"podman-machine-default\",\"Rootful\":false}\n"
        fi
        ;;
      rm)
        exit 0
        ;;
      init)
        printf "8192\n" >"$memory_file"
        exit 0
        ;;
      ssh)
        if [[ "$3" == "sysctl -n net.ipv4.ip_unprivileged_port_start" ]]; then
          if [[ -f "$state_dir/port389" ]]; then
            printf "389\n"
          else
            printf "1024\n"
          fi
        else
          : >"$state_dir/port389"
          printf "net.ipv4.ip_unprivileged_port_start = 389\n"
        fi
        ;;
      start)
        : >"$running_file"
        printf "Machine started\n"
        ;;
      stop)
        printf "Machine stopped\n"
        ;;
      set)
        printf "rootful updated\n"
        ;;
      *)
        exit 0
        ;;
    esac
    exit 0
    ;;
  system)
    case "$2" in
      connection)
        if [[ "$3" == "list" ]]; then
          current_default="podman-machine-default"
          if [[ -f "$default_file" ]]; then
            current_default="$(cat "$default_file")"
          fi
          printf "[{\"Name\":\"%s\",\"Default\":true}]\n" "$current_default"
        elif [[ "$3" == "default" ]]; then
          printf "%s\n" "$4" >"$default_file"
          printf "Default connection set to %s\n" "$4"
        fi
        ;;
      *)
        exit 0
        ;;
    esac
    exit 0
    ;;
  *)
    exit 0
    ;;
esac
'

  write_fast_rootless_test_stub "$stub_dir/docker_socket_rootless_test"

  capture_command FIXTURE8_OUTPUT FIXTURE8_STATUS env \
    NO_COLOR=1 \
    HOME="$work_dir/home" \
    TMPDIR="$work_dir" \
    PODMAN_TEST_STATE_DIR="$work_dir/state" \
    PATH="$stub_dir:$PATH" \
    PODMAN_TROUBLESHOOT_STABILITY_SLEEP_SECONDS=0 \
    PODMAN_TROUBLESHOOT_DOCKER_SOCK="$work_dir/home/docker.sock" \
    PODMAN_TROUBLESHOOT_DOCKER_SOCKET_TEST_BIN="$stub_dir/docker_socket_rootless_test" \
    bash --noprofile --norc -c "cd '$work_dir' && '$SCRIPT_UNDER_TEST' --fix --force"

  FIXTURE8_CALLS="$(cat "$work_dir/state/calls.log")"

  rm -rf "$work_dir"
}

# Assertion functions - each verifies one aspect of a cached fixture
test_journald_io_errors_trigger_actionable_recovery_hint() {
  run_fixture2_log_health_journald
  assert_status "0" "$FIXTURE2_STATUS" "podman_troubleshoot completes successfully"
  assert_contains "$FIXTURE2_OUTPUT" "Machine Log Health" "script reaches the log health section"
  assert_contains "$FIXTURE2_OUTPUT" "Docker Socket Rootless Test" "script reaches the Docker socket rootless section"
  assert_contains "$FIXTURE2_OUTPUT" "bin/docker_socket_rootless_test --port 8080" "script points to the high-port smoke test"
  assert_contains "$FIXTURE2_OUTPUT" "docker_socket_rootless_test is available" "script finds the adjacent smoke test when run from another directory"
  assert_contains "$FIXTURE2_OUTPUT" "[ACTION] vfkit log shows repeated journald I/O errors" "journald I/O errors are promoted to an actionable message"
  assert_contains "$FIXTURE2_OUTPUT" "VM-local customizations, images, volumes, and container state" "script warns that rebuilding discards VM-local state"
  assert_contains "$FIXTURE2_OUTPUT" "podman_troubleshoot --fix" "script points to the runnable recovery command instead of a shell-only helper"
  assert_contains "$FIXTURE2_OUTPUT" "check(s) need attention" "script no longer reports all checks as passing"
  assert_not_contains "$FIXTURE2_OUTPUT" "all checks passed" "script does not mark the run as clean when journald I/O errors are present"
}

test_emergency_mode_log_triggers_rebuild_hint() {
  run_fixture3_log_health_emergency
  assert_status "0" "$FIXTURE3_STATUS" "podman_troubleshoot completes successfully with emergency-mode log hints"
  assert_contains "$FIXTURE3_OUTPUT" "[ACTION] vfkit log shows the VM booted into emergency mode" "emergency-mode boot is promoted to an action item"
  assert_contains "$FIXTURE3_OUTPUT" "podman machine rm -f podman-machine-default" "script recommends a rebuild for emergency-mode boots"
  assert_contains "$FIXTURE3_OUTPUT" "podman_troubleshoot --fix" "script keeps the new runnable recovery entrypoint in the follow-up steps"
  assert_not_contains "$FIXTURE3_OUTPUT" "/podman//podman-machine-default.log" "log path does not contain a doubled slash"
  assert_not_contains "$FIXTURE3_OUTPUT" "/T//podman/podman-machine-default.log" "TMPDIR with a trailing slash is normalized in log paths"
}

test_benign_ignition_boot_lines_do_not_mark_log_unhealthy() {
  run_fixture1_log_health_healthy
  assert_status "0" "$FIXTURE1_STATUS" "podman_troubleshoot completes successfully with benign ignition log lines"
  assert_contains "$FIXTURE1_OUTPUT" "[OK] vfkit log does not show obvious startup errors" "benign ignition boot lines keep the log health section green"
  assert_not_contains "$FIXTURE1_OUTPUT" "suspicious log entries:" "benign ignition boot lines are not printed as suspicious"
}

test_rootless_privileged_port_policy_surfaces_missing_389_setting() {
  run_fixture4_port389_blocked
  assert_status "0" "$FIXTURE4_STATUS" "podman_troubleshoot completes successfully when port 389 policy is blocked"
  assert_contains "$FIXTURE4_OUTPUT" "Rootless Privileged Port Policy" "script reaches the privileged port policy section"
  assert_contains "$FIXTURE4_OUTPUT" "[TROUBLESHOOT] rootless host port 389 is still blocked inside the Podman VM" "blocked rootless port 389 is surfaced as a troubleshooting issue"
  assert_contains "$FIXTURE4_OUTPUT" "podman-allow-port-389" "script points to the runnable helper for port 389"
  assert_contains "$FIXTURE4_OUTPUT" "net.ipv4.ip_unprivileged_port_start=1024" "script shows the current VM sysctl value"
}

test_starting_machine_is_not_reported_as_healthy() {
  run_fixture5_starting_machine
  assert_status "0" "$FIXTURE5_STATUS" "podman_troubleshoot completes successfully with a starting machine"
  assert_contains "$FIXTURE5_OUTPUT" "[TROUBLESHOOT] default Podman machine is still starting" "starting machines are surfaced as an issue"
  assert_not_contains "$FIXTURE5_OUTPUT" "[OK] default Podman machine is running" "starting machines are not reported as healthy"
}

test_verbose_flag_prints_progress_lines() {
  run_fixture6_verbose
  assert_status "0" "$FIXTURE6_STATUS" "podman_troubleshoot completes successfully with --verbose"
  assert_contains "$FIXTURE6_OUTPUT" "[VERBOSE] running: podman version --format" "verbose mode shows executed commands"
  assert_contains "$FIXTURE6_OUTPUT" "[VERBOSE] probing registry-1.docker.io by resolved IP inside the VM" "verbose mode shows long-running probe context"
}

test_fix_force_starts_machine_refreshes_socket_and_verifies() {
  run_fixture7_fix_force
  assert_status "0" "$FIXTURE7_STATUS" "podman_troubleshoot --fix --force completes successfully"
  assert_contains "$FIXTURE7_OUTPUT" "== Podman Fix ==" "fix mode prints its own section"
  assert_contains "$FIXTURE7_OUTPUT" "[OK] Podman machine started" "fix mode starts the stopped machine"
  assert_contains "$FIXTURE7_OUTPUT" "[OK] stable Podman socket refreshed" "fix mode refreshes the stable socket"
  assert_contains "$FIXTURE7_OUTPUT" "[OK] default Podman connection is already podman-machine-default" "fix mode skips the connection step when it is already correct"
  assert_contains "$FIXTURE7_OUTPUT" "[OK] rootless privileged port floor updated for port 389" "fix mode applies the rootless port 389 sysctl"
  assert_contains "$FIXTURE7_OUTPUT" "[OK] podman ps succeeded after fix" "fix mode verifies podman ps"
  assert_contains "$FIXTURE7_OUTPUT" "[OK] podman info succeeded after fix" "fix mode verifies podman info"
}

test_fix_force_restarts_machine_with_hung_api() {
  run_fixture7_fix_force hung
  assert_status "0" "$FIXTURE7_STATUS" "fix restarts a machine that reports running with a dead API"
  assert_contains "$FIXTURE7_OUTPUT" "reports running but its API does not respond" "fix detects stale running state"
  assert_contains "$FIXTURE7_OUTPUT" "[OK] Podman machine restarted" "fix restarts the hung machine"
}

test_fix_force_restarts_machine_with_short_tmpdir_when_socket_path_too_long() {
  run_fixture7_fix_force longtmp
  if [[ "$FIXTURE7_STATUS" != 0 ]]; then
    test_fail "fix completes when the socket path is too long" "$FIXTURE7_OUTPUT"
  fi
  test_pass "fix completes when the socket path is too long"
  assert_contains "$FIXTURE7_OUTPUT" "Podman socket path exceeds" "fix detects the too-long socket path"
  assert_contains "$FIXTURE7_OUTPUT" "[OK] Podman machine restarted with short TMPDIR ($FIXTURE7_SHORT_TMPDIR)" "fix restarts the machine under a short TMPDIR"
  assert_eq "$FIXTURE7_SHORT_TMPDIR" "$FIXTURE7_START_TMPDIR" "machine start receives the isolated short TMPDIR"
}

test_fix_force_skips_restart_when_socket_path_is_short() {
  run_fixture7_fix_force
  assert_contains "$FIXTURE7_OUTPUT" "[OK] Podman socket path is within the 100-byte unix socket limit" "short socket path needs no restart"
  assert_not_contains "$FIXTURE7_OUTPUT" "restarted with short TMPDIR" "no short-TMPDIR restart for a short path"
}

test_fix_refreshes_missing_stable_socket() {
  run_fixture7_fix_force
  assert_contains "$FIXTURE7_OUTPUT" "[OK] stable Podman socket refreshed" "fix refreshes a missing stable socket"
}

test_fix_force_recreates_low_memory_machine() {
  run_fixture8_fix_force_lowmem
  assert_status "0" "$FIXTURE8_STATUS" "podman_troubleshoot --fix --force completes successfully with a low-memory machine"
  assert_contains "$FIXTURE8_CALLS" "--disk-size 200" "recreated machine gets the default 200 GiB disk"
  assert_contains "$FIXTURE8_CALLS" "machine set --disk-size 200 podman-machine-default" "fix grows a disk smaller than wanted"
}

run_fixture_vm_aaaa_uncached() {
  local mode="$1"
  local work_dir="" stub_dir=""

  work_dir="$(mktemp -d)"
  stub_dir="$work_dir/stub-bin"
  make_stub_dir "$stub_dir"
  mkdir -p "$work_dir/home" "$work_dir/podman"

  setup_basic_podman_stub "$stub_dir"
  setup_common_stubs "$stub_dir"
  if [[ "$mode" == "broken" ]]; then
    # Wrap the stub: VM commands that query AAAA fail (gvproxy SERVFAIL).
    mv "$stub_dir/podman" "$stub_dir/podman.real"
    write_stub "$stub_dir/podman" '
if [[ "${1:-}" == machine && "${2:-}" == ssh && "${3:-}" == *AAAA* ]]; then exit 1; fi
exec "$(dirname "$0")/podman.real" "$@"
'
  fi
  if [[ "$mode" == "longsock" ]]; then
    mv "$stub_dir/podman" "$stub_dir/podman.real"
    write_stub "$stub_dir/podman" '
if [[ "${1:-}" == machine && "${2:-}" == inspect && "${4:-}" == --format ]]; then
  printf "/private/tmp/%0120d/podman/podman-machine-default-api.sock\n" 0
  exit 0
fi
exec "$(dirname "$0")/podman.real" "$@"
'
  fi
  if [[ "$mode" == "smalldisk" ]]; then
    mv "$stub_dir/podman" "$stub_dir/podman.real"
    write_stub "$stub_dir/podman" '
if [[ "${1:-}" == machine && "${2:-}" == inspect && "${5:-}" == *DiskSize* ]]; then echo 100; exit 0; fi
if [[ "${1:-}" == machine && "${2:-}" == ssh && "${3:-}" == "df -P /var" ]]; then
  printf "Filesystem 1024-blocks Used Available Capacity Mounted on\n/dev/vda4 100 95 5 95%% /var\n"
  exit 0
fi
exec "$(dirname "$0")/podman.real" "$@"
'
  fi
  local -a command=("$SCRIPT_UNDER_TEST")
  case "$mode" in
    broken) command=("$CHECK_RUNNER" check_vm_dns_and_registry) ;;
    longsock) command=("$CHECK_RUNNER" check_podman_socket_path_length) ;;
    smalldisk) command=("$CHECK_RUNNER" check_machine_disk) ;;
  esac
  write_fast_rootless_test_stub "$stub_dir/docker_socket_rootless_test"

  capture_command VMAAAA_OUTPUT VMAAAA_STATUS env \
    NO_COLOR=1 \
    HOME="$work_dir/home" \
    TMPDIR="$work_dir" \
    PATH="$stub_dir:$PATH" \
    PODMAN_TROUBLESHOOT_STABILITY_SLEEP_SECONDS=0 \
    PODMAN_TROUBLESHOOT_DOCKER_SOCK="$work_dir/home/docker.sock" \
    PODMAN_TROUBLESHOOT_DOCKER_SOCKET_TEST_BIN="$stub_dir/docker_socket_rootless_test" \
    bash --noprofile --norc -c 'cd "$1" && shift && "$@"' _ "$work_dir" "${command[@]}"

  rm -rf "$work_dir"
}

test_vm_aaaa_failure_is_reported_with_gvproxy_hint() {
  run_fixture_vm_aaaa broken
  assert_contains "$VMAAAA_OUTPUT" "[TROUBLESHOOT] VM resolver fails AAAA queries" "AAAA failure is surfaced as a troubleshooting issue"
  assert_contains "$VMAAAA_OUTPUT" "GODEBUG" "hint names the GODEBUG netdns cause"
}

test_small_full_disk_is_reported() {
  run_fixture_vm_aaaa smalldisk
  assert_contains "$VMAAAA_OUTPUT" "machine disk is 100GiB, smaller than the wanted 200GiB" "small disk is reported"
  assert_contains "$VMAAAA_OUTPUT" "VM disk is 95% full" "nearly full disk is reported"
}

test_long_socket_path_is_reported_with_tmpdir_hint() {
  run_fixture_vm_aaaa longsock
  assert_contains "$VMAAAA_OUTPUT" "[TROUBLESHOOT] Podman socket path is" "long socket path is surfaced as a troubleshooting issue"
  assert_contains "$VMAAAA_OUTPUT" "TMPDIR=/tmp docker compose" "hint shows the one-command TMPDIR workaround"
}

test_short_socket_path_is_reported_ok() {
  run_fixture_vm_aaaa healthy
  assert_contains "$VMAAAA_OUTPUT" "[OK] Podman socket path is within the 100-byte unix socket limit" "short socket path is reported ok"
}

test_vm_aaaa_success_is_reported_ok() {
  run_fixture_vm_aaaa healthy
  assert_contains "$VMAAAA_OUTPUT" "[OK] VM resolver answers AAAA queries" "healthy AAAA is reported ok"
  assert_not_contains "$VMAAAA_OUTPUT" "VM resolver fails AAAA" "healthy AAAA raises no issue"
}

test_global_docker_socket_check_uses_override_not_host_socket() {
  run_fixture_vm_aaaa healthy
  assert_contains "$VMAAAA_OUTPUT" "docker sock: " "global docker socket section is reported"
  assert_contains "$VMAAAA_OUTPUT" "/home/docker.sock" "inspected path is the test override inside the temp HOME"
  assert_contains "$VMAAAA_OUTPUT" "state: missing" "the missing override path is reported instead of the host socket state"
}

test_vm_clock_runtime_auth_and_pull_checks_run_against_stubs() {
  run_fixture_vm_aaaa healthy
  assert_contains "$VMAAAA_OUTPUT" "[OK] VM clock is in sync with host" "clock sync check runs against the stubbed VM clock"
  assert_contains "$VMAAAA_OUTPUT" "[OK] VM boot ID is readable" "VM runtime state check runs"
  assert_contains "$VMAAAA_OUTPUT" "no Docker auth override to inspect" "registry auth check runs against the temp HOME"
  assert_contains "$VMAAAA_OUTPUT" "[OK] \`podman pull docker.io/library/alpine:latest\`" "image pull check runs against the stub"
}

# <mode>: partition|filesystem (detect only), partitionfix, filesystemfix, partitiondeclined
run_fixture_var() { scenario_get run_fixture_var "$@"; }
run_fixture_var_uncached() {
  local mode="$1"
  local work_dir="" stub_dir="" layout="" flags=""

  work_dir="$(mktemp -d)"
  stub_dir="$work_dir/stub-bin"
  make_stub_dir "$stub_dir"
  mkdir -p "$work_dir/home" "$work_dir/podman"

  setup_basic_podman_stub "$stub_dir"
  setup_common_stubs "$stub_dir"
  write_fast_rootless_test_stub "$stub_dir/docker_socket_rootless_test"

  # 200GiB disk with a 99GiB partition, or a grown partition with the old filesystem.
  layout="yes 214748364800 106836246016 106678648832"
  [[ "$mode" != filesystem* ]] || layout="no 214748364800 214210428416 106678648832"
  [[ "$mode" != *fix ]] || flags="--fix --force"
  [[ "$mode" != *declined ]] || flags="--fix"

  mv "$stub_dir/podman" "$stub_dir/podman.real"
  write_stub "$stub_dir/podman" '
if [[ "${1:-}" == machine && "${2:-}" == ssh ]]; then
  printf "%s\n" "$3" >>"'"$work_dir"'/ssh-calls"
  case "$3" in
    *var-layout*) echo "var-layout /dev/vda4 /dev/vda 4 xfs '"$layout"'"; exit 0 ;;
    "df -P /var") printf "Filesystem 1024-blocks Used Available Capacity Mounted on\n/dev/vda4 100 99 1 99%% /var\n"; exit 0 ;;
    *xfs_growfs*) exit 0 ;;
  esac
fi
if [[ "${1:-}" == machine && "${5:-}" == "{{.ConnectionInfo.PodmanSocket.Path}}" ]]; then
  : >"'"$work_dir"'/api.sock"
  echo "'"$work_dir"'/api.sock"
  exit 0
fi
exec "$(dirname "$0")/podman.real" "$@"
'

  capture_command VAR_OUTPUT VAR_STATUS env \
    NO_COLOR=1 \
    HOME="$work_dir/home" \
    TMPDIR="$work_dir" \
    PATH="$stub_dir:$PATH" \
    PODMAN_TROUBLESHOOT_STABILITY_SLEEP_SECONDS=0 \
    PODMAN_TROUBLESHOOT_DOCKER_SOCK="$work_dir/home/docker.sock" \
    PODMAN_TROUBLESHOOT_DOCKER_SOCKET_TEST_BIN="$stub_dir/docker_socket_rootless_test" \
    bash --noprofile --norc -c "cd '$work_dir' && '$SCRIPT_UNDER_TEST' $flags </dev/null"

  # The probe itself mentions growpart --dry-run, so record only the grow commands.
  VAR_GROW_CALLS="$(grep '^sudo ' "$work_dir/ssh-calls" || true)"
  rm -rf "$work_dir"
}

test_small_var_partition_is_reported_without_changes() {
  run_fixture_var partition
  assert_contains "$VAR_OUTPUT" "/var partition /dev/vda4 is 99GiB on a 200GiB disk" "partition smaller than the disk is reported"
  assert_contains "$VAR_OUTPUT" "podman machine ssh 'sudo growpart /dev/vda 4 && sudo xfs_growfs /var'" "fix command is printed"
  assert_contains "$VAR_OUTPUT" "VM disk is 99% full" "low free space is reported"
  assert_eq "" "$VAR_GROW_CALLS" "detect mode grows nothing"
}

test_small_var_filesystem_is_reported_without_changes() {
  run_fixture_var filesystem
  assert_contains "$VAR_OUTPUT" "/var filesystem is 99GiB on a 199GiB partition" "filesystem smaller than its partition is reported"
  assert_eq "" "$VAR_GROW_CALLS" "detect mode grows nothing"
}

test_fix_grows_var_partition_and_filesystem() {
  run_fixture_var partitionfix
  assert_status "0" "$VAR_STATUS" "--fix --force completes"
  assert_contains "$VAR_OUTPUT" "[OK] /var grown to fill the VM disk" "--fix reports the growth"
  assert_eq "sudo growpart /dev/vda 4 && sudo xfs_growfs /var" "$VAR_GROW_CALLS" "--fix grows partition then filesystem"
}

test_fix_grows_only_filesystem_when_partition_is_full_size() {
  run_fixture_var filesystemfix
  assert_status "0" "$VAR_STATUS" "--fix --force completes"
  assert_eq "sudo xfs_growfs /var" "$VAR_GROW_CALLS" "--fix skips growpart"
}

test_fix_does_not_grow_var_without_confirmation() {
  run_fixture_var partitiondeclined
  assert_contains "$VAR_OUTPUT" "skipping: grow /var inside the VM" "--fix asks before growing"
  assert_eq "" "$VAR_GROW_CALLS" "unconfirmed --fix grows nothing"
}

test_default_run_executes_every_section() {
  run_fixture_vm_aaaa healthy
  local section=""
  for section in "Podman Socket Connection" "Machine Log Health" "Docker Socket Rootless Test" \
    "Rootless Privileged Port Policy" "Rootless Container HTTPS Egress" "Machine Stability After Start"; do
    assert_contains "$VMAAAA_OUTPUT" "== $section ==" "default run includes the $section section"
  done

  # Checks that other tests call directly must still be part of a real run.
  local run_main_body="" check=""
  run_main_body="$(sed -n '/^run_main()/,/^}/p' "$SCRIPT_UNDER_TEST")"
  for check in check_machine_log_health check_docker_socket_rootless check_rootless_privileged_port_policy \
    check_podman_machine_running_state check_local_client_versions check_vm_registry_ips \
    check_vm_dns_and_registry check_podman_socket_path_length check_machine_disk; do
    assert_contains "$run_main_body" "$check" "run_main calls $check"
  done
}

if (( $# == 0 )); then
  # The full run is the slowest scenario, so it starts first.
  scenario_start run_fixture_vm_aaaa healthy
  for mode in partition filesystem partitionfix filesystemfix partitiondeclined; do
    scenario_start run_fixture_var "$mode"
  done
  scenario_start run_fixture1_log_health_healthy
  scenario_start run_fixture2_log_health_journald
  scenario_start run_fixture3_log_health_emergency
  scenario_start run_fixture4_port389_blocked
  scenario_start run_fixture5_starting_machine
  scenario_start run_fixture6_verbose
  scenario_start run_fixture7_fix_force
  scenario_start run_fixture7_fix_force hung
  scenario_start run_fixture7_fix_force longtmp
  scenario_start run_fixture8_fix_force_lowmem
  scenario_start run_fixture_vm_aaaa broken
  scenario_start run_fixture_vm_aaaa longsock
  scenario_start run_fixture_vm_aaaa smalldisk
fi

run_tests "$@"

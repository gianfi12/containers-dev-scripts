#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
IMAGE_PATH="${IMAGE_PATH:-$ROOT_DIR/images/dev.sif}"
PROFILE_BIND_SOURCE="${PROFILE_BIND_SOURCE:-$ROOT_DIR/support/90-apptainer-dev-base.sh}"
PROFILE_BIND_TARGET="/etc/profile.d/90-apptainer-dev-base.sh"
DEV_MOUNT_TARGET="${DEV_MOUNT_TARGET:-/mnt/dev}"
STATE_DIR=""
NO_SSH_AGENT=1
NO_GRAPHICS=1
INSTANCE_NAME=""
module_chain_paths=()
spack_chain_tree=""
apptainer_args=()
. "$ROOT_DIR/bin/runtime-common.sh"

CONTAINER_CLI="${CONTAINER_CLI:-}"
if [[ -z "$CONTAINER_CLI" ]]; then
  if command -v apptainer >/dev/null 2>&1; then
    CONTAINER_CLI=apptainer
  elif command -v singularity >/dev/null 2>&1; then
    CONTAINER_CLI=singularity
  else
    echo "Error: neither 'apptainer' nor 'singularity' found in PATH." >&2
    exit 1
  fi
fi

usage() {
  cat <<EOF
Usage:
  $(basename "$0") --instance NAME [--mount-state DIR] [options] [apptainer-flags...]

Options:
  --instance NAME      Name of the persistent instance.
  --mount-state DIR    Optional persistent state root mounted at $DEV_MOUNT_TARGET.
  --image PATH         Base SIF image.
  --module-chain DIR   Add a host modulefile directory (repeatable).
  --spack-chain DIR    Add a host Spack install tree as an upstream.
  --ssh-agent          Forward the host SSH_AUTH_SOCK (disabled by default).
  --graphics           Forward Wayland/X11 sockets and display variables (disabled by default).
  --no-ssh-agent       Keep SSH agent forwarding disabled.
  --no-graphics        Keep graphics forwarding disabled.
  --help               Show this help.

Any additional arguments are passed unchanged to the container runtime.
EOF
}

print_command() {
  printf '+' >&2
  for arg in "$@"; do printf ' %q' "$arg" >&2; done
  printf '\n' >&2
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h) usage; exit 0 ;;
    --instance) INSTANCE_NAME="$2"; shift 2 ;;
    --mount-state) STATE_DIR="$2"; shift 2 ;;
    --image) IMAGE_PATH="$2"; shift 2 ;;
    --module-chain)
      [[ $# -ge 2 ]] || { echo "--module-chain requires a directory." >&2; exit 2; }
      module_chain_paths+=("$2")
      shift 2
      ;;
    --spack-chain)
      [[ $# -ge 2 ]] || { echo "--spack-chain requires an install tree." >&2; exit 2; }
      [[ -z "$spack_chain_tree" ]] || { echo "Only one --spack-chain may be specified." >&2; exit 2; }
      spack_chain_tree="$2"
      shift 2
      ;;
    --ssh-agent) NO_SSH_AGENT=0; shift ;;
    --graphics) NO_GRAPHICS=0; shift ;;
    --no-ssh-agent) NO_SSH_AGENT=1; shift ;;
    --no-graphics) NO_GRAPHICS=1; shift ;;
    *) apptainer_args+=("$1"); shift ;;
  esac
done

[[ -n "$INSTANCE_NAME" ]] || { echo "Missing --instance NAME" >&2; usage >&2; exit 2; }
[[ "$INSTANCE_NAME" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] || { echo "Invalid instance name: $INSTANCE_NAME" >&2; exit 2; }
[[ -f "$IMAGE_PATH" ]] || { echo "Portable base image not found: $IMAGE_PATH" >&2; exit 1; }

if [[ ${#module_chain_paths[@]} -gt 0 || -n "$spack_chain_tree" ]]; then
  [[ -n "$STATE_DIR" ]] || { echo "--module-chain and --spack-chain require --mount-state." >&2; exit 2; }
  for module_dir in "${module_chain_paths[@]}"; do
    [[ -d "$module_dir" ]] || { echo "Modulefile directory not found: $module_dir" >&2; exit 2; }
    [[ "$module_dir" != *:* && "$module_dir" != *$'\n'* ]] || { echo "Modulefile paths cannot contain colons or newlines: $module_dir" >&2; exit 2; }
  done
  if [[ -n "$spack_chain_tree" ]]; then
    [[ -d "$spack_chain_tree/.spack-db" ]] || { echo "Spack install tree or database not found: $spack_chain_tree/.spack-db" >&2; exit 2; }
    [[ "$spack_chain_tree" != *:* && "$spack_chain_tree" != *$'\n'* ]] || { echo "Spack paths cannot contain colons or newlines: $spack_chain_tree" >&2; exit 2; }
  fi
fi

runtime_dir="/run/user/$(id -u)"
CONTAINER_XDG_RUNTIME_DIR="$runtime_dir"

if "$CONTAINER_CLI" instance list 2>/dev/null | awk 'NR > 1 {print $1}' | grep -Fxq "$INSTANCE_NAME"; then
  echo "Apptainer instance already exists: $INSTANCE_NAME" >&2
  exit 1
fi

strip_host_container_env_overrides
append_common_runtime_args

apptainer_args+=(--scratch "$runtime_dir")
apptainer_args+=(--env "XDG_RUNTIME_DIR=$runtime_dir")
apptainer_args+=(--env "DBUS_SESSION_BUS_ADDRESS=unix:path=$runtime_dir/bus")
apptainer_args+=(--env "APPTAINER_DEV_RUNTIME_DIR=$runtime_dir")
cmd=("$CONTAINER_CLI" instance start "${apptainer_args[@]}" "$IMAGE_PATH" "$INSTANCE_NAME")
print_command "${cmd[@]}"
"${cmd[@]}"

if [[ -n "$STATE_DIR" ]]; then
  chain_config_dir="$STATE_DIR/.instances/$INSTANCE_NAME"
  mkdir -p "$chain_config_dir"
  chmod 700 "$STATE_DIR/.instances" "$chain_config_dir"
  printf '%s\n' "${module_chain_paths[@]}" >"$chain_config_dir/module-chain.paths"
  printf '%s\n' "$spack_chain_tree" >"$chain_config_dir/spack-chain.path"
  chmod 600 "$chain_config_dir/module-chain.paths" "$chain_config_dir/spack-chain.path"
fi

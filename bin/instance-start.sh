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
MINIMAL_STATE=0
INSTANCE_NAME=""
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
  --minimal-state      Create only state directories; skip host-side downloads and setup.
  --image PATH         Base SIF image.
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
    --ssh-agent) NO_SSH_AGENT=0; shift ;;
    --graphics) NO_GRAPHICS=0; shift ;;
    --no-ssh-agent) NO_SSH_AGENT=1; shift ;;
    --no-graphics) NO_GRAPHICS=1; shift ;;
    --minimal-state) MINIMAL_STATE=1; shift ;;
    *) apptainer_args+=("$1"); shift ;;
  esac
done

[[ -n "$INSTANCE_NAME" ]] || { echo "Missing --instance NAME" >&2; usage >&2; exit 2; }
[[ -f "$IMAGE_PATH" ]] || { echo "Portable base image not found: $IMAGE_PATH" >&2; exit 1; }

runtime_dir="/run/user/$(id -u)"
CONTAINER_XDG_RUNTIME_DIR="$runtime_dir"

if "$CONTAINER_CLI" instance list 2>/dev/null | awk 'NR > 1 {print $1}' | grep -Fxq "$INSTANCE_NAME"; then
  echo "Apptainer instance already exists: $INSTANCE_NAME" >&2
  exit 1
fi

NO_STATE_INIT="$MINIMAL_STATE"
append_common_runtime_args

apptainer_args+=(--scratch "$runtime_dir")
apptainer_args+=(--env "XDG_RUNTIME_DIR=$runtime_dir")
apptainer_args+=(--env "DBUS_SESSION_BUS_ADDRESS=unix:path=$runtime_dir/bus")
apptainer_args+=(--env "APPTAINER_DEV_RUNTIME_DIR=$runtime_dir")
cmd=("$CONTAINER_CLI" instance start "${apptainer_args[@]}" "$IMAGE_PATH" "$INSTANCE_NAME")
print_command "${cmd[@]}"
exec "${cmd[@]}"

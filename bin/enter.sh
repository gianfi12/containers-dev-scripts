#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
IMAGE_PATH="${IMAGE_PATH:-$ROOT_DIR/images/dev.sif}"
. "$ROOT_DIR/bin/runtime-common.sh"

CONTAINER_CLI="${CONTAINER_CLI:-}"
if [[ -z "$CONTAINER_CLI" ]]; then
  if command -v apptainer >/dev/null 2>&1; then
    CONTAINER_CLI="apptainer"
  elif command -v singularity >/dev/null 2>&1; then
    CONTAINER_CLI="singularity"
  else
    echo "Error: neither 'apptainer' nor 'singularity' found in PATH." >&2
    exit 1
  fi
fi

DEV_MOUNT_TARGET="${DEV_MOUNT_TARGET:-/mnt/dev}"
PROFILE_BIND_SOURCE="${PROFILE_BIND_SOURCE:-$ROOT_DIR/support/90-apptainer-dev-base.sh}"
PROFILE_BIND_TARGET="/etc/profile.d/90-apptainer-dev-base.sh"
STATE_DIR=""
NO_SSH_AGENT=1
NO_GRAPHICS=1
INSTANCE_NAME=""
module_chain_paths=()
spack_chain_tree=""

usage() {
  cat <<EOF
Usage:
  $(basename "$0") [--mount-state DIR] [options] [apptainer-flags...] [-- command...]

Options:
  --image PATH          Use a different base SIF image.
  --mount-state DIR    Optional persistent home and Spack state root.
  --module-chain DIR  Add a host modulefile directory at the same container path (repeatable).
  --spack-chain DIR   Add a host Spack install tree as an upstream at the same container path.
  --ssh-agent          Forward the host SSH_AUTH_SOCK (disabled by default).
  --graphics           Forward Wayland/X11 sockets and display variables (disabled by default).
  --no-ssh-agent       Keep SSH agent forwarding disabled.
  --no-graphics        Keep graphics forwarding disabled.
  --instance NAME      Execute in an existing Apptainer instance.
  --bind, -B SRC[:DST] Bind mount host directories inside the container.
  --help               Show this help.

Examples:
  $(basename "$0") --mount-state "\$PWD/mounts/fedora"
  $(basename "$0") --mount-state "\$PWD/mounts/fedora" --bind "\$PWD/project:/workspace" --pwd /workspace
  $(basename "$0") --mount-state "\$PWD/mounts/fedora" -B /hs/work0:/hs/work0
  $(basename "$0") --mount-state "\$PWD/mount" --bind /host/spack:/host/spack \\
    --module-chain /host/spack-modules/linux-zen3 --spack-chain /host/spack/opt/spack
  $(basename "$0") --mount-state "\$PWD/mounts/fedora" -- bash -lc 'spack find'
  $(basename "$0") --instance hpc-dev

Notes:
  Unknown flags and --bind/-B options are forwarded directly to the container runtime.
  With --mount-state, the container home persists under DIR/home/USER.
  Without --mount-state, no host home or Spack state is mounted; shell changes are temporary.
  Host directories are mounted only when explicitly requested with --bind/-B.
  Use \`--\` before a container command.
EOF
}

apptainer_args=()
container_cmd=()

print_command() {
  printf '+' >&2
  for arg in "$@"; do
    printf ' %q' "$arg" >&2
  done
  printf '\n' >&2
}

while [[ $# -gt 0 ]]; do
  case "$1" in
  --help)
    usage
    exit 0
    ;;
  --image)
    IMAGE_PATH="$2"
    shift 2
    ;;
  --mount-state)
    STATE_DIR="$2"
    shift 2
    ;;
  --module-chain)
    [[ $# -ge 2 ]] || { echo "--module-chain requires a directory." >&2; exit 2; }
    module_chain_paths+=("$2")
    shift 2
    ;;
  --spack-chain)
    [[ $# -ge 2 ]] || { echo "--spack-chain requires an install tree." >&2; exit 2; }
    if [[ -n "$spack_chain_tree" ]]; then
      echo "Only one --spack-chain may be specified." >&2
      exit 2
    fi
    spack_chain_tree="$2"
    shift 2
    ;;
  --ssh-agent)
    NO_SSH_AGENT=0
    shift
    ;;
  --graphics)
    NO_GRAPHICS=0
    shift
    ;;
  --no-ssh-agent)
    NO_SSH_AGENT=1
    shift
    ;;
  --no-graphics)
    NO_GRAPHICS=1
    shift
    ;;
  --instance)
    INSTANCE_NAME="$2"
    shift 2
    ;;
  --)
    shift
    container_cmd=("$@")
    break
    ;;
  *)
    apptainer_args+=("$1")
    shift
    ;;
  esac
done

if [[ -n "$INSTANCE_NAME" && ! "$INSTANCE_NAME" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]]; then
  echo "Invalid instance name: $INSTANCE_NAME" >&2
  exit 2
fi

if [[ ${#module_chain_paths[@]} -gt 0 || -n "$spack_chain_tree" ]]; then
  [[ -n "$STATE_DIR" ]] || { echo "--module-chain and --spack-chain require --mount-state." >&2; exit 2; }
  for module_dir in "${module_chain_paths[@]}"; do
    [[ -d "$module_dir" ]] || { echo "Modulefile directory not found: $module_dir" >&2; exit 2; }
    [[ "$module_dir" != *:* ]] || { echo "Modulefile paths cannot contain a colon: $module_dir" >&2; exit 2; }
  done
  if [[ -n "$spack_chain_tree" ]]; then
    [[ -d "$spack_chain_tree/.spack-db" ]] || { echo "Spack install tree or database not found: $spack_chain_tree/.spack-db" >&2; exit 2; }
    [[ "$spack_chain_tree" != *:* ]] || { echo "Spack paths cannot contain a colon: $spack_chain_tree" >&2; exit 2; }
  fi
fi

if [[ -n "$INSTANCE_NAME" && ${#module_chain_paths[@]} -eq 0 && -z "$spack_chain_tree" && -n "$STATE_DIR" ]]; then
  chain_config_dir="$STATE_DIR/.instances/$INSTANCE_NAME"
  if [[ -f "$chain_config_dir/module-chain.paths" ]]; then
    while IFS= read -r module_dir; do
      [[ -n "$module_dir" ]] && module_chain_paths+=("$module_dir")
    done <"$chain_config_dir/module-chain.paths"
  fi
  if [[ -f "$chain_config_dir/spack-chain.path" ]]; then
    IFS= read -r spack_chain_tree <"$chain_config_dir/spack-chain.path" || true
  fi
  for module_dir in "${module_chain_paths[@]}"; do
    [[ -d "$module_dir" ]] || { echo "Modulefile directory not found: $module_dir" >&2; exit 2; }
  done
  if [[ -n "$spack_chain_tree" ]]; then
    [[ -d "$spack_chain_tree/.spack-db" ]] || { echo "Spack install tree or database not found: $spack_chain_tree/.spack-db" >&2; exit 2; }
  fi
fi

chain_env_args=()
if [[ ${#module_chain_paths[@]} -gt 0 ]]; then
  module_chain_value="$(IFS=:; printf '%s' "${module_chain_paths[*]}")"
  chain_env_args+=(--env "APPTAINER_DEV_MODULE_CHAIN_PATHS=$module_chain_value")
fi
if [[ -n "$spack_chain_tree" ]]; then
  chain_env_args+=(--env "APPTAINER_DEV_SPACK_CHAIN_TREE=$spack_chain_tree")
fi

[[ -f "$IMAGE_PATH" ]] || {
  echo "Portable base image not found: $IMAGE_PATH" >&2
  echo "Run bin/build.sh first." >&2
  exit 1
}

if [[ -n "$INSTANCE_NAME" ]]; then
  if [[ ${#apptainer_args[@]} -gt 0 ]]; then
    echo "Runtime flags such as --bind must be passed to instance-start.sh; mounts cannot be added to an existing instance." >&2
    exit 2
  fi
  if ! "$CONTAINER_CLI" instance list 2>/dev/null | awk 'NR > 1 {print $1}' | grep -Fxq "$INSTANCE_NAME"; then
    echo "Apptainer instance not found: $INSTANCE_NAME" >&2
    exit 1
  fi
  # The instance already owns its mounts. Only pass the private runtime
  # environment and the command; host runtime sockets are not rebound here.
  instance_runtime="/run/user/$(id -u)"
  set_instance_env_isolation_args
  instance_args=(
    "${INSTANCE_ENV_ISOLATION_ARGS[@]}"
    "${chain_env_args[@]}"
    --env "APPTAINER_DEV_MOUNT=$DEV_MOUNT_TARGET"
    --env "APPTAINER_DEV_STATE_DIR=$DEV_MOUNT_TARGET/spack"
    --env "XDG_CONFIG_HOME=/home/$(id -un)/.config"
    --env "XDG_DATA_HOME=$DEV_MOUNT_TARGET/.local/share"
    --env "XDG_STATE_HOME=$DEV_MOUNT_TARGET/.local/state"
    --env "XDG_CACHE_HOME=$DEV_MOUNT_TARGET/.cache"
    --env "XDG_RUNTIME_DIR=$instance_runtime"
    --env "DBUS_SESSION_BUS_ADDRESS=unix:path=$instance_runtime/bus"
    --env "SHELL=${SHELL:-/bin/bash}"
    --env "TERM=${TERM:-xterm-256color}"
  )
  if [[ -n "${COLORTERM:-}" ]]; then
    instance_args+=(--env "COLORTERM=$COLORTERM")
  fi
  if [[ "$NO_SSH_AGENT" -eq 0 && -S "${SSH_AUTH_SOCK:-}" ]]; then
    instance_args+=(--env SSH_AUTH_SOCK=/tmp/apptainer-dev-ssh-agent.sock)
  fi
  instance_graphics_session_type=""
  if [[ "$NO_GRAPHICS" -eq 0 && -n "${WAYLAND_DISPLAY:-}" && -n "${XDG_RUNTIME_DIR:-}" ]]; then
    instance_wayland_socket="$WAYLAND_DISPLAY"
    if [[ "$WAYLAND_DISPLAY" != /* ]]; then
      instance_wayland_socket="$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY"
    fi
    if [[ -S "$instance_wayland_socket" ]]; then
      instance_args+=(--env "WAYLAND_DISPLAY=$(basename "$instance_wayland_socket")")
      instance_graphics_session_type="wayland"
    fi
  fi
  if [[ "$NO_GRAPHICS" -eq 0 && -n "${DISPLAY:-}" ]]; then
    instance_args+=(--env "DISPLAY=$DISPLAY")
    [[ -n "$instance_graphics_session_type" ]] || instance_graphics_session_type="x11"
  fi
  if [[ "$NO_GRAPHICS" -eq 0 && -n "${XAUTHORITY:-}" && -r "$XAUTHORITY" ]]; then
    instance_args+=(--env "XAUTHORITY=$XAUTHORITY")
  fi
  if [[ -n "$instance_graphics_session_type" ]]; then
    instance_args+=(--env "XDG_SESSION_TYPE=$instance_graphics_session_type")
  fi
  if [[ ${#container_cmd[@]} -gt 0 ]]; then
    print_command "$CONTAINER_CLI" exec "${instance_args[@]}" "instance://$INSTANCE_NAME" \
      /usr/local/bin/dev-shell "${container_cmd[@]}"
    exec "$CONTAINER_CLI" exec "${instance_args[@]}" "instance://$INSTANCE_NAME" \
      /usr/local/bin/dev-shell "${container_cmd[@]}"
  fi
  print_command "$CONTAINER_CLI" exec "${instance_args[@]}" "instance://$INSTANCE_NAME" /usr/local/bin/dev-shell
  exec "$CONTAINER_CLI" exec "${instance_args[@]}" "instance://$INSTANCE_NAME" /usr/local/bin/dev-shell
fi

# Apptainer creates this private scratch directory for the container runtime.
CONTAINER_XDG_RUNTIME_DIR="/tmp/apptainer-dev-runtime"
apptainer_args+=(--scratch "$CONTAINER_XDG_RUNTIME_DIR")
apptainer_args+=(--env "APPTAINER_DEV_RUNTIME_DIR=$CONTAINER_XDG_RUNTIME_DIR")

strip_host_container_env_overrides
append_common_runtime_args
apptainer_args+=("${chain_env_args[@]}")

if [[ ${#container_cmd[@]} -gt 0 ]]; then
  print_command "$CONTAINER_CLI" exec "${apptainer_args[@]}" "$IMAGE_PATH" \
    /usr/local/bin/dev-shell "${container_cmd[@]}"
  exec "$CONTAINER_CLI" exec "${apptainer_args[@]}" "$IMAGE_PATH" \
    /usr/local/bin/dev-shell "${container_cmd[@]}"
fi

print_command "$CONTAINER_CLI" run "${apptainer_args[@]}" "$IMAGE_PATH"
exec "$CONTAINER_CLI" run "${apptainer_args[@]}" "$IMAGE_PATH"

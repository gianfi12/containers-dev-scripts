# envs

Portable Apptainer development environment.

Top-level structure:

- `bin/`: build, entry, and Spack bootstrap wrappers
- `defs/`: Apptainer definition files
- `images/`: local SIF images, ignored by git
- `mounts/`: local writable mount roots, ignored by git except `.gitkeep`
- `support/`: host-side profile snippets bound into containers by wrappers

## Recommended Workflow

Build the base image:

```bash
cd /home/gaccordi/envs
./bin/build.sh
```

Create and initialize a writable mount root:

```bash
./bin/bootstrap-spack.sh --mount-state "$PWD/mounts/fedora"
```

Initialize the persistent shell configuration explicitly before first entry:

```bash
bash ./bin/state-init.sh "$PWD/mounts/fedora"
```

Enter the container:

```bash
./bin/enter.sh --mount-state "$PWD/mounts/fedora"
```

Run one command inside the container:

```bash
./bin/enter.sh --mount-state "$PWD/mounts/fedora" -- bash -lc 'spack find'
```

The wrapper prints the exact `apptainer` command before executing it.

Host environment variables are isolated by default. SSH agent and graphics
forwarding are off unless requested with `--ssh-agent` and `--graphics`.
Only the selected socket and the wrapper's explicit runtime variables enter
the container.

The container starts a private D-Bus session and a local GNOME Keyring. The
keyring data is stored under `.local/share/keyrings` in the state mount and is
not connected to the host keyring. Unlock it manually when needed:

```bash
keyring-unlock
```

Inside the container, `keyring-unlock` starts GNOME Keyring and lets it prompt
for the password. On first use, the password you enter creates the persistent
local keyring; after an instance restart, run the same command again.

With `--mount-state`, the wrapper always stores the container user's home at
`DIR/home/$USER` and mounts it as `/home/$USER`. The host home is not mounted
automatically. Mount a host directory only when needed with `--bind`.

Run `state-init.sh` explicitly to initialize the persistent home with Oh My
Bash, Oh My Zsh, Oh My Fish, Oh My Tmux, LazyVim, and fzf integrations. It
checks out pinned commits and does not execute downloaded installers on the
host. Starship is installed in the image and provides the same prompt across
Bash, Zsh, and Fish. fzf key bindings are enabled by default in all three
shells; inside tmux they use fzf's popup integration.

The image includes Kitty's terminfo entry for terminal detection. Shell key
bindings and tmux settings do not assume a specific terminal.

```bash
bash ./bin/state-init.sh "$PWD/mounts/fedora"
```

`fish --no-config` deliberately skips the user configuration and its fzf
bindings. Start Fish normally to load the persistent container configuration.

### Quick trial using Fish

Run these commands on the machine where Apptainer is installed. If you connect
to it over SSH and want to forward the SSH agent or X11 graphics, enable those
features in your SSH connection. For example:

```fish
ssh -A -X user@host
```

You can enter without running either `state-init.sh` or
`bootstrap-spack.sh`. `--mount-state` is also optional; use it when you want a
persistent container home and writable Spack state. Without it, changes made
inside the container are temporary.

The shortest Fish entry, using the default image path, is:

```fish
cd ~/repo/containers-dev-scripts
bash bin/enter.sh -- fish -l
```

Build an image only if the selected SIF does not exist or you need changes
from the current definition:

```fish
bash bin/build.sh  # optional; creates images/dev.sif
```

To keep a persistent home and Spack state, choose a state directory. These two
initialization commands are optional for entering and can be run later:

```fish
set STATE /tmp/dev-state-$USER

bash bin/state-init.sh "$STATE"  # optional: installs shell/editor configuration
bash bin/bootstrap-spack.sh --mount-state "$STATE"  # optional: installs default Spack packages
```

If you skip `state-init.sh` but pass `--mount-state`, `enter.sh` prints a
reminder and still enters. Without `bootstrap-spack.sh`, Spack is available
from the image, but the state does not yet have the default installed packages
(`environment-modules` and `zlib`).

Enter with the persistent state. The image argument, SSH forwarding, graphics
forwarding, and explicit Fish command are optional; omit the flags or command
you do not need. `--mount-state` is what enables the persistent home/state:

```fish
bash bin/enter.sh \
  --image "$PWD/images/dev.sif" \
  --mount-state "$STATE" \
  --ssh-agent \
  --graphics \
  -- fish -l
```

To work on a project, bind its path from the host into the container (optional):

```fish
bash bin/enter.sh \
  --image "$PWD/images/dev.sif" \
  --mount-state "$STATE" \
  --ssh-agent \
  --graphics \
  --bind "$HOME/repo/muDock:/workspace" \
  --pwd /workspace \
  -- fish -l
```

Try these commands inside the container:

```fish
spack find
spack add hdf5
spack install

keyring-unlock
ssh-add -l
```

`--ssh-agent` works when the agent is available on the Linux host through SSH
agent forwarding. `--graphics` forwards the display variables and sockets
available in the session; X11 forwarding also requires a working X server on
the SSH client. The state under `/tmp` is temporary and may be removed by
cleanup or at reboot. Use a directory under `$HOME` for state you want to keep.

## Raw Apptainer Command

The wrapper is preferred, but the equivalent shape is:

```bash
apptainer run \
  --cleanenv \
  --home "$PWD/mounts/fedora/home/$USER:/home/$USER" \
  --bind "$PWD/mounts/fedora:/mnt/dev" \
  --bind "$PWD/mounts/fedora/.module:/home/$USER/.module" \
  --env APPTAINER_DEV_MOUNT=/mnt/dev \
  --env APPTAINER_DEV_STATE_DIR=/mnt/dev/spack \
  ./images/dev.sif
```

`enter.sh` uses the persistent state home at `/home/$USER`. Host directories are mounted only when explicitly requested. If you want a project mounted at `/workspace`, pass it explicitly:

```bash
./bin/enter.sh --mount-state "$PWD/mounts/fedora" \
  --bind "$PWD/my-project:/workspace" \
  --pwd /workspace
```

## Spack Model

The base image contains Spack at `/opt/spack`. The writable mount stores everything that grows or changes:

```text
mounts/fedora/
  spack/
    store/
    modules/
    environments/
    config/
    cache/
    stage/
  venvs/
  work/
  scratch/
  opt/
  .module/
  home/$USER/            # persistent container home and shell/tool configs
```

Inside the container this becomes:

```text
/opt/spack
/mnt/dev/spack
/mnt/dev/venvs
/mnt/dev/work
/mnt/dev/scratch
/mnt/dev/opt
```

The profile sets:

```bash
SPACK_ROOT=/opt/spack
SPACK_ENV_DIR=/mnt/dev/spack/environments/default
SPACK_MODULE_ROOT=/mnt/dev/spack/modules
SPACK_USER_CONFIG_PATH=/mnt/dev/spack/config
SPACK_USER_CACHE_PATH=/mnt/dev/spack/cache
APPTAINER_DEV_VENVS=/mnt/dev/venvs
```

`dev-bootstrap-spack-state` configures Tcl module generation automatically and keeps implicit dependency modules visible in `module avail`. After `spack install`, refresh modules manually if needed:

```bash
spack module tcl refresh -y
module avail
module save default
```

### Temporarily chain HPC modules or Spack

The shell profiles provide `module_chain DIR`, `spack_chain INSTALL_TREE`, and `spack_unchain`. `module_chain` adds a modulefile directory to the current Environment Modules search path. `spack_chain` keeps the image's `/opt/spack` active and registers one installed Spack store as an upstream, so `spack find` sees its packages and concretization can reuse them. It copies the current Spack config to a temporary directory before adding the upstream; it does not modify the persistent config under `/mnt/dev`. Only one upstream can be active through these helper functions: call `spack_unchain` before selecting another. `spack_unchain` restores the original config for that shell.

`bin/enter.sh` can apply both chains automatically at shell startup. Bind each host path at the same container path, then pass the paths to the chain flags. Repeat `--module-chain` for each modulefile directory; pass one `--spack-chain` install tree:

```bash
bin/enter.sh --image images/base-keyring.sif --mount-state "$PWD/mount" \
  --bind "$HOME/spack-lab/spack/opt/spack:$HOME/spack-lab/spack/opt/spack" \
  --bind "$HOME/.local/share/spack/modules:$HOME/.local/share/spack/modules" \
  --bind "$HOME/spack-lab/bootstrap/root:$HOME/spack-lab/bootstrap/root" \
  --module-chain "$HOME/.local/share/spack/modules/linux-cachyosrolling-x86_64" \
  --module-chain "$HOME/.local/share/spack/modules/linux-cachyosrolling-zen3" \
  --spack-chain "$HOME/spack-lab/spack/opt/spack" -- zsh -l
```

The modulefile directories and Spack install tree must be visible at those same paths inside the container. Modulefiles may also refer to other host prefixes; bind those separately, as in the `bootstrap/root` example above. The chain options require `--mount-state` so the shell has Spack and Environment Modules initialized.

For a local test, use the installed store in `mount/spack/store` as the upstream. Give the container a small separate state directory and move it away from `/mnt/dev`, so the existing store can be mounted at the path recorded in its database:

```bash
test_state="$(mktemp -d /tmp/hpc-chain-state.XXXXXX)"
mkdir -p "$test_state/home/$USER/.config/nvim"
touch "$test_state/home/$USER/.config/nvim/init.lua"
DEV_MOUNT_TARGET=/mnt/dev-test ./bin/enter.sh \
  --image "$PWD/images/dev.sif" \
  --mount-state "$test_state" \
  --bind "$PWD/mount/spack/store:/mnt/dev/spack/store" \
  --bind "$PWD/mount/spack/modules:/mnt/dev/spack/modules" \
  --bind "$PWD/examples/hpc-chain:$PWD/examples/hpc-chain" \
  --pwd "$PWD" \
  -- zsh -l
```

In Bash or Zsh, try:

```bash
module_chain "$PWD/examples/hpc-chain/modulefiles"
module avail demo
module load demo/1.0
hpc-chain-demo

spack_chain /mnt/dev/spack/store
spack config get upstreams
spack find zlib
spack_unchain
```

For Fish, use the same commands after entering with `-- fish`. The demo modulefile is real Tcl for Environment Modules and adds a small executable to `PATH`. The Spack test uses the real store already present in `mount/spack/store`, so `spack find zlib` checks discovery of actual installed packages.

For real HPC installations, preserving the host path is the safest default when modulefiles contain absolute paths: bind each required directory to the same path in the container, then pass that path to the function. Modulefiles may refer to additional software directories, which must also be bound at their expected paths. Avoid binding the cluster's entire `/opt` over the container's `/opt`, because that hides the image's `/opt/spack`; bind only the specific cluster directories needed.

## Python Venvs

Use `/mnt/dev/venvs` for persistent virtualenvs:

```bash
python3 -m venv /mnt/dev/venvs/project-a
source /mnt/dev/venvs/project-a/bin/activate
python -m pip install -U pip
```

If you want the venv tied to a Spack-managed Python stack:

```bash
spack add python
spack install
spack load python
python -m venv /mnt/dev/venvs/project-a-spack-python
```

Best practice is one venv per project and per major Python stack. If the Spack Python/compiler stack changes significantly, recreate the venv instead of trying to repair it in place.

## Mount Folder Best Practices

The wrappers create this structure automatically when you pass `--mount-state DIR` to either `enter.sh` or `bootstrap-spack.sh`:

```text
DIR/
  spack/
  venvs/
  work/
  scratch/
  opt/
  .module/
```

Use the folders like this:

- `spack/`: Spack store, config, environments, modulefiles, cache, and build stage. Do not put project source trees here.
- `venvs/`: Python virtual environments. Keep them outside project folders so they are easy to remove and recreate.
- `work/`: Git repositories, project source trees, notebooks, and active development folders.
- `scratch/`: temporary build outputs, downloaded datasets, and disposable large files.
- `opt/`: manually installed tools that are not managed by Spack or the base image.
- `.module/`: saved environment-module collections, used by `module save`.

Example project layout:

```text
/mnt/dev/work/rdkit-notebooks/
/mnt/dev/venvs/rdkit-notebooks-py312/
/mnt/dev/scratch/rdkit-notebooks/
```

Create the project and venv:

```bash
mkdir -p /mnt/dev/work/rdkit-notebooks
cd /mnt/dev/work/rdkit-notebooks
python3 -m venv /mnt/dev/venvs/rdkit-notebooks-py312
source /mnt/dev/venvs/rdkit-notebooks-py312/bin/activate
```

If you use Spack Python, name the venv so the interpreter relationship is obvious:

```bash
spack install python@3.12
spack load python@3.12
python -m venv /mnt/dev/venvs/rdkit-notebooks-spack-py312
```

A Python venv is tied to the interpreter that created it. A venv created from the container system Python is tied to that container image. A venv created from Spack Python is tied to the Spack Python prefix under `/mnt/dev/spack/store`.

For sharing venvs across different containers, prefer Spack Python and keep the mount path stable:

```text
host:      /home/gaccordi/envs/mounts/fedora
container: /mnt/dev
venv:      /mnt/dev/venvs/project-spack-py312
python:    /mnt/dev/spack/store/.../python-3.12...
```

Different containers can reuse that venv only if they mount the same state at the same container path and are ABI-compatible with the packages inside the venv. If in doubt, keep `requirements.txt`, `pyproject.toml`, or `uv.lock`/`requirements.lock` in the project and recreate the venv.

## Neovim, tmux, and Clipboard

The persistent home installs Oh My Tmux and configures mouse mode, vi-style copy
mode, and clipboard support. In tmux, press `Prefix` then `[` to enter copy
mode, use `v` to select, and `y` to copy. The selection is placed in the tmux
buffer and the desktop clipboard. The runtime forwards the Wayland socket so
tmux can use `wl-copy` locally. On remote SSH sessions, clipboard forwarding
depends on every terminal and tmux layer allowing OSC 52 writes.

The persistent home installs the official LazyVim starter into
`~/.config/nvim`. The initializer does not read or copy the host Neovim
configuration. In a local desktop session, LazyVim configures `unnamedplus`,
so ordinary yanks and puts use the system clipboard. Its provider uses
`wl-copy` in the Wayland session; tmux also has OSC 52 enabled.
Pass `--ssh-agent` to forward the host `SSH_AUTH_SOCK` socket, so SSH and Git
can use identities held by the host agent without copying private keys into the
container. Forwarding is off by default.

For portable editor/session config, keep your dotfiles repo separate from the Spack store. A practical layout is:

```text
mounts/fedora/
  config/
    nvim/
    tmux/
  spack/
  venvs/
  work/
```

If you later bake only these configs into the image, place them under a neutral path such as `/opt/dev-config/nvim` and `/opt/dev-config/tmux`, then symlink or point tools to them at shell startup. Do not bake machine-specific home config or secrets into the image.

## Persistent Apptainer instances

Instances use the same image, home, state, project binds, graphical sockets,
private D-Bus, GNOME Keyring, and SSH agent behavior as `enter.sh`:

```bash
./bin/instance-start.sh \
  --instance hpc-dev \
  --mount-state "$PWD/mounts/fedora" \
  --bind /host/modulefiles:/host/modulefiles \
  --bind /host/spack:/host/spack \
  --module-chain /host/modulefiles \
  --spack-chain /host/spack/opt/spack

./bin/enter.sh --instance hpc-dev --mount-state "$PWD/mounts/fedora"
# Inside the instance:
keyring-unlock
./bin/enter.sh --instance hpc-dev --mount-state "$PWD/mounts/fedora" -- bash -lc 'spack find'
./bin/instance-stop.sh --instance hpc-dev
```

Use `--ssh-agent` on `instance-start.sh` to forward the host agent. Multiple
SSH sessions or host tmux panes can enter the
same instance and share its already-unlocked keyring. The instance is local
to the current host and user; it is not shared between HPC nodes. Module and
Spack chain paths are recorded under the persistent state directory, so later
`enter.sh --instance` calls can reuse them when given the same `--mount-state`.
The corresponding host paths must be bound when the instance starts.

The image must be rebuilt after changes to `defs/default.def`: the persistent
instance start script requires `dbus-daemon` and `gnome-keyring` inside the
image. Existing state mounts are retained across the rebuild.

## New Images

Generate a new image from the definition:

```bash
./bin/build.sh
```

Use a different output path:

```bash
./bin/build.sh --image "$PWD/images/dev-next.sif"
./bin/enter.sh --image "$PWD/images/dev-next.sif" --mount-state "$PWD/mounts/fedora"
```

Build and use the Arch Linux rolling image:

```bash
./bin/build.sh --def defs/arch.def --image "$PWD/images/arch.sif"
apptainer test "$PWD/images/arch.sif"
./bin/enter.sh --image "$PWD/images/arch.sif" --mount-state "$PWD/mounts/arch"
```

Use a separate `mounts/arch` state root instead of sharing the Fedora Spack
store or Python virtual environments: Arch and Fedora have different system
libraries and package ABIs. Shell, editor, CLI, D-Bus/keyring, modules, and
Spack workflows are configured the same way in both images. Arch's repositories
do not package `timg`, so the Arch definition builds it from upstream source.

You can rebuild or swap the SIF without deleting `mounts/fedora`. The image owns `/opt/spack`; the mount owns installed packages, environments, modulefiles, cache, venvs, and user data.

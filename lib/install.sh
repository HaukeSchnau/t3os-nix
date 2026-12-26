# shellcheck shell=bash
usage="usage: nix run .#install -- MACHINE root@ADDRESS [-i KEY] [--ssh-port PORT] [--post-kexec-ssh-port PORT]

Installs a machine from machines/MACHINE. ERASES its disk.
Files in ~/.config/t3os-nix/MACHINE/ end up in /etc/t3os-secrets on it."
[[ $# -ge 2 && $1 != -* ]] || { echo "$usage" >&2; exit 1; }
# shellcheck source=/dev/null
. "$FLEET"
name=$1 target=$2 flags=()
shift 2
# Only these: nixos-anywhere takes the last --target-host and --flake, which decide what gets erased.
while [[ $# -gt 0 ]]; do
  [[ $# -ge 2 && $1 =~ ^(-i|--ssh-port|--post-kexec-ssh-port)$ ]] || { echo "$usage" >&2; exit 1; }
  flags+=("$1" "$2")
  shift 2
done
[[ -d machines/$name ]] || { echo "There is no machines/$name. Copy the folder of another machine." >&2; exit 1; }

# nixos-anywhere doesn't write a lock file, and the daily update needs one.
nix flake lock

files=$(mktemp -d)
installed=
cleanup() {
  local status=$?
  rm -rf "$files"
  [[ $status == 0 || -z $installed ]] ||
    echo "$name is installed, but not finished. Do not run install again, it erases the disk.
Fix the error above, then run: nix run .#update -- $name" >&2
}
trap cleanup EXIT
mkdir -m 755 "$files/etc"
mkdir -m 700 "$files/etc/t3os-secrets"
secrets=${XDG_CONFIG_HOME:-$HOME/.config}/t3os-nix/$name
[[ ! -d $secrets ]] || cp -R "$secrets/." "$files/etc/t3os-secrets/"
id=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')
echo "$id" >"$files/etc/t3os-secrets/install-id"

# Nothing before this evaluates the machine: a lost connection can leave a broken hardware.nix, and
# nixos-anywhere writes it again.
nixos-anywhere --flake ".#$name" --target-host "$target" --build-on remote --extra-files "$files" \
  --generate-hardware-config nixos-generate-config "./machines/$name/hardware.nix" "${flags[@]}"
installed=1

# Another machine of the owner can have one of the addresses, and it accepts the same key.
# shellcheck disable=SC2154 # fleet.sh sets ssh_options
is_new_machine() {
  [[ $(ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=10 \
    "${ssh_options[@]}" "$1" 'sudo cat /etc/t3os-secrets/install-id' 2>/dev/null) == "$id" ]]
}
configured=$(address)
targets=("${configured%%@*}@${target#*@}" "$configured")
echo "Waiting for $name to start..."
ssh-keygen -R "t3os-$name" >/dev/null 2>&1 || true
for ((i = 0; i < 60; i++)); do
  target=${targets[i % 2]}
  ! is_new_machine "$target" || break
  sleep 5
done
((i < 60)) || { echo "The new machine answers neither as ${targets[0]} nor as ${targets[1]}. If it has a new address now, set t3os.address in machines/$name/default.nix." >&2; exit 1; }
apply "$target"
remote "$target" 'systemctl --user is-system-running --wait >/dev/null; t3os-doctor'

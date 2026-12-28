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

configured=$(address)
targets=("${configured%%@*}@${target#*@}" "$configured")
find_machine "$id" 5 "${targets[@]}"
finish

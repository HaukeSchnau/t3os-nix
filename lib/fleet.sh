# shellcheck shell=bash
# Shared by install.sh and update.sh. They run in the folder with the user's flake.nix.
[[ -f flake.nix && -d machines ]] || { echo "Run this in the folder with your flake.nix and machines/." >&2; exit 1; }
# Nix doesn't see new files in a Git repo until Git knows about them.
if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then git add --intent-to-add machines; fi

# SSH options for every connection, such as NIX_SSHOPTS="-p 2222 -i key". Nix uses the same variable.
read -ra ssh_options <<<"${NIX_SSHOPTS:-}"
# SSH knows a machine by $name, so its identity stays the same with another address or port.
remote() {
  # shellcheck disable=SC2154 # the caller sets it
  ssh -o HostKeyAlias="t3os-$name" -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 \
    "${ssh_options[@]}" "$@"
}

# USER@ADDRESS of the machine $name, from its configuration.
# shellcheck disable=SC2016 # Nix expands these
address() { nix eval --raw ".#nixosConfigurations.$name.config.t3os" --apply 't3os: "${t3os.user}@${t3os.address}"'; }

# Sends this folder to the machine $name and switches it: apply USER@ADDRESS [--force]
# Callers use it in conditions, where Bash ignores errexit, so every step needs its own `return`.
apply() {
  local target=$1 folder
  shift
  folder=$(remote "$target" 'mktemp -d /tmp/t3os-config.XXXXXX') || return 1
  tar --exclude=.git --exclude=.jj --exclude='./result*' -cf - . | remote "$target" "tar -xf - -C $folder" || return 1
  remote "$target" "sudo chown -R root:root $folder && sudo chmod 755 $folder && sudo bash -s -- $name $folder $*" <"$APPLY"
}

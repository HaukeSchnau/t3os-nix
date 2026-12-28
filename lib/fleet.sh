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

# This folder, or another one, as a tar file. On a machine, every agent has to read it.
pack() { tar -C "${1:-.}" --mode=u+rwX,go+rX --exclude=.git --exclude=.jj --exclude='./result*' -cf - .; }

# Sends this folder to the machine $name and switches it: apply USER@ADDRESS [--force]
# Callers use it in conditions, where Bash ignores errexit, so every step needs its own `return`.
apply() {
  local target=$1 folder
  shift
  folder=$(remote "$target" 'mktemp -d /tmp/t3os-config.XXXXXX') || return 1
  pack | remote "$target" "tar -xf - -C $folder" || return 1
  remote "$target" "sudo chown -R root:root $folder && sudo chmod 755 $folder && sudo bash -s -- $name $folder $*" <"$APPLY"
}

# Another machine of the owner can have the address, and it accepts the same key.
is_new_machine() { # is_new_machine ID USER@ADDRESS
  [[ $(ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=10 \
    "${ssh_options[@]}" "$2" 'sudo cat /etc/t3os-secrets/install-id' 2>/dev/null) == "$1" ]]
}

# Waits for the machine $name after its install, and sets $target: find_machine ID MINUTES USER@ADDRESS...
find_machine() {
  local id=$1 end=$((SECONDS + $2 * 60)) found
  shift 2
  echo "Waiting for $name to start..."
  while :; do
    for target; do
      is_new_machine "$id" "$target" || continue
      # Again, on a connection that remembers the identity of the machine for all that follow.
      ssh-keygen -R "t3os-$name" >/dev/null 2>&1 || true
      ! found=$(remote "$target" 'sudo cat /etc/t3os-secrets/install-id') || [[ $found != "$id" ]] || return 0
    done
    ((SECONDS < end)) || { echo "$name does not answer as $*. If it has another address, set t3os.address in machines/$name/default.nix." >&2; return 1; }
    sleep 5
  done
}

# Sends this folder to a machine that find_machine found, and checks it.
finish() {
  apply "$target" || return 1
  remote "$target" 'systemctl --user is-system-running --wait >/dev/null; t3os-doctor'
}

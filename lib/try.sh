# shellcheck shell=bash
usage="usage: nix run github:HaukeSchnau/t3os-nix#try

Starts a complete T3OS machine in a window-less virtual machine on this computer, a Mac with Apple silicon
or Linux with KVM. The first start downloads 3.1 GB. Everything is in ~/.cache/t3os-nix-try."
[[ $# == 0 ]] || { echo "$usage" >&2; exit 1; }

case $(uname -sm) in
  "Darwin arm64") system=aarch64-linux qemu=(qemu-system-aarch64 -M virt -accel hvf) ;;
  "Linux aarch64") system=aarch64-linux qemu=(qemu-system-aarch64 -M "virt,gic-version=max" -accel kvm) ;;
  "Linux x86_64") system=x86_64-linux qemu=(qemu-system-x86_64 -M q35 -accel kvm) ;;
esac
if [[ $(uname) == Darwin ]]; then
  memory=$(($(/usr/sbin/sysctl -n hw.memsize) / 1048576))
else
  memory=$(($(awk '/^MemTotal/ { print $2 }' /proc/meminfo) / 1024))
  [[ -w /dev/kvm ]] || {
    echo "There is no /dev/kvm that you may use. Turn on virtualization in the BIOS, or join the group kvm." >&2
    exit 1
  }
fi
# Half of this computer, but not more than the machine needs.
memory=$((memory / 2 < 8192 ? memory / 2 : 8192))

umask 077
folder=${XDG_CACHE_HOME:-$HOME/.cache}/t3os-nix-try
mkdir -p "$folder"
cd "$folder" || exit
# The machine holds this too, so it also counts when somebody killed only this script.
exec 9>lock
flock -n 9 || {
  echo "It runs already. This turns it off: ssh -F $(printf %q "$folder/ssh") try sudo poweroff" >&2
  exit 1
}

files=${T3OS_TRY_FILES:-https://github.com/HaukeSchnau/t3os-nix/releases/download/try}
if [[ ! -e store ]]; then
  echo "Downloading the machine (3.1 GB, only once)"
  mkdir -p download
  # The list stays the same until all of it is here, also when there is a newer one.
  if [[ ! -e download/list ]]; then
    curl -fsSL "$files/$system" -o download/new
    mv download/new download/list
  fi
  parts=()
  while read -r hash name; do
    file=download/$name
    if ! sha256sum --check --status <<<"$hash  $file" 2>/dev/null; then
      curl -fL --progress-bar --retry 5 -C - "$files/$name" -o "$file" ||
        { echo "The download stopped. Run this again to go on. If that fails too, delete $folder." >&2; exit 1; }
      sha256sum --check --status <<<"$hash  $file" ||
        { rm "$file"; echo "$name arrived damaged. Run this again to download it again." >&2; exit 1; }
    fi
    case $name in
      *-store-*) parts+=("$file") ;;
      *) cp "$file" "${name##*-}" ;;
    esac
  done <download/list
  cat "${parts[@]}" >download/store
  mv download/store store
  rm -r download
fi

[[ -e key ]] || ssh-keygen -q -t ed25519 -N "" -C t3os-try -f key
[[ -e disk ]] || truncate -s 64G disk
cat >ssh <<END
Host try
  HostName 127.0.0.1
  Port 12222
  User agent
  IdentityFile "$folder/key"
  IdentitiesOnly yes
  UserKnownHostsFile "$folder/known_hosts"
  StrictHostKeyChecking accept-new
  LogLevel ERROR
END
# A stuck connection must not stop the shutdown.
try() { timeout --foreground -k 5 20 ssh -F ssh -o BatchMode=yes -o ConnectTimeout=5 "$@"; }

echo "Starting it"
# In its own process group, so that Ctrl+C does not cut the power.
set -m
"${qemu[@]}" -cpu host -smp 4 -m "$memory" -display none -monitor none -serial file:console.log -pidfile qemu.pid -no-reboot \
  -kernel kernel -initrd initrd \
  -append "$(<parameters) systemd.set_credential_binary=t3os.key:$(base64 -w0 key.pub)" \
  -drive file=store,format=raw,if=none,id=store,readonly=on -device virtio-blk-pci,drive=store,serial=store \
  -drive file=disk,format=raw,if=none,id=disk,discard=unmap -device virtio-blk-pci,drive=disk,serial=root \
  -nic user,model=virtio-net-pci,hostfwd=tcp:127.0.0.1:12222-:22 -device virtio-rng-pci </dev/null &
vm=$!
set +m
runs() { kill -0 "$vm" 2>/dev/null; }
stop() {
  trap "" INT
  runs || return 0
  echo "Turning it off"
  if try try true 2>/dev/null; then
    # The machine ends this connection too, so the exit code says nothing.
    try try sudo systemctl poweroff 2>/dev/null || true
  else
    kill "$vm"
  fi
  for _ in {1..60}; do runs || return 0; sleep 0.5; done
  kill -9 "$vm"
}
trap stop EXIT
# ssh handles Ctrl+C itself. Without this line, the script would go on after it.
trap 'exit 130' INT

for _ in {1..180}; do
  runs || { echo "It stopped. The reason is above or in $folder/console.log." >&2; exit 1; }
  # shellcheck disable=SC2016 # the machine expands this
  details=$(try try 'curl -fso /dev/null localhost:3773 && cat ~/.config/t3os/vnc-password && echo &&
    t3 auth pairing create --ttl 12h --base-url http://127.0.0.1:13773' 2>/dev/null) && break
  sleep 1
done
[[ $details == *pair#token* ]] || { echo "It did not get ready. See $folder/console.log" >&2; exit 1; }
# This one stays until the machine is off.
try -f -N -o ExitOnForwardFailure=yes -L 127.0.0.1:13773:localhost:3773 -L 127.0.0.1:15999:localhost:5999 try ||
  { echo "Something else on this computer uses port 13773 or 15999." >&2; exit 1; }

echo "
T3OS runs.

  T3 Code     $(grep -o 'http[^ ]*pair#token[^ ]*' <<<"$details")
  Terminal    ssh -F $(printf %q "$folder/ssh") try
  Screen      vnc://127.0.0.1:15999   Password: $(head -n 1 <<<"$details")

T3 Code helps you sign in to Claude, Codex and others. The agents work in the machine, not on this computer.
Ctrl+C turns the machine off. It keeps what you did until you delete $folder."
wait "$vm"
echo "The machine is off."

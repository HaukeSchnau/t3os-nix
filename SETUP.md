# Set up a t3os-nix machine

This is for the coding agent of a person who wants one. You run on their computer. You install NixOS
on another machine over SSH. People can follow it by hand too.

**The install erases the disk of the other machine.** Before step 4, show your user one short plan with
the machine, the name and size of the disk, and what gets copied. Wait for their yes.

## 1. Check this computer

You need Nix with flakes: `nix --version`. If it is missing, ask before you install it from
<https://nixos.org/download>. A Mac works.

The other machine needs a network cable during the install. It can use Wi-Fi afterwards.

## 2. Reach the machine as root over SSH

- **A rented server or a PC with Linux on it:** you need `ssh root@<address>`, or a user with
  passwordless `sudo`. It needs at least 2 GB of RAM. nixos-anywhere starts its installer from there.
- **A PC with nothing on it:** download `nixos-installer-x86_64-linux.iso`, or the `aarch64` one, from
  <https://github.com/nix-community/nixos-images/releases>. Write it to a USB stick. Name the drive to
  your user and get a yes first, because that erases the stick. The PC starts from it and shows its
  address and a password for root on its screen. Turn Secure Boot off in the firmware. You cannot type
  that password, so your user runs `ssh-copy-id root@<address>` in their own terminal first.

**If SSH is not on port 22,** find out which case it is:

- **The machine itself listens on another port.** Use that port in this step, and `--ssh-port <port>` in
  step 4. As soon as the installer runs, and in the new system, it is port 22. So leave the flag out
  when you run the command in step 4 again.
- **A router or a host forwards the port.** Then use it to the end: `ssh -p <port>`, `scp -P <port>`,
  `ssh-keygen -R '[<address>]:<port>'`, and in step 4 `--ssh-port <port> --post-kexec-ssh-port <port>`.

Then look at the machine:

```sh
ssh -o StrictHostKeyChecking=accept-new root@<address> 'uname -m; free -h; lsblk -do NAME,SIZE,MODEL,TRAN; ls -l /dev/disk/by-id; [ -d /sys/firmware/efi ] && echo uefi || echo bios; ip -4 route show default'
```

Stop here if the disk has less than 64 GB: daily updates keep a week of old systems on it.

## 3. Write its configuration

```sh
mkdir ~/t3os-nix && cd ~/t3os-nix && nix flake init -t github:HaukeSchnau/t3os-nix
```

If the folder exists, use another name in all commands below. Do not use `~/t3os`: the original T3OS
keeps secrets there.

In `configuration.nix`, set:

- `t3os.disk.device`: the whole disk from `/dev/disk/by-id`, not a partition
- `t3os.disk.swapSize = "12G"` and `t3Size = "8G"`, if the disk has less than 100 GB
- `t3os.disk.firmware = "bios"` if the check above said so
- the public SSH key of your user
- `networking.hostName` and `time.timeZone`
- **the network, if it is not a cable with DHCP.** For Wi-Fi, or if the last line of the check above
  does not say `proto dhcp`, fill in the example for Wi-Fi or for a fixed address. Without it, nobody
  can reach the machine after the install.

For ARM, set `nixpkgs.hostPlatform = "aarch64-linux"` in `hardware-configuration.nix`.

Then pin the versions. The daily update needs this file:

```sh
cd ~/t3os-nix && nix flake lock
```

Never write a secret into this folder: Nix copies it to a place that every user can read. Secrets go
into a folder of their own, which the install copies to the machine:

```sh
mkdir ~/t3os-nix-files && mkdir -m 755 ~/t3os-nix-files/etc && mkdir -m 700 ~/t3os-nix-files/etc/t3os-secrets
```

If `~/t3os-nix-files` exists, it is from another install, so use another name for it below too.

Let your user write these files in `~/t3os-nix-files/etc/t3os-secrets`, not in the chat:

- **Tailscale:** a one-time key from <https://login.tailscale.com/admin/settings/keys> in
  `tailscale-authkey`. Then turn on `services.tailscale.authKeyFile` in `configuration.nix`.
- **Wi-Fi:** `WIFI_PASSWORD=<password>` in `wifi.env`

## 4. Install

```sh
cd ~/t3os-nix && nix run github:nix-community/nixos-anywhere -- \
  --flake .#t3os --target-host root@<address> \
  --generate-hardware-config nixos-generate-config ./hardware-configuration.nix \
  --build-on remote --extra-files ~/t3os-nix-files
```

The machine downloads and builds its own system, which takes about 20 minutes. If the command stops,
read the error, fix it and run it again.

If the error says `lacks a signature by a trusted key`, a file came from a binary cache that only this
computer trusts. Give the installer the same keys, and run the command again:

```sh
nix config show trusted-public-keys | ssh root@<address> 'mkdir -p ~/.config/nix && echo "extra-trusted-public-keys = $(cat)" >> ~/.config/nix/nix.conf'
```

The machine restarts. Its SSH host key is new, and its address can be too. Wait until this works:

```sh
ssh-keygen -R <address>; ssh -o StrictHostKeyChecking=accept-new agent@<address> true
```

## 5. Finish

The daily update needs the configuration on the machine:

```sh
scp -r ~/t3os-nix agent@<address>:/tmp/nixos
ssh agent@<address> 'sudo mkdir -p /etc/nixos && sudo cp -r /tmp/nixos/. /etc/nixos/ && sudo chown -R root:root /etc/nixos && rm -rf /tmp/nixos'
ssh agent@<address> 'systemctl --user is-system-running --wait; t3os-doctor'
rm -rf ~/t3os-nix-files
```

A `WARN` for `sandbox.harness` is normal. Then your user signs in, in their own terminal, because some
of these print secrets:

- Claude Code: `ssh -t agent@<address> claude`
- Codex: `ssh -t agent@<address> codex login --device-auth`
- GitHub: `ssh -t agent@<address> gh auth login`
- Tailscale, if you used no key: `ssh -t agent@<address> sudo tailscale up --operator=agent`
- T3 Code over Tailscale: `ssh -t agent@<address> t3 pair --tailscale`. It needs HTTPS certificates in
  the tailnet, and they put the machine's full Tailscale name in a public list.
- T3 Code in the same local network: `ssh -t agent@<address> t3 pair`

The VNC password for the agent screens is in `~/.config/t3os/vnc-password` on the machine.

Keep `~/t3os-nix`: it is enough to install the same machine again.

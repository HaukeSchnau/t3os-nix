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
- **A router or a host forwards the port.** Then use it to the end: `ssh -p <port>`, and in step 4
  `NIX_SSHOPTS="-p <port>" nix run .#install -- <name> root@<address> --ssh-port <port> --post-kexec-ssh-port <port>`.

Then look at the machine:

```sh
ssh -o StrictHostKeyChecking=accept-new root@<address> 'uname -m; free -h; lsblk -do NAME,SIZE,MODEL,TRAN; ls -l /dev/disk/by-id; [ -d /sys/firmware/efi ] && echo uefi || echo bios; ip -4 route show default'
```

Stop here if the disk has less than 64 GB: daily updates keep a week of old systems on it.

## 3. Write its configuration

One folder describes all machines of your user. For the first one:

```sh
mkdir ~/t3os-nix && cd ~/t3os-nix && nix flake init -t github:HaukeSchnau/t3os-nix
```

If your user already has such a folder, use it and copy one of its machines instead. Do not use
`~/t3os`: the original T3OS keeps secrets there.

The folder `machines/office` is a machine, and its name is the host name. Rename it to what your user
wants. Then set:

- in `shared.nix`: the public SSH key of your user, and `time.timeZone`
- in `machines/<name>/default.nix`:
  - `t3os.disk.device`: the whole disk from `/dev/disk/by-id`, not a partition
  - `t3os.disk.swapSize = "12G"` and `t3Size = "8G"`, if the disk has less than 100 GB
  - `t3os.disk.firmware = "bios"` if the check above said so
  - **the network, if it is not a cable with DHCP.** For Wi-Fi, or if the last line of the check above
    does not say `proto dhcp`, fill in the example for Wi-Fi or for a fixed address. Without it, nobody
    can reach the machine after the install.
  - `t3os.address`, if this computer will not find the machine under its host name later

Never write a secret into this folder: Nix copies it to a place that every user can read. Let your user
write secrets, not in the chat, as files in `~/.config/t3os-nix/<name>/`. The install copies them to
`/etc/t3os-secrets` on the machine:

- **Tailscale:** a one-time key from <https://login.tailscale.com/admin/settings/keys> in
  `tailscale-authkey`. Then turn on `services.tailscale.authKeyFile` in `shared.nix`.
- **Wi-Fi:** `WIFI_PASSWORD=<password>` in `wifi.env`

## 4. Install

```sh
cd ~/t3os-nix && nix run .#install -- <name> root@<address>
```

The machine downloads and builds its own system, which takes about 20 minutes. Then it restarts, gets a
copy of the folder for its daily updates, and `t3os-doctor` checks it. A `WARN` for `sandbox.harness` is
normal.

If the command stops before the machine restarted, read the error, fix it and run it again. **After the
restart, do not run it again: it erases the disk.** The command then says how to finish.

If the error says `lacks a signature by a trusted key`, a file came from a binary cache that only this
computer trusts. Give the installer the same keys, and run the command again:

```sh
nix config show trusted-public-keys | ssh root@<address> 'mkdir -p ~/.config/nix && echo "extra-trusted-public-keys = $(cat)" >> ~/.config/nix/nix.conf'
```

## 5. Sign in

Your user does this in their own terminal, because some of these print secrets. If SSH says that the
host key changed, that is the new system: `ssh-keygen -R <address>`.

- Claude Code: `ssh -t agent@<address> claude`
- Codex: `ssh -t agent@<address> codex login --device-auth`
- GitHub: `ssh -t agent@<address> gh auth login`
- Tailscale, if you used no key: `ssh -t agent@<address> sudo tailscale up --operator=agent`
- T3 Code over Tailscale: `ssh -t agent@<address> t3 pair --tailscale`. It needs HTTPS certificates in
  the tailnet, and they put the machine's full Tailscale name in a public list.
- T3 Code in the same local network: `ssh -t agent@<address> t3 pair`

The VNC password for the agent screens is in `~/.config/t3os/vnc-password` on the machine.

## Later

Keep `~/t3os-nix`, best in a private Git repo. It is enough to install the same machines again.

- **Change something:** edit the folder, then `nix run .#update`. It gets the newest versions, sends the
  folder to every machine and switches it. `nix run .#update -- <name>` does one machine.
- **If an agent changed `/etc/nixos` on a machine,** `update` shows the difference and leaves that
  machine alone, so that the change is not lost.
- **Another machine:** copy a folder in `machines/`, and go through this guide again from step 2.

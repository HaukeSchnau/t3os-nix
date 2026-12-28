# Set up a t3os-nix machine

This is for the coding agent of a person who wants one. You run on their computer. You install NixOS
on another machine: a PC from a USB stick, or a server over SSH. People can follow it by hand too.

**The install erases the disk of the other machine.** Before step 4, show your user one short plan with
the machine, its disk, the USB stick if you write one, and what gets copied. Wait for their yes.

## 1. Check this computer

You need Nix with flakes: `nix --version`. If it is missing, ask before you install it from
<https://nixos.org/download>. A Mac works.

## 2. Choose the way

- **A PC that your user can touch: a USB stick.** It installs the machine by itself, with a cable or over
  Wi-Fi. You need a stick of 4 GB or more, which gets erased. Go on with step 3.
- **A rented server, or a PC that already runs Linux: over SSH.** The rest of this step is for that.

You need `ssh root@<address>`, or a user with passwordless `sudo`. The machine needs a network cable during
the install, and at least 2 GB of RAM. nixos-anywhere starts its installer from there.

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
  - **the network, if it is not a cable with DHCP.** Fill in the example for Wi-Fi or for a fixed address.
    Over SSH, you need it if the last line of the check above does not say `proto dhcp`. Without it, nobody
    can reach the machine after the install.
  - only for a stick for an ARM PC: `nixpkgs.hostPlatform = "aarch64-linux"` in `hardware.nix`, next to this file
  - only over SSH, because the stick finds these out by itself:
    - `t3os.disk.device`: the whole disk from `/dev/disk/by-id`, not a partition
    - `t3os.disk.swapSize = "12G"` and `t3Size = "8G"`, if the disk has less than 100 GB
    - `t3os.disk.firmware = "bios"` if the check above said so
  - `t3os.address`, if this computer will not find the machine under its host name later

Never write a secret into this folder: Nix copies it to a place that every user can read. Let your user
write secrets, not in the chat, as files in `~/.config/t3os-nix/<name>/`. The install copies them to
`/etc/t3os-secrets` on the machine:

- **Tailscale:** a one-time key from <https://login.tailscale.com/admin/settings/keys> in
  `tailscale-authkey`. Then turn on `services.tailscale.authKeyFile` in `shared.nix`.
- **Wi-Fi:** `WIFI_PASSWORD=<password>` in `wifi.env`

## 4. Install

### With a USB stick

Find the stick with `diskutil list external` on a Mac, or `lsblk -o NAME,SIZE,MODEL,TRAN` on Linux. Name it to
your user and get a yes, because everything on it gets erased. Writing it needs their password, so they run
this in their own terminal:

```sh
cd ~/t3os-nix && nix run .#stick -- <name> <disk, such as disk4 or sdb>
```

It downloads the official NixOS image, adds this folder and the secrets, and writes and checks the stick. Then
it waits for the machine. Meanwhile, your user:

1. turns Secure Boot off in the firmware of the PC,
2. puts the stick in, starts the PC from it, and watches its screen,
3. compares the disk on the screen with your plan and types `ERASE`. If it is not the disk of your plan, your
   user turns the PC off,
4. pulls the stick out when the screen says so.

The stick takes the largest internal SSD, or the largest disk if there is no SSD. To choose another one, set
`t3os.disk.device`. If there is something on another disk, it stops, because the two could belong together, as
in a RAID. Then your user disconnects every disk that they want to keep, and connects them again after the
install. A disk with another NixOS on it must stay disconnected: it can have the same names for its partitions,
and then the PC can start with the wrong one. The PC needs a disk of 64 GB or more, and
4 GB of RAM or more.

The install takes 10 to 40 minutes. Then the PC restarts, and the command checks it with `t3os-doctor` and
copies what the stick found out about the PC into this folder. If you stop the command, run
`nix run .#stick -- <name> --wait`. If the PC shows an error, ask for a photo of its screen. You can also log
in there with `ssh root@<address on its screen>`.

The stick has the secrets of the machine on it. Afterwards, erase it or keep it in a safe place.

### Over SSH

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

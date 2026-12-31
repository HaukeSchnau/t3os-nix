# t3os-nix

[T3OS](https://github.com/pingdotgg/t3os) turns a spare PC into a headless machine for coding agents.
This is a port to NixOS: the same machine as a NixOS module, with a way back after a bad change.

It is an unofficial port, not made or endorsed by T3 Tools. Report its bugs here, not to T3OS.

> [!WARNING]
> Agents get passwordless root on this machine, and they can use every account you sign in to on it.
> Use a machine that has nothing else on it.

**Status:** new. It passes its tests in virtual machines, with UEFI and BIOS. The ARM version was installed
and tried by hand in a virtual machine. Nobody has installed it on a real PC yet. If you do, please open an
issue and say how it went.

## What you get

- **Claude Code, Codex, OpenCode and [T3 Code](https://t3.codes)**, in the versions that
  [llm-agents.nix](https://github.com/numtide/llm-agents.nix) builds every day
- **A private screen for each agent session**, with tools to look, click and type. You can watch and
  take over with VNC.
- **A machine that stays up:** no sleep, a restart after a crash or a hang, and a network that repairs
  itself
- **A firewall for agents:** private networks and your tailnet reach what an agent starts. The internet
  reaches only SSH, Tailscale and the ports that you open, also with Docker. In an office, a dorm or a
  data center, other people can be on your private network: see `t3os.firewall.trustedNetworks`.
- **Servers that keep running.** `t3os run web -- pnpm dev` starts one with a name, logs and an address. It
  outlives the session and stops by itself after 3 days.
- **Throwaway machines.** `t3os vm try` starts a copy of the machine without your logins and files, where an
  agent can break things or try a change of the system first. It protects from accidents, not from attacks: it
  can read the machine's Nix store and reach your network.
- **A browser that stays signed in,** if you turn it on. You sign in once over VNC, and agents use those
  logins. Every agent on the machine can use all of them.
- **The tools that agents expect.** Programs made for other distributions run too, such as Playwright's
  browsers and npm packages with binaries.

## What NixOS changes

| | T3OS | t3os-nix |
|---|---|---|
| Undo a bad change | No | `sudo nixos-rebuild switch --rollback` |
| An update that does not boot | You repair it | After three tries, an older version starts (UEFI only) |
| A PC | From a USB stick | From a USB stick |
| Rented servers | No | Yes, over SSH, also with BIOS only |
| ARM | No | Yes |
| First boot | Installs the tools, 5 to 15 minutes | Everything is already there |
| The same machine again | Install, then repeat your changes | Install the same configuration |
| Websites that need your login | You sign in again for each session | You sign in once |
| Many machines | Each one on its own | One repo, and one command updates them all |
| Something risky | On the machine itself | `t3os vm` starts a throwaway copy |
| Servers that agents start | `nohup`. They stop too early or never. | `t3os run` |
| A missing tool | `apt-get install` | `nix shell nixpkgs#tool` |
| Native builds | Headers with `apt-get` | `nix-shell -p`, or a flake in the project |

The last two rows are the price of NixOS. Every session gets a note that explains them to the agent.

## Start

**Just to try it,** on a Mac with Apple silicon or on Linux with KVM. You need [Nix](https://nixos.org/download/),
and nothing gets installed:

```sh
nix run --extra-experimental-features 'nix-command flakes' github:HaukeSchnau/t3os-nix#try
```

This downloads about 3.5 GB once and starts a complete machine in a virtual machine. You get a link to its T3 Code,
a terminal and its screen. Ctrl+C turns it off, and it keeps what you did until you delete its folder, `~/.cache/t3os-nix-try`.
An agent in it cannot touch your files, but it can reach your network and the servers on your computer.

**On a new machine.** Open a coding agent on your own computer and paste this:

```text
Set up a t3os-nix machine for me. Follow https://raw.githubusercontent.com/HaukeSchnau/t3os-nix/main/SETUP.md
```

**This erases the disk of that machine.** You can [read the steps](SETUP.md) first, or do them by hand.

**On a machine that already runs NixOS,** add the module to your flake:

```nix
{
  inputs.t3os-nix.url = "github:HaukeSchnau/t3os-nix";

  # in the modules of your machine:
  #   t3os-nix.nixosModules.default
  #   {
  #     t3os.enable = true;
  #     users.users.agent.openssh.authorizedKeys.keys = [ "ssh-ed25519 ..." ];
  #   }
}
```

The first rebuild needs the cache of llm-agents.nix, or it compiles Codex and T3 Code. After that, the
machine knows it.

```sh
sudo nixos-rebuild switch --flake <your flake> \
  --option extra-substituters https://cache.numtide.com \
  --option extra-trusted-public-keys niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g=
```

## Options

| Option | Default | |
|---|---|---|
| `t3os.enable` | `false` | |
| `t3os.user` | `"agent"` | The account of the agents. It gets passwordless `sudo`. |
| `t3os.autoUpdate.enable` | `false`, `true` in the template | Daily `nix flake update` and rebuild |
| `t3os.browser.signedIn` | `false` | A shared browser that keeps its logins |
| `t3os.t3code.enable` | `true` | The T3 Code server |
| `t3os.t3code.lan` | `true` | Pair devices on your own network, over plain HTTP |
| `t3os.firewall.enable` | `true` | |
| `t3os.firewall.trustedNetworks` | private addresses | Who reaches every port |
| `t3os.extraInstructions` | `""` | Added to the note that every session gets |
| `t3os.packages.<name>` | from this flake | Use your own `claude-code`, `codex` or `t3code` |
| `t3os.disk.*` | | The disk layout, in `nixosModules.disk` |

Open a port to the internet the usual way: `networking.firewall.allowedTCPPorts`.

Chrome and Claude Code are not free software. By enabling this module you install both.

## What is missing

- **The install ping, `t3os feedback` and `t3os update`.** They report to T3OS or update Ubuntu.
  t3os-nix itself sends nothing. When somebody runs `t3os-doctor`, it asks GitHub for the newest T3OS release, and
  Google or Cloudflare for the time. Claude Code, Codex and Chrome have their own rules.
- **The kernel check,** which shows an earlier crash on the login screen. `journalctl -k -b -1` has the
  kernel's last messages before a restart.
- **The graphics card in the agent screens.** nixpkgs builds their server without it, so the processor draws
  them. Programs without a window can use the card.
- **Vite+ (`vp`).** nixpkgs does not have it. `curl -fsSL https://vite.plus | bash` installs it.
- **Secure Boot.** [lanzaboote](https://github.com/nix-community/lanzaboote) can add it.
- **Disk encryption,** as in T3OS. Without a password at start, the machine can restart by itself.

## How it works

The agent screens, the desktop tools and `t3os-doctor` are T3OS's own files. The flake pins a T3OS
release, and [nix/runtime.nix](nix/runtime.nix) replaces the Ubuntu paths in them. If a new release
changes one of those lines, the build fails here and not on your machine. NixOS options do the rest,
in [modules/](modules). A daily job opens an issue when T3OS has a newer release.

[AGENTS.md](AGENTS.md) says how to work on this repo, and how to port a T3OS release. Agents and people use the
same guide.

The USB stick is the official NixOS image. [lib/stick.sh](lib/stick.sh) adds your configuration to it, and a
kernel option that starts [lib/stick-install.sh](lib/stick-install.sh).

`nix flake check` starts virtual machines and tests:

- **box:** two agent sessions at once, a browser for other distributions, and T3OS's own doctor
- **apply:** a new configuration never overwrites what an agent changed on the machine
- **firewall:** what the home network and the internet reach, with a Docker port
- **install, install-bios:** from an empty disk to a running system, and with UEFI an update that dies
  in early boot, after which the version before it starts again

They need KVM. CI also makes a stick and installs from it, starts a throwaway machine, and starts the machine
of `nix run .#try`. For ARM, it only builds.

## License

[MIT](LICENSE), like T3OS.

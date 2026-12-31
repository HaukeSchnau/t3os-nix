# Working on t3os-nix

t3os-nix is [T3OS](https://github.com/pingdotgg/t3os) as a NixOS module. [README.md](README.md) says what it does and how the
parts fit together, so read it first.

[modules/AGENTS.md](modules/AGENTS.md) is not for you. It is part of the product: the note that agents get on an installed
machine.

## What goes wrong here

- **`main` reaches other people's machines the next night,** and nobody sits in front of them.
- **T3OS is written for Ubuntu.** What it says about the system is not true on NixOS until you have seen it there. Three times,
  a port was wrong because of this: NixOS has no deny list for watchdog drivers, its Xvnc is built without support for graphics
  cards, and systemd saved a state before our rule ran. Look into the pinned nixpkgs (its path:
  `nix eval --raw --impure --expr '(builtins.getFlake (toString ./.)).inputs.nixpkgs.outPath'`) or into a running machine.
- **Machines rarely restart.** A service with `restartIfChanged = false` keeps its old version for weeks after an update. When
  old and new parts have to work together, say how a running machine gets there. `t3os-renew-screens` is an example.
- **Names are an interface.** Users turn off services and set options by name. Keep the names, also when T3OS changes its own.
- **A test machine is not a PC.** It has no real graphics card, no Wi-Fi, no sleep and no broken firmware. When a change is
  about hardware, give the test machine that hardware (`mac80211_hwsim`, `virtio-gpu`), or say that nobody has tested it.

## Tests

GitHub runs all of them for every branch. `nix flake check` runs the ones in `flake.nix`, and those need KVM.

| | |
|---|---|
| `box` | a machine with two simulated agent sessions, their screens and T3OS's doctor. Most changes belong here |
| `firewall`, `install`, `install-bios` | what the network reaches, and a machine from an empty disk |
| `apply`, `stick-disk` | how a machine takes a new configuration, and which disk the stick takes. Fast, without KVM |
| `commands` | only that the commands for the user's computer build |
| `tests/stick.sh`, `tests/vm.sh` | a complete install from the stick, and `t3os vm`. They need KVM and the internet |
| `tests/try.sh` | the machine of `nix run .#try`. Every Monday, `try.yml` builds it with the newest agents and publishes it |

For ARM, GitHub only builds the packages. Nothing starts there.

A new test also goes into the list in `.github/workflows/ci.yml` and into the README. Nix sees a new file only after
`git add`. `nix run nixpkgs#shellcheck -- -x lib/*.sh tests/*.sh .github/*.sh` and `nix fmt` have to be clean.

## Port a T3OS release

`flake.nix` pins a release. [nix/runtime.nix](nix/runtime.nix) installs T3OS's own files from it and replaces the Ubuntu paths,
[nix/doctor.patch](nix/doctor.patch) changes the doctor, and the modules do with NixOS options what T3OS does with files in
`stick/root/etc` and with its setup scripts. The rest of `stick/` is the installer for Ubuntu. We do not install it, but some
of its fixes are for problems that we have too: [lib/stick-install.sh](lib/stick-install.sh) does what `early.sh` does, and
`t3os-setup` and `t3os-share` in [modules/screens.nix](modules/screens.nix) do what `desktop.sh` does. Our stick is written with
T3OS's own `stick/flash.sh`, which erases a USB drive. No test covers that.

Work on a branch `t3os-X.Y.Z`.

1. **Read what changed.** Clone T3OS. Read the items of every version after the pinned one in `CHANGELOG.md`, and
   `git diff OLD NEW -- VERSION bin/t3os-doctor stick/root stick/{flash,early,late,desktop}.sh`. When `flash.sh` changed, read
   how it picks and confirms the drive, and compare it with how `lib/fleet.nix` and `lib/stick.sh` call it. Make a list with
   every item and every changed file of that diff, each with one of four answers: *comes with the pin*, *comes with the pin, but
   changes what our notes or tests say*, *needs a change here*, or *does not exist here*, with the reason. The step is done when
   no item and no file is left without an answer.
2. **Move the pin.** Change the tag in `flake.nix`, run `nix flake update t3os`, and repair `runtime.nix` and `doctor.patch`
   until `nix build .#packages.x86_64-linux.runtime` passes.
   - For `doctor.patch`, apply it with `patch -p1` to a copy of the new doctor, repair what failed, read what applied with fuzz,
     and write the patch new with `diff -u`.
   - A new file that an installed one calls has to be installed too. A new file in `usr/local/share` gets installed by itself,
     so check that it does no harm on NixOS.
   - `--replace-fail` does not tell you about new Ubuntu paths. Search the built package for `/usr/bin`, `/usr/local`,
     `/var/lib/t3os`, `lib*.so`, names of Ubuntu's services such as `chrony`, and programs that Ubuntu has by default. Comments
     and paths for macOS may stay.
3. **Port the rest of the list.** For each item, ask what it means for a user who has turned that part off, and for a machine
   that is already running. If the old and the new part contradict each other there, such as a note that promises what the
   running service does not do, the machine has to solve that by itself. A note is enough only when nothing breaks until the
   next restart. Update `modules/AGENTS.md` when T3OS's note for agents changed.
4. **Prove it.** Each ported fix gets a check in `tests/` that fails without the fix, and you have seen it fail. Without KVM,
   push the check first and the fix after it, and read both runs on GitHub. New warnings of the doctor go into the list of
   expected ones in `tests/box.nix` only with a reason that is true for every test machine.
5. **Commit** as `feat: T3OS X.Y.Z`, with your list from step 1 in the message.

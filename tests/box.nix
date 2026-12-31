{ self }:
{ lib, pkgs, ... }:
let
  keys = import "${pkgs.path}/nixos/tests/ssh-keys.nix" pkgs;
  playwrightChromium = pkgs.fetchzip {
    url = "https://storage.googleapis.com/chrome-for-testing-public/159.0.8154.112/linux64/chrome-headless-shell-linux64.zip";
    hash = "sha256-NjvVMaNYZs0fP6kp7ieOKFzLynvJYxkHKVrUrmA6pXg=";
  };
in
{
  name = "t3os-box";

  nodes.box = {
    imports = [ self.nixosModules.default ];
    t3os.enable = true;
    t3os.browser.signedIn = true;
    users.users.agent.openssh.authorizedKeys.keys = [ keys.snakeOilEd25519PublicKey ];
    environment.etc = {
      "test/mcp.py".source = ./mcp.py;
      "test/login.py".source = ./login.py;
      "test/bin/tailscale".source = ./tailscale.sh;
      "test/page.html".text = "<title>hello from the page</title>";
      "test/other.html".text = "<title>hello from the other page</title>";
    };
    # A laptop that starts with its Wi-Fi blocked.
    networking.wireless.networks.home.psk = "not a real network";
    boot.kernelParams = [ "rfkill.default_state=0" ];
    boot.kernelModules = [ "mac80211_hwsim" ];
    boot.extraModprobeConfig = "options mac80211_hwsim radios=1";
    # A graphics card, as in every PC.
    virtualisation.qemu.options = [ "-device virtio-gpu-pci" ];
    virtualisation = {
      memorySize = 3072;
      cores = 4;
      diskSize = 8192;
    };
  };

  testScript = ''
    import json, shlex

    ssh = "ssh -n -i /root/key -o StrictHostKeyChecking=no -o LogLevel=ERROR agent@localhost "

    def agent(command: str) -> str:
        return box.succeed(ssh + shlex.quote(command))

    # After the restart below, the screens have to work although another account took their folder.
    box.wait_for_unit("multi-user.target")
    box.succeed("systemctl stop user@1000 && rm -rf /tmp/t3os-spaces && install -d -o nobody /tmp/t3os-spaces")
    # And the restart must not replace a file that somebody made by hand.
    box.succeed("test -L /etc/tmux.conf && rm /etc/tmux.conf && echo 'set -g mouse on' >/etc/tmux.conf && sync")

    with subtest("a watchdog that restarts the machine is not loaded again"):
        box.wait_for_file("/dev/watchdog0")
        box.succeed("test -e /var/lib/t3os/watchdog-try")
        box.crash()
        box.wait_for_unit("multi-user.target")
        assert "exec-condition" in box.succeed("systemctl show -P Result t3os-watchdog")
        box.fail("test -e /dev/watchdog0")
        box.succeed("touch -d '31 days ago' /var/lib/t3os/watchdog-try && systemctl start t3os-watchdog")
        box.wait_for_file("/dev/watchdog0")
        box.succeed("systemctl stop t3os-watchdog && test ! -e /var/lib/t3os/watchdog-try")

    box.wait_for_unit("user@1000.service")
    for unit in ["t3os-setup", "t3os-display", "t3os-wm", "t3os-panel", "t3os-spaced", "t3code"]:
        box.wait_for_unit(f"{unit}.service", "agent")
    box.wait_for_file("/tmp/t3os-spaces/ctl.sock")
    box.wait_for_open_port(3773)
    box.succeed("install -m 600 ${keys.snakeOilEd25519PrivateKey} /root/key")

    with subtest("Wi-Fi that starts blocked is turned on"):
        assert box.succeed("cat /sys/class/rfkill/*/soft").split() == ["0"]

    with subtest("programs for other distributions run"):
        agent("printf '#!/bin/bash\\necho $BASH_VERSION' >script && chmod +x script && ./script")
        ${lib.optionalString pkgs.stdenv.hostPlatform.isx86_64 ''agent("d=~/.cache/ms-playwright/chromium_headless_shell-1208; mkdir -p $d && cp -r ${playwrightChromium} $d/chrome-headless-shell-linux64")''}

    with subtest("npm installs global packages into the home folder"):
        assert agent("npm prefix -g").strip() == "/home/agent/.local"
        assert "/home/agent/.local/bin" in agent("echo $PATH")

    with subtest("tmux starts from the terminals Ghostty and kitty"):
        for terminal in ["xterm-ghostty", "xterm-kitty"]:
            agent(f"script -qec 'TERM={terminal} tmux -L {terminal} new-session true' /dev/null")

    def no_restarts() -> None:
        for unit in ["t3os-display", "t3os-wm", "t3os-panel", "t3os-spaced", "t3code"]:
            state = agent(f"systemctl --user show -P ActiveState -P NRestarts {unit}").split()
            assert set(state) == {"active", "0"}, f"{unit}: {state}"

    # The next tests restart some of them, which starts the count again.
    no_restarts()

    with subtest("a tmux.conf that somebody made by hand stays"):
        assert box.succeed("cat /etc/tmux.conf") == "set -g mouse on\n"
        box.succeed("rm /etc/tmux.conf && systemd-tmpfiles --create --prefix=/etc/tmux.conf && test -s /etc/tmux.conf")

    with subtest("the screen service comes back after a signal"):
        agent("kill $(systemctl --user show -P MainPID t3os-spaced) && sleep 1")
        box.wait_until_succeeds(ssh + "t3os-space list", timeout=60)

    with subtest("a Tailscale forward of the user on the port of the shared screen stays"):
        path = agent("systemctl --user show -P Environment t3os-spaced | grep -o 'PATH=.*'").strip().replace("PATH=", "PATH=/etc/test/bin:", 1)
        folder = "/run/user/1000/systemd/user/t3os-share.service.d"
        agent(f"mkdir -p {folder} && printf '[Service]\\nEnvironment={path}\\n' >{folder}/tailscale.conf && systemctl --user daemon-reload")
        box.wait_for_unit("t3os-browser.service", "agent")
        for forward, shown in [("5999 localhost:8080", False), ("5998 localhost:5998", True)]:
            agent(f"echo {forward} >forwards && systemctl --user restart t3os-share")
            assert agent("cat forwards").splitlines() == [forward] + ["5999 localhost:5999"] * shown, agent("cat forwards")
            command = "PATH=/etc/test/bin:$PATH t3os browser"
            if shown:
                box.wait_until_succeeds(ssh + shlex.quote(f"{command} | grep vnc://box-1:5999"), timeout=60)
            else:
                assert "tailnet" not in agent(command)
            assert "tailnet" not in agent(f"STATE=Stopped {command}")
        agent(f"echo 'Environment=STATE=Stopped' >>{folder}/tailscale.conf && systemctl --user daemon-reload")
        agent("echo 5998 localhost:5998 >forwards && ! systemctl --user restart t3os-share")
        assert agent("cat forwards") == "5998 localhost:5998\n", "shared without a connection"
        agent(f"rm -r {folder} && systemctl --user daemon-reload")

    # So that it runs only when the next tests start it.
    box.succeed("systemctl stop t3os-renew-screens.timer t3os-renew-screens.service")

    no_screens = ssh + shlex.quote('screens=$(t3os-space list) && test -z "$screens"')

    with subtest("an update brings its settings to the window managers and the tmux that run"):
        agent("systemd-run --user --quiet --collect --unit=private -E PATH sh -c 'sleep 600 | t3os-space hold'")
        box.wait_until_succeeds(ssh + shlex.quote("t3os-space list | grep manual"))
        displays = [":99", agent("t3os-space list | cut -f2").strip()]
        for display in displays:
            box.wait_until_succeeds(ssh + shlex.quote(f"DISPLAY={display} xprop -root _OB_THEME | grep t3os"), timeout=60)
            agent(f"DISPLAY={display} xprop -root -f _OB_THEME 8u -set _OB_THEME old")
        # A name that starts with a dot is a hidden file.
        agent("CLAUDE_CODE_SESSION_ID=somebody tmux -L .old -f /dev/null new-session -d sleep 600")
        panel = agent("systemctl --user show -P MainPID t3os-panel")

        box.succeed("touch -h /run/current-system && systemctl start t3os-renew-screens")
        for display in displays:
            box.wait_until_succeeds(ssh + shlex.quote(f"DISPLAY={display} xprop -root _OB_THEME | grep t3os"), timeout=60)
        assert agent("systemctl --user show -P MainPID t3os-panel") != panel
        agent("tmux -L .old new-session -d 'env >job; exec sleep 600'")
        box.wait_until_succeeds(ssh + "test -s job", timeout=60)
        agent("! grep somebody job")

        panel = agent("systemctl --user show -P MainPID t3os-panel")
        agent("tmux -L .old kill-server; CLAUDE_CODE_SESSION_ID=somebody tmux -L .old -f /dev/null new-session -d sleep 600")
        box.succeed("systemctl start t3os-renew-screens")
        assert agent("systemctl --user show -P MainPID t3os-panel") == panel, "without a switch, it replaces the bar again"
        agent("tmux -L .old show-environment -g | grep -x -- -CLAUDE_CODE_SESSION_ID")
        agent("tmux -L .old kill-server; systemctl --user stop private")
        box.wait_until_succeeds(no_screens)

    with subtest("an update replaces the screen service when no agent has a screen"):
        def daemon() -> str:
            return agent("tr '\\0' ' ' </proc/$(systemctl --user show -P MainPID t3os-spaced)/cmdline")

        dropin = "/run/user/1000/systemd/user/t3os-spaced.service.d"
        # As in T3OS 0.0.8, it does not tell Chrome where to save files.
        agent(f"sed 's|chrome/Default/Preferences|chrome/Default/none|' $(readlink -f $(command -v t3os-space)) >old-version && chmod +x old-version && mkdir -p {dropin}")
        agent(f"printf '[Service]\\nExecStart=\\nExecStart=%s daemon\\n' ~/old-version >{dropin}/old.conf")
        agent(f"systemctl --user daemon-reload && systemctl --user restart t3os-spaced && rm {dropin}/old.conf && systemctl --user daemon-reload")
        box.wait_until_succeeds(ssh + "t3os-space list")
        request = json.dumps({"id": 1, "method": "tools/call", "params": {"name": "screen_info", "arguments": {}}})
        info = agent(f"coproc M {{ python3 /run/current-system/sw/lib/t3os/desktop_mcp.py; }}; echo {shlex.quote(request)} >&''${{M[1]}}; read -rt 60 line <&''${{M[0]}}; echo $line")
        assert "downloads in the user's normal download folder." in info, info
        agent("systemd-run --user --quiet --unit=hold -E PATH sh -c 'sleep 600 | t3os-space hold'")
        box.wait_until_succeeds(ssh + shlex.quote("t3os-space list | grep manual"))
        box.succeed("systemctl start t3os-renew-screens")
        assert "old-version" in daemon(), daemon()
        agent("systemctl --user stop hold")
        box.wait_until_succeeds(no_screens)
        box.succeed("systemctl start t3os-renew-screens")
        assert "old-version" not in daemon(), daemon()
        box.wait_until_succeeds(ssh + "t3os-space list")

    with subtest("each agent session has its own screen, on a machine with a graphics card"):
        box.succeed("test -e /dev/dri/renderD128")
        # T3 Code starts agents from a user service. Bash ignores BASH_ENV right below sshd.
        print(agent("systemd-run --user --quiet --pipe --wait -E PATH python3 /etc/test/mcp.py"))
        box.copy_from_machine("/tmp/screen.png")

    with subtest("a server outlives the session that started it"):
        print(agent("cd /etc/test && t3os run web -- python3 -m http.server 4000"))
        assert "hello from the page" in agent("curl -fsS localhost:4000/page.html")
        listed = agent("t3os ps")
        assert "http://box:4000" in listed and "stops in 3 d" in listed, listed
        agent("t3os stop web")
        box.fail("curl -fsS localhost:4000")
        box.fail(ssh + shlex.quote("t3os run broken -- false"))

    with subtest("a login survives a restart of the browser"):
        print(agent("t3os browser"))
        print(agent("python3 /etc/test/login.py"))

    with subtest("no service of the screens had to restart"):
        no_restarts()

    with subtest("upstream's doctor finds nothing broken"):
        normal_on_a_healthy_pc = {"sandbox.harness"}
        no_internet = {"boot.clock", "boot.time-sync"}
        not_in_this_test = {"tools.agent-updates", "limits.swap", "limits.reflink", "limits.disk"}
        expected = normal_on_a_healthy_pc | no_internet | not_in_this_test
        # It runs all checks at once with short timeouts, which a busy test machine can miss.
        for _ in range(3):
            _, out = box.execute(ssh + "t3os-doctor --json local")
            checks = json.loads(out)
            checks = (checks[0] if isinstance(checks, list) else checks)["checks"]
            for name, check in checks.items():
                print(f"{check['status']:5} {name:24} {check['detail']}")
            failed = {name for name, check in checks.items() if check["status"] == "FAIL"}
            warned = {name for name, check in checks.items() if check["status"] == "WARN"} - expected
            if not failed | warned:
                break
        assert not failed | warned, failed | warned
        # Upstream lists these as not built yet.
        for name in ["jobs.runner", "screen.agent-browser"]:
            assert checks[name]["status"] == "ok", checks[name]
        assert "open to the internet: TCP 22, UDP 41641" in checks["sandbox.firewall"]["detail"]
  '';
}

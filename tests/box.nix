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

    with subtest("an update replaces the screen service when no agent has a screen"):
        def daemon() -> str:
            return agent("tr '\\0' ' ' </proc/$(systemctl --user show -P MainPID t3os-spaced)/cmdline")

        dropin = "/run/user/1000/systemd/user/t3os-spaced.service.d"
        agent(f"cp $(readlink -f $(command -v t3os-space)) old-version && mkdir -p {dropin}")
        agent(f"printf '[Service]\\nExecStart=\\nExecStart=%s daemon\\n' ~/old-version >{dropin}/old.conf")
        agent(f"systemctl --user daemon-reload && systemctl --user restart t3os-spaced && rm {dropin}/old.conf && systemctl --user daemon-reload")
        box.wait_until_succeeds(ssh + "t3os-space list")
        agent("systemd-run --user --quiet --unit=hold -E PATH sh -c 'sleep 600 | t3os-space hold'")
        box.wait_until_succeeds(ssh + shlex.quote("t3os-space list | grep manual"))
        box.succeed("systemctl start t3os-renew-screens")
        assert "old-version" in daemon(), daemon()
        agent("systemctl --user stop hold")
        box.wait_until_fails(ssh + shlex.quote("t3os-space list | grep manual"))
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
        for unit in ["t3os-display", "t3os-wm", "t3os-panel", "t3os-spaced", "t3code"]:
            state = agent(f"systemctl --user show -P ActiveState -P NRestarts {unit}").split()
            assert set(state) == {"active", "0"}, f"{unit}: {state}"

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

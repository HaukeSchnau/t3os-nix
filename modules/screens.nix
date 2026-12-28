{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.t3os;
  inherit (cfg.packages) runtime;
  userService = import ./user-service.nix { inherit config lib; };
in
{
  config = lib.mkIf cfg.enable {
    environment.systemPackages = [
      runtime
      pkgs.tigervnc
      pkgs.openbox
      pkgs.tint2
      pkgs.feh
      pkgs.xterm
      pkgs.xdotool
      pkgs.xauth
      pkgs.xdpyinfo
      pkgs.xmodmap
      pkgs.xprop
      pkgs.xrandr
      pkgs.xrdb
      pkgs.xset
      pkgs.xwininfo
      pkgs.gtk3 # gtk-launch, for the menu
      pkgs.mesa-demos
      pkgs.vulkan-tools
      pkgs.xdg-utils
    ];
    services.udev.packages = [ runtime ];
    environment.pathsToLink = [
      "/lib/t3os"
      "/share/themes"
    ];
    environment.etc = {
      "xdg/t3os".source = "${runtime}/etc/xdg/t3os";
      "xdg/gtk-3.0/settings.ini".text = "[Settings]\ngtk-application-prefer-dark-theme=1\n";
      "xdg/gtk-4.0/settings.ini".text = "[Settings]\ngtk-application-prefer-dark-theme=1\n";
    };
    programs.dconf = {
      enable = true;
      profiles.user.databases = [
        { settings."org/gnome/desktop/interface".color-scheme = "prefer-dark"; }
      ];
    };
    services.gnome.at-spi2-core.enable = true;

    fonts.packages = [
      runtime
      pkgs.noto-fonts
      pkgs.noto-fonts-cjk-sans
      pkgs.noto-fonts-color-emoji
      pkgs.liberation_ttf
      pkgs.dejavu_fonts
    ];

    systemd.tmpfiles.rules = [
      # Keep the control socket when /tmp is cleaned.
      "x /tmp/t3os-spaces"
      "d /tmp/.X11-unix 1777 root root -"
      # Playwright looks here for `channel: "chrome"`.
      "L+ /opt/google/chrome/chrome - - - - ${runtime.stable}/bin/google-chrome"
    ];

    systemd.user.services = lib.mapAttrs (_: userService) (
      {
        t3os-setup = {
          description = "VNC password and desktop MCP server of the agent account";
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
          };
          script = ''
            umask 077
            conf=$HOME/.config/t3os
            mkdir -p "$conf" "$HOME/Code"
            if [[ ! -s $conf/vncpasswd ]]; then
              [[ -s $conf/vnc-password ]] ||
                python3 -c 'import secrets
            print("".join(secrets.choice("abcdefghijkmnopqrstuvwxyz23456789") for _ in range(8)), end="")' >"$conf/vnc-password"
              vncpasswd -f <"$conf/vnc-password" >"$conf/vncpasswd.new"
              mv "$conf/vncpasswd.new" "$conf/vncpasswd"
            fi

            # Claude Code has no system-wide file that adds a server and keeps the user's own.
            want=${lib.escapeShellArg (lib.concatStringsSep " " runtime.desktopMcp)}
            have=$(jq -r '.mcpServers.desktop | "\(.command) \(.args | join(" "))"' "$HOME/.claude.json" 2>/dev/null || true)
            if [[ $have != "$want" ]]; then
              claude mcp remove --scope user desktop >/dev/null 2>&1 || true
              claude mcp add --scope user desktop -- ${lib.escapeShellArgs runtime.desktopMcp}
            fi
          '';
        };

        t3os-display = {
          description = "Shared agent screen (Xvnc :99)";
          after = [ "t3os-setup.service" ];
          wants = [ "t3os-setup.service" ];
          script = ''
            # At boot the GPU driver can still be loading.
            for _ in $(seq 60); do
              gpu=$(ls /dev/dri/renderD* 2>/dev/null | head -n 1 || true)
              [[ -z $gpu ]] || break
              sleep 0.5
            done
            exec Xvnc :99 -geometry 1440x900 -depth 24 -localhost -rfbport 5999 \
              -SecurityTypes VncAuth -PasswordFile "$HOME/.config/t3os/vncpasswd" -AlwaysShared \
              -desktop "$(uname -n)" ''${gpu:+-rendernode "$gpu"}
          '';
        };

        t3os-wm = {
          description = "Window manager of the shared agent screen";
          after = [ "t3os-display.service" ];
          wants = [ "t3os-display.service" ];
          environment.DISPLAY = ":99";
          # Not in the main process: the bar and the private screens start after this unit.
          preStart = ''
            for _ in $(seq 200); do
              [[ ! -S /tmp/.X11-unix/X99 ]] || exit 0
              sleep 0.2
            done
            exit 1
          '';
          serviceConfig.ExecStart = "${lib.getExe' pkgs.openbox "openbox"} --config-file /etc/xdg/t3os/openbox-rc.xml";
        };

        t3os-panel = {
          description = "Bar of the shared agent screen";
          after = [ "t3os-wm.service" ];
          wants = [ "t3os-wm.service" ];
          environment.DISPLAY = ":99";
          serviceConfig.ExecStart = "${runtime}/lib/t3os/panel main";
        };

        t3os-spaced = {
          description = "Creates a private screen for each agent session";
          after = [ "t3os-wm.service" ];
          wants = [ "t3os-wm.service" ];
          serviceConfig.ExecStart = "${runtime}/bin/t3os-space daemon";
        };

      }
      // lib.optionalAttrs config.services.tailscale.enable {
        t3os-share = {
          description = "Share the agent screen on the tailnet";
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            # Until the machine joins a tailnet.
            RestartSec = "5min";
          };
          script = "timeout 10 tailscale serve --bg --tcp 5999 tcp://localhost:5999";
        };
      }
    );

    # A restart of the screens closes their windows, so an update leaves the old version running. This
    # replaces it when no agent has a screen. A system service, because an update starts no new user units.
    systemd.services.t3os-renew-screens = {
      description = "Use the new version of the agent screens";
      startAt = "*:0/10";
      path = [ runtime ];
      serviceConfig = {
        Type = "oneshot";
        User = cfg.user;
        TimeoutStartSec = "1min";
      };
      script = ''
        export XDG_RUNTIME_DIR=/run/user/$UID
        pid=$(systemctl --user show -P MainPID t3os-spaced)
        [[ $pid != 0 ]] || exit 0
        ! grep -qzxF ${runtime}/bin/t3os-space "/proc/$pid/cmdline" || exit 0
        screens=$(t3os-space list)
        [[ -n $screens ]] || systemctl --user restart t3os-spaced
      '';
    };

    systemd.user.slices."t3os-space-" = {
      overrideStrategy = "asDropin";
      sliceConfig = {
        MemoryMax = "6G";
        MemorySwapMax = "1G";
      };
    };
  };
}

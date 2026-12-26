{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.t3os;
  inherit (cfg.packages) runtime;
  toml = pkgs.formats.toml { };
  json = pkgs.formats.json { };
  userService = import ./user-service.nix { inherit config lib; };
  shellHook = "${runtime.stable}/lib/t3os/agent-shell.sh";
  instructions = builtins.readFile ./AGENTS.md + cfg.extraInstructions;
in
{
  options.t3os = {
    extraInstructions = lib.mkOption {
      type = lib.types.lines;
      default = "";
      description = "Added to the note about this machine that every Claude Code and Codex session gets.";
    };
    t3code = {
      enable = lib.mkEnableOption "the T3 Code server" // {
        default = true;
      };
      lan = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Whether devices on the local network and the tailnet can pair with T3 Code directly. The
          connection is plain HTTP. Turn it off in an office or a dorm.
        '';
      };
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [
      cfg.packages.claude-code
      cfg.packages.codex
      cfg.packages.opencode
      cfg.packages.ccusage
      cfg.packages.t3code
    ];

    environment.etc = {
      "t3os/AGENTS.md".text = instructions;
      "t3os/history.jsonl".text = runtime.history + "\n";

      "claude-code/CLAUDE.md".text = instructions;
      "claude-code/managed-settings.json".source = json.generate "managed-settings.json" {
        env = {
          BASH_ENV = shellHook;
          T3OS_AGENT = "claude";
        };
        # Bash skips BASH_ENV when its input is a socket, so the hook sources the file too.
        hooks.SessionStart = [
          {
            hooks = [
              {
                type = "command";
                command = ''case "$CLAUDE_ENV_FILE" in */session-env/*/sessionstart-hook-*.sh) echo '. ${shellHook}' >> "$CLAUDE_ENV_FILE" ;; esac'';
              }
            ];
          }
        ];
      };

      "codex/config.toml".source = toml.generate "codex-config.toml" {
        mcp_servers.desktop = {
          command = lib.head runtime.desktopMcp;
          args = lib.tail runtime.desktopMcp;
          # `codex exec` can't answer, and the tools only touch the session's own screen.
          default_tools_approval_mode = "approve";
        };
      };
      "codex/managed_config.toml".source = toml.generate "codex-managed-config.toml" {
        developer_instructions = instructions;
        # A snapshot can restore the first DISPLAY after BASH_ENV ran.
        features.shell_snapshot = false;
        shell_environment_policy.set = {
          BASH_ENV = shellHook;
          T3OS_AGENT = "codex";
        };
      };
    };

    systemd.user.services.t3code = lib.mkIf cfg.t3code.enable (userService {
      description = "T3 Code server";
      after = [ "t3os-setup.service" ];
      wants = [ "t3os-setup.service" ];
      environment.T3CODE_LAN = lib.boolToString cfg.t3code.lan;
      # The machine never sleeps, and a headless session can't hold logind's inhibitor.
      preStart = ''
        settings=$HOME/.t3/userdata/settings.json
        if [[ ! -e $settings ]]; then
          (umask 077; mkdir -p "''${settings%/*}"; echo '{"keepAwakeWhileAgentsWork":false}' >"$settings")
        fi
      '';
      # From here on, what `t3 service install` writes.
      startLimitIntervalSec = 300;
      startLimitBurst = 5;
      serviceConfig = {
        ExecStart = "${lib.getExe' cfg.packages.t3code "t3"} serve";
        WorkingDirectory = "%h";
        KillMode = "mixed";
        OOMPolicy = "continue";
        Restart = "always";
        RestartSec = 5;
        CPUWeight = 1000;
        IOWeight = 1000;
        MemoryLow = "1536M";
        OOMScoreAdjust = 100;
      };
    });
  };
}

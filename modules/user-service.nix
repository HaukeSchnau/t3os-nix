{ config, lib }:

let
  cfg = config.t3os;
  inherit (config.users.users.${cfg.user}) home;
  path = lib.concatStringsSep ":" (
    [ "/run/wrappers/bin" ]
    ++ lib.filter (dir: !lib.hasInfix "$" dir) (
      map (
        profile: lib.replaceStrings [ "$HOME" "$USER" ] [ home cfg.user ] profile + "/bin"
      ) config.environment.profiles
    )
  );
in
service:
lib.recursiveUpdate {
  wantedBy = [ "default.target" ];
  unitConfig.ConditionUser = cfg.user;
  # A restart of T3 Code stops all agents, and one of the screens closes their windows.
  restartIfChanged = false;
  environment.PATH = lib.mkForce path;
  serviceConfig = {
    Restart = "on-failure";
    RestartSec = 10;
  };
} service

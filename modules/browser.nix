{ config, lib, ... }:

let
  cfg = config.t3os;
  userService = import ./user-service.nix { inherit config lib; };
in
{
  options.t3os.browser.signedIn = lib.mkEnableOption ''
    a browser on the shared screen that keeps its logins. You sign in once over VNC. Every agent on this
    machine can then use every account in it
  '';

  config = lib.mkIf (cfg.enable && cfg.browser.signedIn) {
    systemd.user.services.t3os-browser = userService {
      description = "Browser that stays signed in";
      after = [ "t3os-wm.service" ];
      wants = [ "t3os-wm.service" ];
      environment.DISPLAY = ":99";
      serviceConfig = {
        # Chrome allows remote debugging only with a profile of its own. Without --restore-last-session,
        # logins that a website limits to the browser session end with every restart.
        ExecStart = lib.concatStringsSep " " [
          "${cfg.packages.runtime}/bin/google-chrome"
          "--user-data-dir=%h/.local/share/t3os/browser"
          "--remote-debugging-port=9222"
          "--restore-last-session"
          "--hide-crash-restore-bubble"
          "--no-first-run"
          "--no-default-browser-check"
          "--password-store=basic"
          "--ozone-platform=x11"
          "--force-dark-mode"
        ];
        # Somebody can close the window.
        Restart = "always";
        # Chrome writes its cookies when its main process ends in peace.
        KillMode = "mixed";
      };
    };

    t3os.extraInstructions = ''
      - A browser with your user's logins runs on the shared screen. Use it only for a website that needs such a login, and only for what your user asked for: you act as your user there. Connect to it, for example with Playwright's `chromium.connectOverCDP("http://localhost:9222")`, open your own tab, and close only that tab. Never close the browser, sign out, or change account settings. If a login is missing, ask your user to sign in there: `t3os browser` prints where.
    '';
  };
}

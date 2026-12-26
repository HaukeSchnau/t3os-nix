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
      - **For a website that needs a login, use the shared browser and not your own screen.** It keeps your user's logins. This replaces the rule above about login pages. Connect to it and open a tab in its existing context, because a new context has no logins. With Playwright: `const browser = await chromium.connectOverCDP("http://localhost:9222"); const page = await browser.contexts()[0].newPage();`. If a login is missing, ask your user to sign in there: `t3os browser` prints where.
      - You act as your user in the shared browser. Do only what your user asked for. Close only your own tab, never the browser. Do not sign out, and do not change account settings.
    '';
  };
}

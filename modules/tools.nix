{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.t3os;
in
{
  config = lib.mkIf cfg.enable {
    environment.systemPackages = with pkgs; [
      (writers.writePython3Bin "t3os" { doCheck = false; } (builtins.readFile ../bin/t3os.py))
      # SSH sends the name of the terminal. ncurses has Ghostty and kitty, but not under the names that they send.
      # Their own entries can do more, so those win if somebody has them.
      (lib.lowPrio (
        runCommand "t3os-terminfo" { } ''
          mkdir -p $out/share/terminfo/x
          ln -s ${ncurses}/share/terminfo/g/ghostty $out/share/terminfo/x/xterm-ghostty
          ln -s ${ncurses}/share/terminfo/k/kitty $out/share/terminfo/x/xterm-kitty
        ''
      ))
      bc
      btop
      bubblewrap
      bun
      cargo
      cloc
      delta
      dig
      fd
      ffmpeg
      file
      fnm
      gcc
      gh
      git
      git-lfs
      gnumake
      go
      hyperfine
      imagemagick
      jq
      just
      lazygit
      lsof
      nixfmt
      nodejs
      openssl
      pciutils
      perf
      pkg-config
      pnpm
      (python3.withPackages (python: [
        python.pip
        python.pillow
        python.pyatspi
        python.pygobject3
      ]))
      ripgrep
      rsync
      rustc
      sqlite
      strace
      tig
      tmux
      tokei
      unzip
      usbutils
      uv
      wget
      xvfb-run
      yt-dlp
    ];

    # `npm install -g`, `cargo install`, `go install` and curl installers write here.
    environment.profiles = lib.mkAfter [
      "$HOME/.local"
      "$HOME/.cargo"
      "$HOME/.bun"
      "$HOME/go"
    ];
    environment.sessionVariables = {
      NPM_CONFIG_PREFIX = "$HOME/.local";
      # Wheels need the libraries of nix-ld. uv's own Python gets them, the one from nixpkgs doesn't.
      UV_PYTHON_PREFERENCE = "only-managed";
      # Playwright asks ldd, which doesn't know nix-ld.
      PLAYWRIGHT_SKIP_VALIDATE_HOST_REQUIREMENTS = "1";
    };

    services.envfs.enable = lib.mkDefault true;

    programs.nix-ld = {
      enable = true;
      libraries = with pkgs; [
        alsa-lib
        at-spi2-atk
        at-spi2-core
        cairo
        cups
        dbus
        expat
        fontconfig
        freetype
        gdk-pixbuf
        glib
        gtk3
        icu
        libdrm
        libgbm
        libgcc
        libGL
        libnotify
        libpulseaudio
        libsecret
        libuuid
        libx11
        libxcb
        libxcomposite
        libxcursor
        libxdamage
        libxext
        libxfixes
        libxi
        libxkbcommon
        libxrandr
        libxrender
        libxscrnsaver
        libxshmfence
        libxtst
        nspr
        nss
        pango
        vulkan-loader
        wayland
      ];
    };

    # A tmux server keeps the variables of the agent that started it, and then all its jobs end with that agent's
    # screen. Only if there is no such file: somebody can have made one by hand, and environment.etc would replace it.
    # With another file, t3os-renew-screens tells the server. In an overlay, the link would hide a later file.
    systemd.tmpfiles.rules = lib.mkIf (!config.system.etc.overlay.enable) [
      "L /etc/tmux.conf - - - - ${cfg.packages.runtime.stable}/lib/t3os/tmux.conf"
    ];

    programs.direnv.enable = lib.mkDefault true;

    documentation.doc.enable = lib.mkDefault false;

    nix.settings = {
      experimental-features = [
        "nix-command"
        "flakes"
      ];
      trusted-users = [ cfg.user ];
      substituters = [ "https://cache.numtide.com" ];
      trusted-public-keys = [ "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g=" ];
      min-free = lib.mkDefault (5 * 1024 * 1024 * 1024);
      max-free = lib.mkDefault (20 * 1024 * 1024 * 1024);
    };
    nix.gc = {
      automatic = lib.mkDefault true;
      dates = lib.mkDefault "daily";
      options = lib.mkDefault "--delete-older-than 7d";
    };
  };
}

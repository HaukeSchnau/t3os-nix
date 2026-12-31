{
  lib,
  stdenvNoCC,
  src,
  google-chrome,
  libx11,
  openbox,
  openssl,
  python3,
}:

let
  # Agents keep these paths in their own settings, so they must outlive a system generation.
  stable = "/run/current-system/sw";
  release = lib.listToAttrs (
    map (line: lib.nameValuePair (lib.head line) (lib.last line)) (
      lib.filter (line: lib.length line == 2) (
        map (lib.splitString "=") (lib.splitString "\n" (builtins.readFile "${src}/VERSION"))
      )
    )
  );
in
stdenvNoCC.mkDerivation {
  pname = "t3os-runtime";
  inherit (release) version;
  inherit src;

  patches = [
    ./doctor.patch
    ./desktop.patch
  ];

  buildInputs = [ python3 ];

  dontConfigure = true;

  buildPhase = ''
    runHook preBuild

    cd stick/root
    install -m 755 ../../bin/t3os-doctor usr/local/bin/t3os-doctor

    substituteInPlace usr/local/lib/t3os/panel \
      --replace-fail 'art=/usr/local/share/t3os' "art=$out/share/t3os"
    substituteInPlace usr/local/bin/t3os-space \
      --replace-fail '"libcrypto.so.3"' '"${lib.getLib openssl}/lib/libcrypto.so.3"' \
      --replace-fail '"xtigervncviewer", ["xtigervncviewer"' '"vncviewer", ["vncviewer"' \
      --replace-fail '*(["-rendernode", gpu[0]] if gpu else []), options=' 'options='
    substituteInPlace usr/local/lib/t3os/wait_button.py \
      --replace-fail '"libX11.so.6"' '"${lib.getLib libx11}/lib/libX11.so.6"'
    substituteInPlace usr/local/bin/t3os-doctor \
      --replace-fail /usr/bin/python3 ${stable}/bin/python3 \
      --replace-fail hw-watchdog-load.service t3os-watchdog.service
    substituteInPlace usr/local/bin/google-chrome \
      --replace-fail /usr/bin/google-chrome-stable ${lib.getExe google-chrome}
    for file in usr/local/bin/{google-chrome,t3os-space,t3os-doctor} \
      usr/local/lib/t3os/{panel,desktop_mcp.py}; do
      substituteInPlace "$file" --replace-fail /usr/local ${stable}
    done
    substituteInPlace usr/local/lib/t3os/release \
      --replace-fail /var/lib/t3os/history.jsonl /etc/t3os/history.jsonl

    # Upstream makes its window manager settings from Openbox's own with this sed command.
    sed -n '/^sed -e .*Clearlooks/,/>\/etc\/xdg\/t3os\/openbox-rc.xml$/p' \
      usr/local/sbin/t3os-desktop-setup >openbox-rc.sh
    substituteInPlace openbox-rc.sh \
      --replace-fail /etc/xdg/openbox/rc.xml ${openbox}/etc/xdg/openbox/rc.xml \
      --replace-fail '>/etc/xdg/t3os/openbox-rc.xml' '>etc/xdg/t3os/openbox-rc.xml'
    bash openbox-rc.sh
    substituteInPlace etc/tmux.conf --replace-fail /usr/local ${stable}
    grep -q '<name>t3os</name>' etc/xdg/t3os/openbox-rc.xml

    # An edit above can still fit and leave broken code.
    python3 -c 'import ast, sys; [ast.parse(open(file).read(), file) for file in sys.argv[1:]]' \
      usr/local/bin/{t3os-space,t3os-doctor} usr/local/lib/t3os/{release,desktop_mcp.py,wait_button.py}

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall

    mkdir -p $out/{bin,lib/t3os,etc/xdg}
    cp -r etc/xdg/t3os $out/etc/xdg/
    cp -r usr/local/share $out/share
    # Only for the D-Bus of Ubuntu, which waits a minute for a portal that cannot start. The one of NixOS does not, and
    # this file could take the place of the portal on a machine with a desktop.
    rm -r $out/share/dbus-1
    install -m 755 usr/local/bin/{google-chrome,t3os-space,t3os-doctor} $out/bin/
    install -m 755 usr/local/lib/t3os/{panel,release} $out/lib/t3os/
    install -m 644 etc/tmux.conf usr/local/lib/t3os/{agent-shell.sh,desktop_mcp.py,wait_button.py} $out/lib/t3os/
    install -D -m 644 -t $out/lib/udev/rules.d etc/udev/rules.d/90-t3os-apple-ssd.rules
    ln -s ${lib.getExe google-chrome} $out/bin/google-chrome-stable

    runHook postInstall
  '';

  passthru = {
    inherit stable;
    desktopMcp = [
      "${stable}/bin/python3"
      "${stable}/lib/t3os/desktop_mcp.py"
    ];
    history = builtins.toJSON {
      inherit (release) version;
      stage = release.stage or null;
      commit = src.rev or null;
    };
  };

  meta = {
    description = "Agent screens, desktop MCP server and doctor of T3OS, patched for NixOS";
    homepage = "https://github.com/pingdotgg/t3os";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
  };
}

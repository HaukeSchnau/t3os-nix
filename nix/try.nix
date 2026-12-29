{
  coreutils,
  curl,
  flock,
  gawk,
  gnugrep,
  openssh,
  qemu_kvm,
  writeShellApplication,
}:
writeShellApplication {
  name = "try";
  runtimeInputs = [
    coreutils
    curl
    flock
    gawk
    gnugrep
    openssh
    qemu_kvm
  ];
  text = builtins.readFile ../lib/try.sh;
}

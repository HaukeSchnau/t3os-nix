# nixos-anywhere replaces this file with what it finds on the machine.
{
  nixpkgs.hostPlatform = "x86_64-linux";
  boot.initrd.availableKernelModules = [
    "ahci"
    "nvme"
    "sd_mod"
    "usb_storage"
    "xhci_pci"
    "virtio_blk"
    "virtio_pci"
    "virtio_scsi"
  ];
}

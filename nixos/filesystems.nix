{ ... }:

{
  # pine started as an Ubuntu 24.04 cloud image and was converted to nixos in
  # place: nixos-anywhere's installer is ~485M, and the kernel won't kexec an
  # image bigger than half of pine's 848M of RAM. so nixos runs on the image's
  # partitions, found by the labels the image gave them:
  #   vda1  cloudimg-rootfs  /
  #   vda14 (bios boot)      grub's core image
  #   vda15 UEFI             unused; pine boots legacy BIOS
  #   vda16 BOOT             /boot
  fileSystems."/" = {
    device = "/dev/disk/by-label/cloudimg-rootfs";
    fsType = "ext4";
    options = [
      "discard"
      "commit=30"
    ];
  };
  fileSystems."/boot" = {
    device = "/dev/disk/by-label/BOOT";
    fsType = "ext4";
  };
  boot.loader.grub.device = "/dev/vda";
}

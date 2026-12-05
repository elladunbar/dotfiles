{ ... }:

{
  # convert-ubuntu.sh installs nixos on top of a running ubuntu and leaves
  # /etc/NIXOS_LUSTRATE behind. on the next boot, this moves everything but
  # /nix and /boot to /old-root and copies back the paths listed in that file.
  # the scripted stage 1 used to do this itself, but it was removed from
  # nixpkgs and systemd stage 1 has no equivalent, so this is the old logic as
  # an initrd service. it runs once: afterwards the file is in /old-root/etc
  boot.initrd.systemd.services.lustrate = {
    description = "Move the previous OS to /old-root";
    wantedBy = [ "initrd.target" ];
    requires = [ "sysroot.mount" ];
    after = [ "sysroot.mount" ];
    # before anything is mounted under /sysroot: a mount point can't be moved
    before = [
      "sysroot-run.mount"
      "initrd-fs.target"
    ];
    unitConfig = {
      DefaultDependencies = false;
      ConditionPathExists = "/sysroot/etc/NIXOS_LUSTRATE";
    };
    serviceConfig.Type = "oneshot";
    script = ''
      set -euo pipefail
      root=/sysroot

      mkdir -m 0755 "$root/old-root.tmp"
      for d in "$root"/*; do
        case "$d" in
          "$root/nix" | "$root/boot" | "$root/old-root.tmp") continue ;;
        esac
        mv "$d" "$root/old-root.tmp/"
      done
      mv "$root/old-root.tmp" "$root/old-root"

      mkdir -m 0755 -p "$root/etc"
      touch "$root/etc/NIXOS"
      while read -r keep; do
        [ -n "$keep" ] || continue
        echo "keeping /$keep"
        mkdir -m 0755 -p "$root/$(dirname "$keep")"
        cp -a "$root/old-root/$keep" "$root/$keep"
      done < "$root/old-root/etc/NIXOS_LUSTRATE"
    '';
  };
}

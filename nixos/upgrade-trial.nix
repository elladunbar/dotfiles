{ config, pkgs, ... }:
let
  # river-birch deploys pine by booting the new system once on trial, with the
  # old one still grub's default, and confirms it from outside once pine is
  # reachable and serving (pine-upgrade.nix on river-birch). until then any
  # reboot lands on the old system: the deadline below, a kernel panic
  # (panic=10), or a reset from the IONOS console. pine has no watchdog
  # device, so a boot that hangs without panicking still needs that reset
  dir = "/var/lib/upgrade-trial";
  # the trial system's store path; exists only while a trial is pending
  marker = "${dir}/system";
  # headscale's state from just before the trial (one, replaced each time):
  # an upgrade can migrate its db past what the old headscale can read
  snapshot = "${dir}/headscale";
  profile = "/nix/var/nix/profiles/system";
  readlink = "${pkgs.coreutils}/bin/readlink";

  start = pkgs.writeShellApplication {
    name = "upgrade-trial-start";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gnugrep
      pkgs.grub2
      config.nix.package
      config.systemd.package
    ];
    text = ''
      new=$(readlink -f "$1")
      old=$(readlink -f /run/current-system)
      if [ -e ${marker} ]; then
        echo "a trial of $(cat ${marker}) is already pending" >&2
        exit 1
      fi
      if [ "$new" = "$old" ]; then
        echo "already running $new"
        exit 0
      fi
      if [ ! -x "$new/bin/switch-to-configuration" ]; then
        echo "$new is not a nixos system" >&2
        exit 1
      fi

      # put things back if anything below fails
      undo() {
        set +e # every step, even if one fails
        if [ "$(readlink -f ${profile})" != "$old" ]; then
          nix-env --profile ${profile} --set "$old"
        fi
        "$old/bin/switch-to-configuration" boot
        grub-editenv /boot/grub/grubenv unset next_entry
        systemctl start headscale
      }
      trap undo EXIT

      # stopped, so the db and its wal agree
      systemctl stop headscale
      rm -rf ${snapshot}.new
      cp -a /var/lib/headscale ${snapshot}.new
      rm -rf ${snapshot}
      mv ${snapshot}.new ${snapshot}

      # the new system goes into the profile, so grub lists it under all
      # configurations, but the bootloader is installed from the old one,
      # which keeps the old one as the default entry
      nix-env --profile ${profile} --set "$new"
      "$old/bin/switch-to-configuration" boot

      # boot the new one once (grub clears next_entry before booting it)
      gen=$(readlink ${profile})
      gen=''${gen#system-}
      gen=''${gen%-link}
      title=$(grep -o "menuentry \"NixOS - Configuration $gen ([^\"]*)\"" /boot/grub/grub.cfg \
        | head -n 1 | cut -d '"' -f 2)
      if [ -z "$title" ]; then
        echo "no grub entry for generation $gen" >&2
        exit 1
      fi
      grub-editenv /boot/grub/grubenv set "next_entry=NixOS - All configurations>$title"

      echo "$new" > ${marker}
      trap - EXIT
      # in a few seconds, so this ssh session ends cleanly first
      systemd-run --unit=upgrade-trial-reboot --on-active=5s systemctl reboot
      echo "rebooting into $title on trial"
    '';
  };

  confirm = pkgs.writeShellApplication {
    name = "upgrade-trial-confirm";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      if [ ! -e ${marker} ]; then
        echo "no trial is pending" >&2
        exit 1
      fi
      trial=$(cat ${marker})
      if [ "$(readlink -f /run/booted-system)" != "$trial" ]; then
        echo "booted $(readlink -f /run/booted-system), not the trial $trial" >&2
        exit 1
      fi
      # now the default entry
      "$trial/bin/switch-to-configuration" boot
      rm ${marker}
      echo "confirmed $trial"
    '';
  };
in
{
  environment.systemPackages = [
    start
    confirm
  ];

  # a panic reboots (into the old system, mid-trial) instead of hanging
  boot.kernelParams = [ "panic=10" ];

  systemd.tmpfiles.rules = [ "d ${dir} 0700 root root -" ];

  # on the trial boot: if river-birch hasn't confirmed it in time, go back
  systemd.timers.upgrade-trial-deadline = {
    wantedBy = [ "timers.target" ];
    timerConfig.OnBootSec = "10min";
  };
  systemd.services.upgrade-trial-deadline = {
    description = "Reboot into the previous system if the upgrade trial wasn't confirmed";
    unitConfig.ConditionPathExists = marker;
    serviceConfig.Type = "oneshot";
    script = ''
      if [ "$(${readlink} -f /run/booted-system)" = "$(cat ${marker})" ]; then
        echo "upgrade trial not confirmed within 10 minutes of boot; rebooting into the previous system"
        systemctl reboot
      fi
    '';
  };

  # on the boot after a failed trial: put headscale's state and the profile
  # back the way they were before it, before headscale starts
  systemd.services.upgrade-trial-revert = {
    description = "Undo a failed upgrade trial";
    wantedBy = [ "multi-user.target" ];
    before = [ "headscale.service" ];
    unitConfig.ConditionPathExists = marker;
    serviceConfig.Type = "oneshot";
    path = [ config.nix.package ];
    script = ''
      trial=$(cat ${marker})
      booted=$(${readlink} -f /run/booted-system)
      if [ "$booted" = "$trial" ]; then
        exit 0 # the trial itself; the deadline handles it
      fi
      echo "booted $booted instead of the trial $trial; restoring headscale's state from before it"
      rm -rf /var/lib/headscale
      cp -a ${snapshot} /var/lib/headscale
      nix-env --profile ${profile} --set "$booted"
      rm ${marker}
    '';
  };
}

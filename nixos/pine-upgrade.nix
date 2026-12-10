{ config, pkgs, ... }:
let
  # the pine branch's worktree, alongside this one
  repo = "/home/ella/.config/dotfiles-pine/nixos";
in
{
  # pine (848 MiB of RAM, max-jobs = 0) can't build its own config, so
  # system.autoUpgrade there would fail. river-birch bumps pine's lock, builds
  # it, and deploys it over ssh instead. twice a week like river-birch's own
  # upgrade, on the other days so the two builds never overlap.
  #
  # each deploy is a reboot into the new system on trial (upgrade-trial.nix
  # on pine): it only becomes grub's default once river-birch has seen it
  # boot and serve from outside. otherwise pine goes back to the old system
  # and the headscale state it had before
  systemd.services.pine-upgrade = {
    description = "Update pine's flake inputs, build it, and deploy it on trial";
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    onFailure = [ "notify-failure@%n.service" ];
    path = [
      pkgs.coreutils
      pkgs.curl
      pkgs.git
      config.nix.package.out
      config.programs.ssh.package
    ];
    # as ella: the worktree is hers, the lock bump is an ordinary commit, and
    # her key (no passphrase, so no agent needed) is the one root@pine accepts
    environment.HOME = "/home/ella";
    serviceConfig = {
      Type = "oneshot";
      User = "ella";
      WorkingDirectory = repo;
    };
    script = ''
      pine() {
        ssh -o BatchMode=yes -o ConnectTimeout=10 root@pine "$@"
      }
      # from outside: ssh over the tailnet, and the sites over the public
      # address, through caddy
      healthy() {
        pine systemctl is-active --quiet caddy headscale tailscaled sshd &&
          curl -fsS -o /dev/null --max-time 10 https://elladunbar.com/ &&
          curl -fsS -o /dev/null --max-time 10 https://scale.elladunbar.com/health
      }

      # with uncommitted changes, skip the whole run (the unit fails) rather
      # than deploy a half-finished edit
      if ! git diff --quiet HEAD; then
        echo "uncommitted changes in $PWD; skipping upgrade" >&2
        exit 1
      fi
      nix flake update --commit-lock-file
      new=$(nix build --no-link --print-out-paths -L \
        .#nixosConfigurations.pine.config.system.build.toplevel)
      if [ "$(pine readlink -f /run/current-system)" = "$new" ]; then
        echo "pine already runs $new"
        exit 0
      fi

      # pine fetches what it can from cache.nixos.org instead of receiving
      # everything over river-birch's uplink. what's built here is unsigned,
      # and root ssh already lets river-birch do anything on pine, so pine
      # doesn't check signatures on what it receives
      nix copy --to ssh-ng://root@pine --substitute-on-destination \
        --no-check-sigs "$new"
      boot_id=$(pine cat /proc/sys/kernel/random/boot_id)
      pine upgrade-trial-start "$new"

      # pine gives up on the trial 10 minutes after it boots, so decide well
      # inside that: wait for the reboot, then for it to come up healthy
      end=$((SECONDS + 8 * 60))
      while [ "$SECONDS" -lt "$end" ]; do
        sleep 15
        id=$(pine cat /proc/sys/kernel/random/boot_id 2>/dev/null) || continue
        [ "$id" != "$boot_id" ] || continue
        booted=$(pine readlink -f /run/booted-system) || continue
        if [ "$booted" != "$new" ]; then
          # it panicked or was reset, and grub went back to the default
          echo "pine came back on $booted, not the trial; it has reverted" >&2
          exit 1
        fi
        if healthy; then
          pine upgrade-trial-confirm
          exit 0
        fi
      done

      echo "pine didn't come up healthy on $new; reverting" >&2
      # sooner than pine's own deadline, if ssh still works
      pine systemctl reboot || true
      exit 1
    '';
  };
  systemd.timers.pine-upgrade = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "Mon,Thu 01:00";
      RandomizedDelaySec = "30min";
      Persistent = true; # run on the next boot if a run was missed
    };
  };
}

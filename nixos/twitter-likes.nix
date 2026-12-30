{ config, pkgs, ... }:
let
  dataDir = "/var/lib/twitter-likes";

  # `twitter-likes status`, `twitter-likes login`, ... on the same data the
  # timer uses. run it as ella
  twitter-likes = pkgs.writeShellApplication {
    name = "twitter-likes";
    text = ''
      set -a
      # shellcheck disable=SC1091
      source ${config.sops.templates."twitter-likes.env".path}
      set +a
      export LIKES_DATA=${dataDir}
      exec ${pkgs.python3}/bin/python3 -I ${./twitter-likes/likes.py} "$@"
    '';
  };
in
{
  # not credentials, but they would tie this repo to the x account. ella owns the
  # env file because the command above reads it too, not just the service
  sops.secrets."twitter-likes/user-id" = { };
  sops.secrets."twitter-likes/client-id" = { };
  sops.templates."twitter-likes.env" = {
    owner = "ella";
    content = ''
      LIKES_USER_ID=${config.sops.placeholder."twitter-likes/user-id"}
      LIKES_CLIENT_ID=${config.sops.placeholder."twitter-likes/client-id"}
    '';
  };

  environment.systemPackages = [ twitter-likes ];

  # saves the text and photos of newly liked tweets through the X API, which
  # bills $0.001 per post and per media item. /var is snapshotted and copied to
  # tank with the rest of fast/system.
  #
  # exits 3 if X wants a new sign-in (`twitter-likes login`) and 75 if the spend
  # limit is reached. both count as failures so they send mail, and the next run
  # picks up where this one stopped
  systemd.services.twitter-likes = {
    description = "Save newly liked tweets";
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    onFailure = [ "notify-failure@%n.service" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${twitter-likes}/bin/twitter-likes sync";
      # as ella, so she can sign in and browse the photos without sudo
      User = "ella";
      StateDirectory = "twitter-likes";
      StateDirectoryMode = "0700";
      UMask = "0077";
      TimeoutStartSec = "2h";

      # it only needs the internet and its own directory
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      PrivateDevices = true;
      NoNewPrivileges = true;
      CapabilityBoundingSet = "";
      ProtectKernelTunables = true;
      ProtectKernelModules = true;
      ProtectControlGroups = true;
      RestrictAddressFamilies = [
        "AF_INET"
        "AF_INET6"
        "AF_UNIX"
      ];
      RestrictNamespaces = true;
      LockPersonality = true;
      SystemCallArchitectures = "native";
    };
  };

  systemd.timers.twitter-likes = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "Sun 03:00"; # ahead of the 04:00 syncoid runs
      RandomizedDelaySec = "15min";
      Persistent = true; # run on the next boot if a run was missed
    };
  };
}

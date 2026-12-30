{ pkgs, ... }:
let
  port = 8485;
  hostname = "river-birch.nodes.elladunbar.com";
  python = pkgs.python3.withPackages (ps: [ ps.pillow ]); # pillow writes the avif thumbnails
in
{
  # searchable gallery of the likes saved by twitter-likes.nix. it only reads
  # that data; new likes show up on their own after each weekly run
  systemd.services.twitter-likes-gallery = {
    description = "Gallery of liked tweets";
    wantedBy = [ "multi-user.target" ];
    environment = {
      LIKES_DATA = "/var/lib/twitter-likes";
      THUMB_CACHE = "/var/cache/twitter-likes-gallery";
      LISTEN = "127.0.0.1:${toString port}";
      ALLOWED_HOSTS = hostname;
      MALLOC_ARENA_MAX = "2"; # hand memory back after making thumbnails
    };
    serviceConfig = {
      ExecStart = "${python}/bin/python3 -I ${./twitter-likes/gallery}/server.py";
      Restart = "on-failure";
      RestartSec = 5;
      # the data is private to ella
      User = "ella";
      # 600px thumbnails, about 20 kB each; remade if deleted
      CacheDirectory = "twitter-likes-gallery";
      CacheDirectoryMode = "0700";
      UMask = "0077";
      # the first start makes every thumbnail; stay out of the way
      Nice = 15;
      # about 50 MB when browsing, up to 330 MB while making thumbnails of the
      # largest photos
      MemoryHigh = "400M";
      MemoryMax = "500M";

      # it never needs the internet, X's sign-in token, or anything in /home
      IPAddressDeny = "any";
      IPAddressAllow = "localhost";
      InaccessiblePaths = [ "-/var/lib/twitter-likes/token.json" ];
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

  # same name as the llama.cpp vhost, so it needs its own attribute name
  services.nginx.virtualHosts.twitter-likes-gallery = {
    serverName = hostname;
    locations."/" = {
      proxyPass = "http://127.0.0.1:${toString port}";
      extraConfig =
        # nginx
        ''
          proxy_set_header Host $host;

          # the gallery has no login; refuse anyone off the tailnet in case
          # this vhost is ever proxied
          allow 100.64.0.0/10;
          deny all;
        '';
    };
    listen = [
      {
        addr = "100.64.0.5";
        inherit port;
      }
    ];
  };
}

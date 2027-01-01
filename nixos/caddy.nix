{ ... }:

let
  # river-birch's tailnet address; its nginx serves each site on its own port
  river-birch = "100.64.0.5";

  # nixos gives each vhost an access log, kept up to ~1G by caddy's rolling;
  # too much for a 10G disk. ubuntu logged only forgejo, so do the same
  proxy = to: {
    logFormat = null;
    extraConfig = "reverse_proxy ${to}";
  };
in
{
  services.caddy = {
    enable = true;

    # the default is p256, which nist disallows after 2027. certificates
    # already issued keep their p256 keys until they renew
    globalConfig = ''
      key_type p384
    '';

    # was /etc/caddy/shibboleth on ubuntu. browsers get a 418 that sets a
    # cookie and reloads; git, git-lfs and forgejo runners get through without
    # one. extraConfig lands ahead of the vhosts, so they can import it
    extraConfig = ''
      (shibboleth) {
        @needs_cookie {
          not {
            header User-Agent *git/*
          }
          not {
            header User-Agent *git-lfs/*
          }
          not {
            header X-Runner-Uuid *
          }
          not {
            header Cookie *I_promise_i_am_not_a_bot=1*
          }
        }

        handle @needs_cookie {
          header Content-Type text/html
          respond 418 {
            body `<script>document.cookie = "I_promise_i_am_not_a_bot=1; Path=/;"; window.location.reload();</script>`
          }
        }
      }

      # for everything else, redirect HTTP to HTTPS
      *.elladunbar.com:80 {
        redir https://{host}{uri} permanent
      }
    '';

    virtualHosts = {
      # the website, over both http and https
      "elladunbar.com:80" = {
        serverAliases = [ "elladunbar.com:443" ];
        logFormat = null;
        extraConfig = ''
          root * /var/www
          encode gzip
          file_server
        '';
      };

      "git.elladunbar.com" = {
        logFormat = "output file /var/log/caddy/forgejo.log";
        extraConfig = ''
          reverse_proxy ${river-birch}:17443 {
            header_up Host {upstream_hostport}
            header_up X-Http-Version {http.request.proto}
          }

          import shibboleth
        '';
      };

      "photos.elladunbar.com" = proxy "${river-birch}:18443";
      "pds.elladunbar.com" = proxy "${river-birch}:19443";
      "files.elladunbar.com" = proxy "${river-birch}:20443";
      "auth.elladunbar.com" = proxy "${river-birch}:21443";
      "dav.elladunbar.com" = proxy "${river-birch}:22443";
      "recipes.elladunbar.com" = proxy "${river-birch}:23443";
      "ai.elladunbar.com" = proxy "${river-birch}:24443";

      # headscale.nix
      "scale.elladunbar.com" = proxy "127.0.0.1:8080";
    };
  };

  # the site's files belong to ella, so they can be updated without sudo.
  # Z re-owns anything a deploy or copy left owned by someone else
  systemd.tmpfiles.rules = [
    "d /var/www 0755 ella users -"
    "Z /var/www - ella users -"
  ];

  networking.firewall.allowedTCPPorts = [
    80
    443
  ];
  # http/3
  networking.firewall.allowedUDPPorts = [ 443 ];
}

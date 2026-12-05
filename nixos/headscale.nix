{ ... }:

{
  # carried over from ubuntu's /etc/headscale/config.yaml; anything not set
  # here was already the default. state stays in /var/lib/headscale (the
  # module's default noise key and db paths), kept from ubuntu through the
  # conversion (lustrate.nix). systemd chowns it to headscale on start
  services.headscale = {
    enable = true;
    # caddy terminates tls and proxies scale.elladunbar.com here
    address = "127.0.0.1";
    port = 8080;
    settings = {
      server_url = "https://scale.elladunbar.com:443";
      trusted_proxies = [
        "127.0.0.1/32"
        "::1/128"
      ];
      metrics_listen_addr = "127.0.0.1:9090";
      grpc_listen_addr = "127.0.0.1:50443";
      derp.update_frequency = "3h";
      dns = {
        magic_dns = true;
        base_domain = "nodes.elladunbar.com";
        override_local_dns = true;
        nameservers.global = [
          "100.64.0.7"
          "fd7a:115c:a1e0::7"
        ];
      };
      logtail.enabled = false;
      taildrop.enabled = true;
    };
  };
}

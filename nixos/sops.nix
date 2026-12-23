{ ... }:

{
  # https://michael.stapelberg.ch/posts/2025-08-24-secret-management-with-sops-nix/
  sops.defaultSopsFile = ./secrets/default.yaml;
  sops.age.keyFile = "/root/.config/sops/age/keys.txt";

  sops.secrets.forgejo-admin-password = { };
  sops.secrets.forgejo-runner-token = { };
  sops.secrets.copyparty-ella-password = { };
  # read by home-manager's activation, which runs as ella
  sops.secrets.artificial-analysis-api-key.owner = "ella";
}

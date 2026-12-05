{
  description = "NixOS Config for pine";
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };
  # pine (848 MiB of RAM) can't evaluate its own config, let alone build it.
  # river-birch builds it and deploys it over ssh:
  #   nixos-rebuild switch --flake .#pine --target-host root@pine -s
  outputs =
    { nixpkgs, ... }:
    {
      nixosConfigurations.pine = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          ./configuration.nix
        ];
      };
    };
}

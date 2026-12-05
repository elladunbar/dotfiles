{
  description = "NixOS Config for pine";
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    rex = {
      url = "https://pkgs.superlogical.com/rex/nix/stable.tar.gz";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };
  # pine (848 MiB of RAM) can't evaluate its own config, let alone build it.
  # river-birch builds it and deploys it over ssh:
  #   nixos-rebuild switch --flake .#pine --target-host root@pine -s
  outputs =
    {
      nixpkgs,
      home-manager,
      rex,
      ...
    }:
    {
      nixosConfigurations.pine = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          ./configuration.nix
          home-manager.nixosModules.home-manager
          {
            home-manager.backupFileExtension = "bak";
            home-manager.useGlobalPkgs = true;
            home-manager.useUserPackages = true;
            home-manager.sharedModules = [ rex.homeManagerModules.default ];
            home-manager.users.ella = import ./home.nix;
          }
        ];
      };
    };
}

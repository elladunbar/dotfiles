{
  description = "NixOS Config for river-birch";
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    copyparty = {
      url = "github:9001/copyparty";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nix-claude-code = {
      url = "github:ryoppippi/nix-claude-code";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    pi = {
      url = "github:earendil-works/pi/stable";
      inputs.nixpkgs.follows = "nixpkgs";
      # only used for x86_64-darwin
      inputs.nixpkgs-darwin-x64.follows = "nixpkgs";
    };
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    rex = {
      url = "https://pkgs.superlogical.com/rex/nix/stable.tar.gz";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    agent-skills = {
      url = "github:janestreet/agent_skills";
      flake = false;
    };
  };
  outputs =
    {
      nixpkgs,
      copyparty,
      home-manager,
      nix-claude-code,
      pi,
      sops-nix,
      rex,
      ...
    }@inputs:
    let
      system = "x86_64-linux";
    in
    {
      nixosConfigurations.river-birch = nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = { inherit inputs; };
        modules = [
          ./configuration.nix
          copyparty.nixosModules.default
          ({ ... }: {
            nixpkgs.overlays = [
              copyparty.overlays.default
              nix-claude-code.overlays.default
              pi.overlays.default
            ];
          })
          home-manager.nixosModules.home-manager
          {
            home-manager.backupFileExtension = "bak";
            home-manager.useGlobalPkgs = true;
            home-manager.useUserPackages = true;
            home-manager.sharedModules = [ rex.homeManagerModules.default ];
            home-manager.users.ella = import ./home.nix;
          }
          sops-nix.nixosModules.sops
        ];
      };
    };
}

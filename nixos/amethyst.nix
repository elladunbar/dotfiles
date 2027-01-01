{ lib, pkgs, ... }:
# Skyrim mods. Nix only installs the manager: the mods, profiles and load order
# are Amethyst's own state, in ~/Games/Amethyst and ~/.config/AmethystModManager.
# Those are on a different dataset from the Steam library, so hardlink deployment
# can't work.
let
  # one-shot client for Amethyst's headless JSON-RPC service, so an agent can
  # drive it from a shell
  amethyst-rpc =
    pkgs.writers.writePython3Bin "amethyst-rpc"
      {
        makeWrapperArgs = [
          "--prefix"
          "PATH"
          ":"
          (lib.makeBinPath [ pkgs.amethyst-mod-manager ])
        ];
      }
      (builtins.readFile ./amethyst/rpc.py);
in
{
  home.packages = [
    pkgs.amethyst-mod-manager
    amethyst-rpc
  ];
}

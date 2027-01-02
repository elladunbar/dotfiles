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

  # Steam launch option for Skyrim: `skyrim-launch %command%`. Skyrim keeps a
  # fixed resolution in its ini, while Sunshine resizes the sway output for each
  # client (see sunshine.nix), so copy the output's size over before starting
  skyrim-launch = pkgs.writeShellApplication {
    name = "skyrim-launch";
    runtimeInputs = [
      pkgs.gnused
      pkgs.jq
      pkgs.sway
    ];
    text = ''
      prefs="''${STEAM_COMPAT_DATA_PATH:-}/pfx/drive_c/users/steamuser/Documents/My Games/Skyrim Special Edition/SkyrimPrefs.ini"
      # Steam's library path is for the game, not for these tools
      size=$(env -u LD_LIBRARY_PATH -u LD_PRELOAD swaymsg -r -t get_outputs |
        env -u LD_LIBRARY_PATH -u LD_PRELOAD jq -r \
          'map(select(.active)) | (map(select(.focused)) + .)[0].current_mode | "\(.width) \(.height)"') || size=
      if [[ $size =~ ^([1-9][0-9]+)\ ([1-9][0-9]+)$ && -f $prefs ]]; then
        env -u LD_LIBRARY_PATH -u LD_PRELOAD sed -i \
          -e "s/^iSize W=[0-9]*/iSize W=''${BASH_REMATCH[1]}/" \
          -e "s/^iSize H=[0-9]*/iSize H=''${BASH_REMATCH[2]}/" "$prefs" ||
          echo "skyrim-launch: couldn't update $prefs" >&2
      else
        echo "skyrim-launch: no display size or no $prefs, leaving the resolution alone" >&2
      fi
      exec ${lib.getExe' pkgs.amethyst-mod-manager "amethyst-mod-manager-cli"} launch skyrim_se -- "$@"
    '';
  };
in
{
  home.packages = [
    pkgs.amethyst-mod-manager
    amethyst-rpc
    skyrim-launch
  ];

  # how to use all this, for Claude
  programs.claude-code.skills.skyrim-mods = ./amethyst/skill;
}

{ config, lib, pkgs, ... }:
let
  # let the installed rex generate its own agent files, so they follow the flake input
  rexAgentFiles =
    pkgs.runCommandLocal "rex-agent-files" { nativeBuildInputs = [ config.programs.rex.package ]; }
      ''
        export HOME=$out CLAUDE_CONFIG_DIR=$out/claude
        mkdir -p "$CLAUDE_CONFIG_DIR"
        rex skill setup --agent claude --agent pi
      '';
in
{
  programs.claude-code = {
    skills.rex = "${rexAgentFiles}/claude/skills/rex";
    settings.hooks = (lib.importJSON "${rexAgentFiles}/claude/settings.json").hooks;
  };

  home.file.".agents/skills/rex".source = "${rexAgentFiles}/.agents/skills/rex";
}

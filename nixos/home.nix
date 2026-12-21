# ella's shell on pine, carried over from river-birch's home.nix: dash logs in
# and runs scripts, fish (with the same theme, prompt, abbreviations and
# functions) is what tmux and rex terminals open. river-birch's desktop,
# neovim, git and claude-code setup stay there
{ config, pkgs, ... }:
{
  home.username = "ella";
  home.homeDirectory = "/home/ella";

  home.sessionVariables = {
    EDITOR = "nvim";
    SUDO_EDITOR = "nvim";
  };

  home.shell.enableShellIntegration = true;

  # what the fish abbreviations and functions below call; fd, ripgrep,
  # fastfetch, btop and rsync come from configuration.nix
  home.packages = with pkgs; [
    bat
    eza
    jq
  ];

  programs.bash = {
    enable = true;
    enableCompletion = true;
    shellOptions = [
      "checkwinsize"
      "histappend"
      "cmdhist"
    ];
    historyControl = [
      "ignoredups"
      "ignorespace"
    ];
    historySize = 50000;
    historyFileSize = 1000000;
    sessionVariables = {
      HISTTIMEFORMAT = "%Y-%m-%d %H:%M:%S ";
    };
    initExtra = "set -o vi";
    # ~/.profile is also what the login dash reads. rex starts terminals with
    # the passwd shell (it ignores $SHELL and has no default-shell setting), so
    # hand interactive rex terminals to fish. non-interactive `rex run -- cmd`
    # still goes through dash -c, and nothing outside rex is affected
    profileExtra = ''
      if [ -n "$REX_BLOCK" ]; then
        case $- in
          *i*) exec ${pkgs.fish}/bin/fish --login ;;
        esac
      fi
    '';
  };

  # Fish theme that follows the terminal's light/dark mode, built from
  # nightfox's dayfox/duskfox extras
  xdg.configFile."fish/themes/nightfox.theme".source =
    pkgs.runCommand "nightfox.theme" { nativeBuildInputs = [ pkgs.fish ]; }
      ''
        export HOME=$TMPDIR
        {
          echo "# name: 'Nightfox (dayfox/duskfox)'"
          for variant in light:dayfox dark:duskfox; do
            mode=''${variant%%:*}
            style=''${variant#*:}
            printf '\n[%s]\n' "$mode"
            fish --no-config -c 'source $argv[1]
              for v in (set -n | string match -r "^fish_(?:pager_)?color_.*")
                echo $v $$v
              end' ${pkgs.vimPlugins.nightfox-nvim.src}/extra/$style/$style.fish
          done
        } > $out
      '';

  programs.fish = {
    enable = true;

    shellInit =
      # fish
      ''
        set -g fish_greeting ""
      '';

    interactiveShellInit =
      # fish
      ''
        fish_vi_key_bindings

        # colors (follows terminal light/dark via $fish_terminal_color_theme)
        fish_config theme choose nightfox

        function fish_mode_prompt
          switch $fish_bind_mode
            case default
              set_color brcyan
              echo ""
              set_color --background brcyan
              set_color black
              echo ""
              set_color --background bryellow
              set_color brcyan
              echo ""
            case insert
              set_color brblue
              echo ""
              set_color --background brblue
              set_color black
              echo ""
              set_color --background bryellow
              set_color brblue
              echo ""
            case replace_one
              set_color brred
              echo ""
              set_color --background brred
              set_color black
              echo ""
              set_color --background bryellow
              set_color brred
              echo ""
            case replace
              set_color brred
              echo ""
              set_color --background brred
              set_color black
              echo ""
              set_color --background bryellow
              set_color brred
              echo ""
            case visual
              set_color magenta
              echo ""
              set_color --background magenta
              set_color black
              echo ""
              set_color --background bryellow
              set_color magenta
              echo ""
            case '*'
          end
          set_color normal
        end
      '';

    shellAbbrs = {
      # file management
      ",cpdirs" = "rsync --archive --include='*/' --exclude '*'";
      ",rs" = "rsync --archive --compress --human-readable --progress";
      la = "eza --all --hyperlink=auto";
      ll = "eza --all --long --icons=auto --git --hyperlink=auto";
      ls = "eza --hyperlink auto";
      tree = "eza --tree --icons=auto --hyperlink=auto";

      # misc
      ",ad" = "cd; and clear";
      ",g" = "git";
      batp = "bat --plain";
      neofetch = "fastfetch --config neofetch.jsonc";
    };

    functions = {
      # file management
      ",cl" = {
        body = "cd $argv[1]; and eza --hyperlink=auto";
      };
      ",mkcd" = {
        body = "mkdir -p $argv[1]; and cd $argv[1]";
      };
      ",mksh" = {
        body = "touch $argv[1]; and chmod +x $argv[1]; and echo '#!/' >> $argv[1]; and $EDITOR $argv[1]";
      };

      # file viewers
      ",csv" = {
        body = "column -s, -t < $argv[1] | less -#2 -N -S";
      };
      ",json" = {
        body =
          # fish
          ''
            if test (count $argv) -eq 0
              set -f file /dev/stdin
            else if test (count $argv) -eq 1
              set -f file $argv[1]
            end

            jq '.' $file | bat --plain --language=json
          '';
      };
      ",vm" = {
        body = "pandoc -s -t man $argv[1] | man -l -";
      };

      # misc
      ",h" = {
        body = "$argv --help | bat --plain --language=help";
      };
      ",sz" = {
        body = "du -h -d 1 $argv | sort --human-numeric-sort --reverse";
      };
    };
  };

  programs.fzf = {
    enable = true;
    enableBashIntegration = true;
    enableFishIntegration = true;
    tmux.enableShellIntegration = true;
  };

  # needed for rex's ssh guard (programs.rex adds its Include lines here)
  programs.ssh = {
    enable = true;
    enableDefaultConfig = false;
    settings."*" = {
      Compression = true;
      VisualHostKey = "yes";
    };
  };

  programs.starship = {
    enable = true;
    enableFishIntegration = true;
    settings = {
      add_newline = false;

      format = "[  ](fg:black bg:bright-yellow)$directory[](fg:bright-yellow bg:bright-purple)$git_branch$git_status[](fg:bright-purple bg:bright-green)\${custom.python}[](fg:bright-green) ";

      continuation_prompt = "[](fg:bright-yellow) ";

      directory = {
        style = "fg:black bg:bright-yellow";
        format = "[$path]($style)";
        truncation_length = 1;
      };

      git_branch = {
        symbol = "  ";
        style = "fg:black bg:bright-purple";
        format = "[$symbol$branch]($style)";
      };

      git_status = {
        style = "fg:black bg:bright-purple";
        format = "[$staged$deleted$modified]($style)";
        staged = " +$count";
        deleted = " -$count";
        modified = " ~$count";
      };

      custom.python = {
        command = "if [ -z \"$VIRTUAL_ENV\" ]; then echo \"\\$\"; else echo \" \"; fi";
        when = true;
        shell = [ "${pkgs.dash}/bin/dash" ];
        unsafe_no_escape = true;
        style = "fg:black bg:bright-green";
        format = "[ $output]($style)";
      };
    };
  };

  programs.tmux = {
    enable = true;

    shortcut = "space";
    escapeTime = 0;
    focusEvents = true;
    mouse = true;
    historyLimit = 100000;
    shell = "${pkgs.fish}/bin/fish";
    baseIndex = 1;

    clock24 = true;
    disableConfirmationPrompt = true;
    keyMode = "vi";

    plugins = with pkgs.tmuxPlugins; [
      tmux-fzf
      vim-tmux-navigator
    ];

    extraConfig =
      # tmux
      ''
        set -g extended-keys on
        set -g extended-keys-format csi-u

        set -g default-terminal "tmux-256color"
        set -ga terminal-overrides ",*:RGB"
        set -ga terminal-overrides ",*:Tc"

        set -g allow-passthrough on

        set -g renumber-windows on

        bind r source-file ~/.config/tmux/tmux.conf \; display "Config reloaded!"
        bind v split-window -h -c "#{pane_current_path}"
        bind s split-window -v -c "#{pane_current_path}"

        set-option -g status-left "#[bg=default,fg=black]#[bg=black,fg=white] #S #[bg=default,fg=black]#[default] "

        # Hostname text follows terminal light/dark mode (yellow is dark in
        # dayfox, light in duskfox). tmux asks the terminal on attach and the
        # hooks fire on the reply; -o keeps the current value across config
        # reloads.
        set -goq @host_fg white
        set-hook -g client-light-theme 'set -g @host_fg white ; refresh-client -S'
        set-hook -g client-dark-theme 'set -g @host_fg black ; refresh-client -S'

        set-option -g status-right "#[bg=default,fg=black]#[bg=black,fg=white] %H:%M #[bg=black,fg=yellow]#[bg=yellow,fg=#{@host_fg}] #h #[bg=default,fg=yellow]"

        set-option -g status-style bg=default

        set-option -g display-time 1000
      '';
  };

  # personal rex server as a systemd user service; also enables programs.rex
  # (terminfo + ssh fallback in ~/.ssh/config). needs linger, see configuration.nix
  services.rex.enable = true;

  # no man pages on pine (documentation.enable is off in configuration.nix)
  manual.manpages.enable = false;
  programs.man.enable = false;

  home.stateVersion = "27.05";
}

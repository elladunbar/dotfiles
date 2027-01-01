{ config, pkgs, ... }:
let
  flatwhite-theme = pkgs.vimUtils.buildVimPlugin {
    name = "flatwhite-theme";
    src = pkgs.fetchFromGitHub {
      owner = "elladunbar";
      repo = "flatwhite-theme";
      rev = "962a88c9bcfcc8afd0b7213064413b45b650b955";
      hash = "sha256-68Bx2SX3hKxSBBCfBTQwUXbsNwcW/IV6LFmf62X9ffY=";
    };
  };
in
{
  imports = [
    ./amethyst.nix
    ./pi-default-model.nix
    ./rex-agents.nix
  ];

  home.username = "ella";
  home.homeDirectory = "/home/ella";

  home.sessionVariables = {
    EDITOR = "nvim";
    SUDO_EDITOR = "nvim";
    MANPAGER = "nvim +Man!";
  };

  home.shell.enableShellIntegration = true;

  home.packages = with pkgs; [
    # standard utils
    file
    gawk
    gnupg
    gnused
    which

    # new utils
    bat
    eza
    fzf
    jq
    ripgrep
    fd
    fastfetch

    # scripting
    python315

    # networking tools
    nmap

    # monitoring
    # cudaSupport lets btop find the NVIDIA driver for its GPU panel
    (btop.override { cudaSupport = true; })
    pciutils
    lshw
    ethtool

    # remote x11
    firefox-bin
    xeyes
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
        # Rex isn't SSH, so tell Pi to emit OSC 52 to reach the client clipboard
        export PI_CLIPBOARD_OSC52=1
        case $- in
          *i*) exec ${pkgs.fish}/bin/fish --login ;;
        esac
      fi
    '';
  };

  programs.claude-code = {
    enable = true;
    package = pkgs.claude-code;
    configDir = "${config.xdg.configHome}/claude";

    settings =
      let
        notify = "${config.programs.claude-code.configDir}/hooks/notify-ghostty.sh";
      in
      {
        permissions.defaultMode = "auto";
        model = "opus";
        disableClaudeAiConnectors = true;
        hooks = {
          Stop = [
            {
              hooks = [
                {
                  type = "command";
                  command = "${notify} response";
                  async = true;
                }
              ];
            }
          ];
          PermissionRequest = [
            {
              hooks = [
                {
                  type = "command";
                  command = "${notify} permission";
                  async = true;
                }
              ];
            }
          ];
          PreToolUse = [
            {
              matcher = "AskUserQuestion";
              hooks = [
                {
                  type = "command";
                  command = "${notify} question";
                  async = true;
                }
              ];
            }
          ];
        };
        enableArtifact = false;
        promptSuggestionEnabled = false;
        awaySummaryEnabled = false;
        pluginConfigs."agents-md@builtin".options.instructionFiles = "claude-md-and-agents-md";
        timeFormat = "24-hour";
        theme = "auto";
        editorMode = "vim";
        autoCompactEnabled = true;
        modelSettings."claude-opus-5-5".effortLevel = "high";
      };

    hooks."notify-ghostty.sh" =
      # sh
      ''
        #!/bin/sh
        # Send a Ghostty desktop notification (OSC 777) for Claude Code Stop/Notification
        # hooks. Hooks have no terminal of their own, so find one to write to:
        #   - in tmux: the tmux client ttys, so it reaches Ghostty over SSH even when
        #     the Claude pane isn't the visible one
        #   - otherwise: the tty of the nearest ancestor process that has one (Claude)

        input=$(cat)
        case "$1" in
            permission)
                msg="Permission needed: $(printf '%s' "$input" | jq -r '.tool_name // "a tool"')" ;;
            question)
                msg="Question: $(printf '%s' "$input" | jq -r '.tool_input.questions[0].question // "waiting for your answer"')" ;;
            *)
                msg="Response ready" ;;
        esac

        title="Claude Code on $(uname -n)"

        if [ -n "$TMUX_PANE" ]; then
            session=$(tmux display-message -p -t "$TMUX_PANE" '#{session_name}')
            window=$(tmux display-message -p -t "$TMUX_PANE" '#{window_index}:#{window_name}')
            title="$title [$session $window]"
            ttys=$(tmux list-clients -t "$session" -F '#{client_tty}')
        else
            pid=$PPID
            ttys=
            while [ -n "$pid" ] && [ "$pid" -gt 1 ]; do
                tty=$(ps -o tty= -p "$pid" | tr -d ' ')
                if [ -n "$tty" ] && [ "$tty" != "?" ]; then
                    ttys=/dev/$tty
                    break
                fi
                pid=$(ps -o ppid= -p "$pid" | tr -d ' ')
            done
        fi

        # Strip control chars (and ';' from the title, since it delimits OSC 777 fields)
        title=$(printf '%s' "$title" | tr -d '\000-\037;')
        msg=$(printf '%s' "$msg" | tr -d '\000-\037')

        for tty in $ttys; do
            [ -w "$tty" ] && printf '\033]777;notify;%s;%s\007' "$title" "$msg" > "$tty"
        done
        exit 0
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

  programs.git = {
    enable = true;
    settings = {
      alias = {
        a = "add";
        aa = "add .";
        b = "branch";
        c = "commit";
        ca = "commit -a";
        cam = "commit -am";
        cl = "clone";
        cm = "commit -m";
        co = "checkout";
        db = "diff HEAD^ HEAD";
        fgt = "update-index --skip-worktree";
        lg = "log --graph --abbrev-commit --decorate --date=relative --format=format:'%C(bold blue)%h%C(reset) - %C(bold green)(%ar)%C(reset) %C(auto)%s%C(reset) %C(dim black)- %an%C(reset)%C(bold yellow)%d%C(reset)' --all";
        pl = "pull";
        ps = "push";
        s = "status";
        sw = "switch";
      };
      branch.sort = "-committerdate";
      column.ui = "auto";
      commit.verbose = true;
      core.pager = "bat --style plain";
      diff = {
        algorithm = "histogram";
        colorMoved = "plain";
        mnemonicPrefix = true;
        renames = true;
      };
      fetch = {
        fsckobjects = true;
        prune = true;
        pruneTags = true;
        all = true;
      };
      help.autocorrect = "prompt";
      init.defaultBranch = "main";
      merge = {
        conflictstyle = "zdiff3";
        tool = "nvimdiff";
      };
      push = {
        default = "simple";
        autoSetupRemote = true;
        followTags = true;
      };
      rebase = {
        autoSquash = true;
        autoStash = true;
        updateRefs = true;
      };
      receive.fsckobjects = true;
      rerere = {
        autoupdate = true;
        enabled = true;
      };
      tag.sort = "version:refname";
      transfer.fsckobjects = true;
      user = {
        name = "Ella Dunbar";
        email = "git@elladunbar.com";
      };
    };

    ignores = [ "**/.claude/settings.local.json" ];

    lfs.enable = true;
  };

  programs.neovim = {
    enable = true;
    defaultEditor = true;
    withRuby = false;
    withPython3 = false;
    extraPackages = with pkgs; [
      nixd
      nixfmt
    ];
    initLua =
      # lua
      ''
        -- OPTS --
        local opt = vim.opt

        -- Context
        opt.number = true
        opt.relativenumber = true
        opt.scrolloff = 4
        opt.showmode = false

        -- Filetypes
        opt.encoding = "utf8"
        opt.fileencoding = "utf8"

        -- Theme
        opt.syntax = "ON"
        opt.termguicolors = true
        opt.winborder = "none"

        -- Search
        opt.ignorecase = true
        opt.smartcase = true

        -- Whitespace
        opt.expandtab = true
        opt.shiftwidth = 2
        opt.softtabstop = 2
        opt.tabstop = 2
        opt.list = true

        -- Cmp
        opt.completeopt = { "menu", "menuone", "noselect" }

        -- VARS --
        local g = vim.g
        g.t_co = 256
        g.mapleader = ' '

        -- USER --
        -- Global Variables
        LSP_SERVERS = {}

        -- Settings
        vim.diagnostic.config({ virtual_lines = true })

        -- Functions
        function REGISTER_SERVER(server_name)
          return function(_, bufnr)
            LSP_SERVERS[bufnr] = LSP_SERVERS[bufnr] or {}
            LSP_SERVERS[bufnr][server_name] = true
          end
        end
      '';
    plugins = with pkgs.vimPlugins; [
      {
        plugin = alpha-nvim;
        type = "lua";
        config = ''
          local alpha = require("alpha")
          local startify = require("alpha.themes.startify")

          startify.section.header.val = {
            [[⠿⠿⠿⠿⠟⠋⠹⠿⠎⠍⠿⠿⠿⠾⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠷⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿]],
            [[⠟⠿⠿⠿⠊⠠⠻⠟⠿⠂⠽⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠟⠿⠿⠿⠿⠿]],
            [[⠿⠿⠿⠿⠎⠤⠩⠒⠐⠅⠻⠽⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿]],
            [[⠿⠿⠿⠗⠆⠑⠠⠊⠌⠦⠌⠨⠿⠿⠻⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿]],
            [[⠿⠿⠛⠿⠚⠌⠌⠢⠃⠤⠨⠃⠆⠒⠊⠋⠿⠻⠿⠿⠿⠿⠿⠿⠟⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿]],
            [[⠿⠧⠤⠤⠑⠈⠅⠊⠄⠴⠀⠍⠈⠭⠔⠻⠨⠺⠿⠟⠹⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿]],
            [[⠿⠿⠿⠿⠿⠔⠅⠘⠤⠀⠂⠈⠑⠐⠂⠪⠁⠑⠈⠉⠘⠡⠻⠝⠗⠢⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿]],
            [[⠿⠾⠿⠟⠉⠑⠨⠠⠐⠈⠢⠉⠆⠍⠁⠄⠊⠈⠌⠡⠘⠜⠂⠥⠡⠋⠽⠻⠿⠿⠿⠛⠿⠾⠿⠿⠿⠿]],
            [[⠿⠿⠿⠷⠶⠿⠿⠿⠶⠥⠲⠐⠒⠐⠁⠄⠂⠃⠄⠔⠑⠜⠘⠡⠜⠒⠚⠂⠋⠚⠣⠶⠿⠿⠿⠿⠿⠿]],
            [[⠿⠿⠿⠿⠿⠿⠿⠿⠃⠥⠴⠾⠶⠥⠥⠂⠆⠃⠂⠔⠳⠓⠨⠭⠐⠅⠃⠑⠂⠘⠅⠏⠿⠿⠿⠿⠯⠿]],
            [[⠿⠿⠿⠿⠿⠿⠿⠷⠿⠿⠿⠿⠿⠿⠃⠤⠾⠟⠁⠰⠾⠪⠩⠰⠪⠁⠑⠁⠌⠄⠐⠈⠂⠎⠏⠙⠭⠿]],
            [[⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠶⠿⠿⠷⠶⠟⠃⠠⠖⠓⠨⠌⠁⠁⠠⠀⠅⠔⠀⠆⠿⠿⠿⠿]],
            [[⠿⠿⠿⠿⠿⠿⠿⠿⠿⠟⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠖⠉⠤⠶⠮⠢⠉⠄⠬⠀⠠⠀⠂⠲⠿⠿⠿⠿]],
            [[⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠶⠿⠿⠿⠿⠶⠇⠉⠦⠧⠾⠶⠤⠿⠿⠿⠿]],
            [[⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠿⠦⠿⠿⠻⠿⠿⠿⠿⠿⠿]],
          }

          alpha.setup(startify.config)
        '';
      }
      cmp-buffer
      cmp-nvim-lsp
      cmp_luasnip
      cmp-path
      {
        plugin = flatwhite-theme;
        type = "lua";
        config = ''
          -- 'background' is detected from the terminal (OSC 11) and updated
          -- live when the terminal switches themes (DEC mode 2031)
          local function apply()
            vim.cmd.colorscheme(vim.o.background == "light" and "flatwhite" or "flatdark")
          end
          apply()
          vim.api.nvim_create_autocmd("OptionSet", {
            pattern = "background",
            callback = apply,
          })
        '';
      }
      {
        plugin = conform-nvim;
        type = "lua";
        config = ''
          vim.o.formatexpr = "v:lua.require'conform'.formatexpr()"

          require("conform").setup({
            formatters_by_ft = {
              nix = { "nixfmt" },
            },
          })

          vim.keymap.set("n", "<leader>lf", function()
            require("conform").format({ lsp_fallback = true })
          end, { desc = "Format buffer" })
        '';
      }
      {
        plugin = friendly-snippets;
        type = "lua";
        config = ''
          require("luasnip.loaders.from_vscode").lazy_load()
        '';
      }
      {
        plugin = indent-blankline-nvim;
        type = "lua";
        config = ''
          require("ibl").setup({ scope = { show_start = false, show_end = false } })
        '';
      }
      lspkind-nvim
      {
        plugin = lualine-nvim;
        type = "lua";
        config = ''
          local function current_servers()
            local servers = LSP_SERVERS[vim.api.nvim_get_current_buf()] or {}
            local current = ""
            local num_servers = 0
            for server, loaded in pairs(servers) do
              if loaded then
                current = current .. " " .. server
                num_servers = num_servers + 1
              end
            end

            if num_servers ~= 0 then
              current = "󰒋" .. current
            end

            return current
          end

          require("lualine").setup({
            options = {
              theme = function()
                return vim.o.background == "light" and "flatwhite" or "flatdark"
              end,
              component_separators = { left = "", right = "" },
              section_separators = { left = "", right = "" },
              always_divide_middle = false,
              globalstatus = true,
            },
            sections = {
              lualine_a = {
                { "mode", separator = { left = "", right = "" } },
              },
              lualine_b = { "branch", "diff", "diagnostics" },
              lualine_c = { current_servers },
              lualine_x = { "encoding", "fileformat", "filetype" },
              lualine_y = { "progress" },
              lualine_z = {
                { "location", separator = { left = "", right = "" } },
              },
            },
            tabline = {
              lualine_a = {
                {
                  "buffers",
                  separator = { left = "", right = "" },
                  buffers_color = { inactive = "lualine_b_normal" },
                  symbols = { alternate_file = "󰤖 " },
                },
              },
              lualine_z = {
                {
                  "tabs",
                  separator = { left = "", right = "" },
                  tabs_color = { inactive = "lualine_b_normal" },
                  symbols = { modified = " ●" },
                },
              },
            },
            extensions = { "man", "quickfix", "symbols-outline" },
          })
        '';
      }
      {
        plugin = luasnip;
        type = "lua";
        config = ''
          require("luasnip").setup({ history = true, delete_check_events = "TextChanged" })
        '';
      }
      {
        plugin = nvim-cmp;
        type = "lua";
        config = ''
          local cmp = require("cmp")
          local lspkind = require("lspkind")
          local luasnip = require("luasnip")

          local has_words_before = function()
            unpack = unpack or table.unpack
            local line, col = unpack(vim.api.nvim_win_get_cursor(0))
            return col ~= 0
              and vim.api.nvim_buf_get_lines(0, line - 1, line, true)[1]:sub(col, col):match("%s") == nil
          end

          cmp.setup({
            completion = {
              completeopt = "menu,menuone,noselect,noinsert",
            },
            snippet = {
              expand = function(args)
                require("luasnip").lsp_expand(args.body)
              end,
            },
            mapping = cmp.mapping.preset.insert({
              ["<Tab>"] = cmp.mapping(function(fallback)
                if cmp.visible() then
                  cmp.select_next_item()
                -- You could replace the expand_or_jumpable() calls with expand_or_locally_jumpable()
                -- that way you will only jump inside the snippet region
                elseif luasnip.expand_or_jumpable() then
                  luasnip.expand_or_jump()
                elseif has_words_before() then
                  cmp.complete()
                else
                  fallback()
                end
              end, { "i", "s" }),

              -- make it so return without selecting just goes to next line
              ["<CR>"] = cmp.mapping({
                i = function(fallback)
                  if cmp.visible() and cmp.get_active_entry() then
                    cmp.confirm({ behavior = cmp.ConfirmBehavior.Replace, select = false })
                  else
                    fallback()
                  end
                end,
                s = cmp.mapping.confirm({ select = true }),
                c = cmp.mapping.confirm({ behavior = cmp.ConfirmBehavior.Replace, select = true }),
              }),
            }),
            preselect = cmp.PreselectMode.None,
            sources = cmp.config.sources({
              {
                name = "nvim_lsp",

                -- filter out "text" sources
                entry_filter = function(entry, _)
                  return require("cmp.types").lsp.CompletionItemKind[entry:get_kind()] ~= "Text"
                end,
              },
              { name = "luasnip" },
              { name = "path" },
            }, {
              { name = "buffer" },
            }),
            view = {
              docs = {
                auto_open = true,
              },
            },
            sorting = {
              comparators = {
                cmp.config.compare.offset,
                cmp.config.compare.exact,
                cmp.config.compare.recently_used,
                cmp.config.compare.kind,
                cmp.config.compare.sort_text,
                cmp.config.compare.length,
                cmp.config.compare.order,
              },
            },
            formatting = {
              format = lspkind.cmp_format({
                mode = "symbol_text",
                menu = {
                  buffer = "[buf]",
                  nvim_lsp = "[LSP]",
                  nvim_lua = "[api]",
                  path = "[path]",
                  luasnip = "[snip]",
                },
              }),
            },
            window = {
              documentation = {
                max_width = 0,
                max_height = 0,
              },
            },
            experimental = {
              native_menu = false,
              ghost_text = false,
            },
          })
        '';
      }
      {
        plugin = nvim-lspconfig;
        type = "lua";
        config = ''
          local cmp_nvim_lsp = require("cmp_nvim_lsp")
          local capabilities = vim.tbl_deep_extend(
            "force",
            {},
            vim.lsp.protocol.make_client_capabilities(),
            cmp_nvim_lsp.default_capabilities()
          )

          local servers = {
            "nixd"
          }
          for _, server in ipairs(servers) do
            vim.lsp.config(server, {
              capabilities = capabilities,
              on_attach = REGISTER_SERVER(server),
            })
            vim.lsp.enable(server)
          end

          -- navigation
          vim.keymap.set("n", "gd", function()
            return require("telescope.builtin").lsp_definitions()
          end, { desc = "Goto definition" })
          vim.keymap.set("n", "gr", function()
            return require("telescope.builtin").lsp_references()
          end, { desc = "References" })
          vim.keymap.set("n", "gD", vim.lsp.buf.declaration, { desc = "Goto declaration" })
          vim.keymap.set("n", "gI", function()
            return require("telescope.builtin").lsp_implementations()
          end, { desc = "Goto implementation" })
          vim.keymap.set("n", "gy", function()
            return require("telescope.builtin").lsp_type_definitions()
          end, { desc = "Goto t[y]pe definition" })

          -- actions
          vim.keymap.set("n", "<leader>lc", vim.lsp.buf.code_action, { desc = "Code actions" })
          vim.keymap.set("n", "<leader>lr", vim.lsp.buf.rename, { desc = "Rename symbol" })
        '';
      }
      {
        plugin = nvim-treesitter.withAllGrammars;
        type = "lua";
        config = ''
          -- every grammar is already installed by nix, so start treesitter for any filetype that has one
          vim.api.nvim_create_autocmd("FileType", {
            callback = function(args)
              local lang = vim.treesitter.language.get_lang(args.match)
              if not lang or not vim.treesitter.language.add(lang) then
                return
              end

              vim.treesitter.start(args.buf, lang)
              vim.wo[0][0].foldexpr = "v:lua.vim.treesitter.foldexpr()"
              vim.wo[0][0].foldmethod = "expr"
              -- nvim-treesitter's indentexpr indents everything to 0 without an indents query
              if vim.treesitter.query.get(lang, "indents") then
                vim.bo[args.buf].indentexpr = "v:lua.require'nvim-treesitter'.indentexpr()"
              end
            end,
          })
        '';
      }
      nvim-web-devicons
      plenary-nvim
      telescope-nvim
      vim-tmux-navigator
      {
        plugin = telescope-fzf-native-nvim;
        type = "lua";
        config = ''
          require("telescope").load_extension("fzf")
        '';
      }
      {
        plugin = which-key-nvim;
        type = "lua";
        config = ''
          vim.o.timeout = true
          vim.o.timeoutlen = 300

          require("which-key").setup({
            spec = {
              -- buffers
              {
                "<leader>b",
                group = "buffers",
                expand = function()
                  return require("which-key.extras").expand.buf()
                end
              },
              { "<leader>bn", "<cmd>bn<cr>", desc = "Jump to next buffer" },
              { "<leader>bp", "<cmd>bp<cr>", desc = "Jump to previous buffer" },
              { "<leader>bx", "<cmd>bd<cr>", desc = "Close current buffer" },

              -- custom user
              { "<leader>c", group = "custom" },
              {
                "<leader>cc",
                function()
                  vim.cmd('normal! gg"+yG')
                  vim.cmd("x")
                end,
                desc = "Copy & exit",
              },
              {
                "<leader>cd",
                function()
                  local date = os.date("%Y-%m-%d")
                  vim.api.nvim_put({ date }, "c", true, true)
                end,
                desc = "Paste current date",
              },
              { "<leader>ce", "<cmd>!./%<cr>", desc = "Execute current file" },
              { "<leader>cp", "<cmd>silent !pandoc -V geometry:margin=1in -i % -o %:r.pdf<cr>", desc = "Convert to PDF" },

              -- telescope
              { "<leader>f", group = "telescope" },
              {
                "<leader>fb",
                function()
                  return require("telescope.builtin").buffers()
                end,
                desc = "Open buffers",
              },
              {
                "<leader>fc",
                function()
                  return require("telescope.builtin").commands()
                end,
                desc = "Available commands",
              },
              {
                "<leader>ff",
                function()
                  return require("telescope.builtin").find_files()
                end,
                desc = "Find files",
              },
              {
                "<leader>fg",
                function()
                  return require("telescope.builtin").live_grep()
                end,
                desc = "Live grep",
              },
              {
                "<leader>fk",
                function()
                  return require("telescope.builtin").man_pages()
                end,
                desc = "Manpage entries",
              },
              {
                "<leader>ft",
                function()
                  return require("telescope.builtin").treesitter()
                end,
                desc = "Treesitter locals",
              },

              -- misc
              { "<leader>h", "<cmd>nohlsearch<cr>", desc = "Remove match highlighting" },

              -- lsp
              { "<leader>l", proxy = "gr", group = "lsp" },

              -- windows
              { "<leader>w", proxy = "<c-w>", group = "windows" },
            },
            icons = {
              separator = "",
            },
          })
        '';
      }
    ];
  };

  # no `settings` here: declaring them makes settings.json read-only, and pi
  # saves the default model there. logins live in auth.json in the same directory
  programs.pi-coding-agent = {
    enable = true;
    package = pkgs.pi;
    configDir = "${config.xdg.configHome}/pi/agent";
  };

  programs.ssh = {
    enable = true;
    enableDefaultConfig = false;
    settings = {
      "ginkgo" = {
        HostName = "ginkgo.nodes.elladunbar.com";
        User = "ella";
        Port = 17227;
      };
      "pine" = {
        HostName = "pine.nodes.elladunbar.com";
        User = "ella";
        Port = 17227;
      };
      "*" = {
        Compression = true;
        VisualHostKey = "yes";
      };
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

  home.stateVersion = "25.05";
}

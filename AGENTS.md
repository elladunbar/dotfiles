# Agent instructions

## Shell commands

The user's interactive shell is fish. Write any command meant for the user to run in fish syntax, not bash or POSIX sh. For example:

- Set variables with `set -x NAME value`, not `export NAME=value`.
- Fish has no heredocs. Use `printf '%s\n' ... | command` or a file instead.
- End blocks with `end`, not `fi`, `done` or `esac`.
- Use `$status`, not `$?`.

This applies only to commands given to the user. Scripts keep the language of their shebang, and commands you run through your own tools should use the syntax of that tool's shell.

## Commits

Don't commit to this repo. When a change is ready, suggest a commit message and leave the commit to the user. If the work covers unrelated changes, suggest a separate message for each and list the files that belong to it.

Staging new files with `git add` is fine when the flake needs to see them, but say that you did it.

## Editing sops secrets

Always use Neovim as the editor in sops commands. The age key is only readable by root, so the user has to run them with `sudo`. Give the full command, in fish syntax:

```fish
sudo env EDITOR=(which nvim) SOPS_AGE_KEY_FILE=/root/.config/sops/age/keys.txt sops ~/.config/dotfiles/nixos/secrets/default.yaml
```

Change the path for other files in `nixos/secrets/`. Show the keys to add as YAML, but never ask the user to paste secret values into the chat.

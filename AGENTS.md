# Agent instructions

## Shell commands

The user's interactive shell is fish. Write any command meant for the user to run in fish syntax, not bash or POSIX sh. For example:

- Set variables with `set -x NAME value`, not `export NAME=value`.
- Fish has no heredocs. Use `printf '%s\n' ... | command` or a file instead.
- End blocks with `end`, not `fi`, `done` or `esac`.
- Use `$status`, not `$?`.

This applies only to commands given to the user. Scripts keep the language of their shebang, and commands you run through your own tools should use the syntax of that tool's shell.

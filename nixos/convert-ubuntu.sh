#!/usr/bin/env bash
# convert pine's ubuntu cloud image to this nixos config in place, the way
# nixos-infect does. nixos-anywhere can't: its installer is too big to kexec
# with pine's RAM. everything is built here; pine only receives store paths
#
#   ./convert-ubuntu.sh root@74.208.192.76 17227
#
# 1. puts a static nix binary on the target and copies the system over,
#    letting the target download what cache.nixos.org has (SUBSTITUTE=0 to
#    send everything from here instead)
# 2. installs grub to /dev/vda and points it at nixos
# 3. writes /etc/NIXOS_LUSTRATE: on the first boot, stage 1 moves all of
#    ubuntu to /old-root and copies back only the paths listed there
#
# it stops before rebooting; reboot the target yourself (from the IONOS
# console if ssh is gone) to switch over. SYSTEM=/nix/store/... overrides
# the system to install (the VM test passes one with a throwaway root key)
set -euo pipefail

target=${1:?usage: $0 root@host [ssh port]}
port=${2:-22}
here=$(dirname "$(readlink -f "$0")")
substitute=${SUBSTITUTE:-1}

system=${SYSTEM:-$(nix build --no-link --print-out-paths \
  "$here#nixosConfigurations.pine.config.system.build.toplevel")}
nix_static=$(nix build --no-link --print-out-paths \
  "$here#nixosConfigurations.pine.pkgs.pkgsStatic.nix^out")
echo "installing $system"

# SSH_OPTS: extra ssh options, e.g. "-i key" (the VM test uses this)
export NIX_SSHOPTS="-p $port ${SSH_OPTS:-}"
# NIX_SSHOPTS is a list of ssh options; arguments expand here on purpose
# shellcheck disable=SC2086,SC2029
remote() { ssh $NIX_SSHOPTS "$target" "$@"; }

# the static binary is nix-env and nix-daemon too, depending on its name
remote 'mkdir -p /root/nix-static/bin && cat > /root/nix-static/bin/nix && chmod 755 /root/nix-static/bin/nix' \
  < "$nix_static/bin/nix"
remote 'cd /root/nix-static/bin && ln -sf nix nix-daemon && ln -sf nix nix-env'
# nix copy talks to this over ssh. a --stdio daemon doesn't trust its client
# by default, so it couldn't honor --no-check-sigs for the paths built here;
# what it downloads from cache.nixos.org is still checked. ubuntu has no
# nixbld group, and nothing gets built there anyway
remote 'cat > /root/nix-static/bin/nix-daemon-trusted && chmod 755 /root/nix-static/bin/nix-daemon-trusted' <<'WRAPPER'
#!/bin/sh
export NIX_CONFIG='build-users-group =
extra-experimental-features = daemon-trust-override'
exec /root/nix-static/bin/nix-daemon --force-trusted "$@"
WRAPPER

copy_flags=(--no-check-sigs)
[ "$substitute" = 1 ] && copy_flags+=(--substitute-on-destination)
nix copy "${copy_flags[@]}" \
  --to "ssh-ng://$target?remote-program=/root/nix-static/bin/nix-daemon-trusted" "$system"

remote bash -s -- "$system" <<'EOF'
set -euo pipefail
system=$1
NIX_CONFIG='build-users-group =' /root/nix-static/bin/nix-env -p /nix/var/nix/profiles/system --set "$system"

touch /etc/NIXOS
# kept across the switch: the host key known_hosts already has, headscale's
# noise key and db, tailscale's node identity, and the website
cat > /etc/NIXOS_LUSTRATE <<'KEEP'
etc/ssh/ssh_host_ed25519_key
etc/ssh/ssh_host_ed25519_key.pub
var/lib/headscale
var/lib/tailscale
var/www
KEEP

NIXOS_INSTALL_BOOTLOADER=1 /nix/var/nix/profiles/system/bin/switch-to-configuration boot
grep -m1 -o 'NixOS[^"]*' /boot/grub/grub.cfg
EOF

echo "ready: reboot $target to boot nixos"

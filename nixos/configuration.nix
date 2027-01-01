{
  config,
  lib,
  modulesPath,
  pkgs,
  ...
}:
let
  # river-birch's tailnet address
  river-birch = "100.64.0.5";

  # public ports that belong to services on river-birch
  forwards = [
    {
      # forgejo ssh, so git@git.elladunbar.com works on the usual port
      sourcePort = 22;
      destination = "${river-birch}:17227";
      proto = "tcp";
    }
    {
      # minecraft
      sourcePort = 25565;
      destination = "${river-birch}:25565";
      proto = "tcp";
    }
  ];
in
{
  imports = [
    (modulesPath + "/profiles/qemu-guest.nix")
    ./caddy.nix
    ./filesystems.nix
    ./headscale.nix
    ./lustrate.nix
    ./upgrade-trial.nix
  ];

  # an IONOS VPS: 1 vCPU, 848 MiB of RAM, 10G virtio disk, legacy BIOS
  networking.hostName = "pine";
  boot.initrd.availableKernelModules = [
    "ata_piix"
    "uhci_hcd"
    "virtio_pci"
    "virtio_blk"
    "sr_mod"
  ];
  # not the default lts kernel; pine has no zfs to hold it back
  boot.kernelPackages = pkgs.linuxPackages_latest;
  boot.loader.grub = {
    enable = true;
    # /boot is the cloud image's 913M partition
    configurationLimit = 3;
  };
  # the IONOS console is on the vga screen; ttyS0 is there too in case
  boot.kernelParams = [
    "console=ttyS0,115200"
    "console=tty1"
  ];
  # the screen is a qxl card, which also does plain vga, so the console stays
  # in vga text mode (as in grub and early boot) without the qxl drm driver.
  # that driver wedged after three days up: [TTM] Buffer eviction failed every
  # 15s, then pid 1 hung on its lock while shutting down, so the reboot never
  # happened and pine was down until a reset from the IONOS panel
  boot.blacklistedKernelModules = [ "qxl" ];
  zramSwap.enable = true;

  # IONOS hands out both v4 (a /32 with an on-link gateway) and v6 over dhcp
  networking.useDHCP = true;
  # tailscale's MagicDNS hooks into resolved, as it did on ubuntu
  services.resolved.enable = true;

  services.tailscale = {
    enable = true;
    # 41641/udp, for direct connections
    openFirewall = true;
  };
  # replies from river-birch for the forwards below come back over
  # tailscale0, which strict reverse-path filtering would drop
  networking.firewall.checkReversePath = "loose";

  # the forwards over ipv4. the source address gets rewritten to pine's
  # tailnet address so the replies come back here
  networking.nat = {
    enable = true;
    externalInterface = "ens6";
    forwardPorts = forwards;
    extraCommands = ''
      iptables -w -t nat -A nixos-nat-post -d 100.64.0.0/10 -j MASQUERADE
    '';
  };

  # the same forwards over ipv6 (git.elladunbar.com has an AAAA record, and
  # ssh tries it first). not nat: that needs ipv6 forwarding, and with it the
  # kernel ignores the router advertisements pine's v6 default route comes
  # from. so systemd listens on v6 and proxies each connection to river-birch
  # over the tailnet; like the v4 forwards, river-birch sees pine as the source
  systemd.sockets = lib.listToAttrs (
    map (
      f:
      lib.nameValuePair "forward-v6-${toString f.sourcePort}" {
        description = "Forward [::]:${toString f.sourcePort} to ${f.destination}";
        wantedBy = [ "sockets.target" ];
        socketConfig = {
          ListenStream = "[::]:${toString f.sourcePort}";
          # v4 on this port is the nat forward's
          BindIPv6Only = "ipv6-only";
        };
      }
    ) forwards
  );
  systemd.services = lib.listToAttrs (
    map (
      f:
      lib.nameValuePair "forward-v6-${toString f.sourcePort}" {
        description = "Forward [::]:${toString f.sourcePort} to ${f.destination}";
        serviceConfig = {
          ExecStart = "${config.systemd.package}/lib/systemd/systemd-socket-proxyd ${f.destination}";
          DynamicUser = true;
          PrivateTmp = true;
          ProtectHome = true;
          ProtectSystem = "strict";
        };
      }
    ) forwards
  );
  # for v6; on v4 these ports never reach pine itself, the nat forward
  # sends them on before the input chain
  networking.firewall.allowedTCPPorts = map (f: f.sourcePort) forwards;

  services.openssh = {
    enable = true;
    # 22 is forgejo's (above), so pine's own sshd is on 17227, open to all
    ports = [ 17227 ];
    openFirewall = true;
    # the ed25519 key from ubuntu, kept through the conversion (lustrate.nix),
    # so known_hosts entries still match. ubuntu's sshd only used this one too
    hostKeys = [
      {
        type = "ed25519";
        path = "/etc/ssh/ssh_host_ed25519_key";
      }
      # pq hybrid, generated on first start, like river-birch's. the ed25519
      # key stays for clients without it, and for known_hosts
      {
        type = "mldsa44-ed25519";
        path = "/etc/ssh/ssh_host_mldsa44_ed25519_key";
      }
    ];
    settings = {
      # root logs in with river-birch's key only, to deploy
      PermitRootLogin = "prohibit-password";
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      # pq hybrids first; curve25519 for clients without pq, like the rex
      # iOS app. openssh clients still pick mlkem768x25519 (they list it
      # first), and the signed handshake stops a forced downgrade
      KexAlgorithms = [
        "mlkem768x25519-sha256"
        "sntrup761x25519-sha512"
        "sntrup761x25519-sha512@openssh.com"
        "curve25519-sha256"
        "curve25519-sha256@libssh.org"
      ];
      # nixos defaults, then plain hmac-sha2-256 for clients without etm
      # (the rex iOS app offers only that)
      Macs = [
        "hmac-sha2-512-etm@openssh.com"
        "hmac-sha2-256-etm@openssh.com"
        "umac-128-etm@openssh.com"
        "hmac-sha2-256"
      ];
    };
  };

  users.users.root.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINUUvpOCggFO8tV0cvmD2dM/2yDLpKsZIcV4H13lXSgu ella@river-birch"
  ];
  # dash logs in and runs scripts; fish is for interactive use, through tmux
  # and rex terminals (home.nix)
  environment.shells = with pkgs; [
    dash
  ];
  # no password is set here: users stay mutable, so set ella's (for sudo)
  # once with passwd as root after the install
  users.users.ella = {
    shell = pkgs.dash;
    isNormalUser = true;
    # keep user services (the rex server) running without an active login
    linger = true;
    extraGroups = [ "wheel" ];
    openssh.authorizedKeys.keys = [
      # dogwood (MacBook Pro)
      "sk-ecdsa-sha2-nistp256@openssh.com AAAAInNrLWVjZHNhLXNoYTItbmlzdHAyNTZAb3BlbnNzaC5jb20AAAAIbmlzdHAyNTYAAABBBAt70jTDz3GXo/P/6rPvhyGb7qthNZvL2yU/xq276gfNk/RvXvWYhRu8NG6K2c+5ef399JxJiy/WWkwXGzotEC4AAAAEc3NoOg== ella@dogwood"
      # ginkgo (Desktop)
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIG8Rt9FfbktkJgZYJE7xMh7gXT3D0MfCEpVNMByC8dZl ella@ginkgo"
      # primrose (iPhone)
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJfe2kyaRYcyo4CnzpJYiR/w6wXJV8QhHU5FqVAR1kxF ella@primrose"
      # river-birch
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINUUvpOCggFO8tV0cvmD2dM/2yDLpKsZIcV4H13lXSgu ella@river-birch"
      # river-birch's forgejo runner; carried over from ubuntu's authorized_keys
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEtZNjEnAJg2vnTDzW7BIY9a+tJ6hbGoNsG1vyhGXBUt gitea-runner@river-birch"
    ];
  };

  environment.systemPackages = with pkgs; [
    btop
    fastfetch
    fd
    git
    neovim
    ripgrep
    rsync
    tmux
  ];
  documentation.enable = false;

  nix.package = pkgs.nixVersions.latest;
  nix.settings = {
    experimental-features = [
      "nix-command"
      "flakes"
    ];
    # never build here: one build can take more RAM than pine has. paths
    # come from river-birch or cache.nixos.org, so a stray build fails fast
    # instead of sending the machine into the OOM killer
    max-jobs = 0;
  };
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 14d";
  };
  nix.optimise.automatic = true;

  # This option defines the first version of NixOS you have installed on this particular machine,
  # and is used to maintain compatibility with application data (e.g. databases) created on older NixOS versions.
  #
  # Most users should NEVER change this value after the initial install, for any reason,
  # even if you've upgraded your system to a new NixOS release.
  #
  # This value does NOT affect the Nixpkgs version your packages and OS are pulled from,
  # so changing it will NOT upgrade your system - see https://nixos.org/manual/nixos/stable/#sec-upgrading for how
  # to actually do that.
  #
  # This value being lower than the current NixOS release does NOT mean your system is
  # out of date, out of support, or vulnerable.
  #
  # Do NOT change this value unless you have manually inspected all the changes it would make to your configuration,
  # and migrated your data accordingly.
  #
  # For more information, see `man configuration.nix` or https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion .
  system.stateVersion = "27.05"; # Did you read the comment?
}

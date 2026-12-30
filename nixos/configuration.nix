{
  config,
  lib,
  pkgs,
  ...
}:
let
  llama-cpp-service-package = config.services.llama-cpp.package;

  # game streaming (moonlight/sunshine) and ssh, open to the home lan only.
  # ports and port ranges ("47998:48000") both go here; the firewall below
  # turns them into one accept rule per protocol and source
  lanTCPPorts = [
    "17227" # sshd
    "47984" # sunshine
    "47989" # sunshine
    "48010" # sunshine
  ];
  lanUDPPorts = [
    "47998:48000" # moonlight
    "48002" # moonlight
    "48010" # moonlight
  ];

  # who counts as "the home lan" on eno1: the v4 subnet, v6 link-local (so
  # mDNS names like river-birch.local keep working), and the on-link v6
  # prefix. the tailnet needs none of this; tailscaled accepts tailscale0
  # ahead of the firewall, and everything else binds to loopback or to
  # 100.64.0.5 (tailnet) anyway
  lanSources = {
    iptables = [ "192.168.1.0/24" ];
    ip6tables = [
      "fe80::/10"
      "2600:1700:6900:baa0::/64" # the on-link v6 prefix; update if it gets renumbered
    ];
  };

  lanRules =
    family: proto: ports:
    lib.concatMapStrings (
      source:
      lib.concatMapStrings (port: ''
        ${family} -A nixos-fw -p ${proto} -s ${source} --dport ${port} -j nixos-fw-accept
      '') ports
    ) lanSources.${family};
in
{
  imports = [
    ./authelia.nix
    ./bluesky-pds.nix
    ./cachix.nix
    ./copyparty.nix
    ./forgejo.nix
    ./hardware-configuration.nix
    ./immich.nix
    ./llama-cpp.nix
    ./lldap.nix
    ./mail.nix
    ./mealie.nix
    ./minecraft.nix
    ./nginx.nix
    ./open-webui.nix
    ./pine-upgrade.nix
    ./sops.nix
    ./sunshine.nix
    ./syncthing.nix
    ./twitter-likes-gallery.nix
    ./twitter-likes.nix
    ./zfs.nix
  ];

  networking.hostId = "0d5482dd";
  networking.hostName = "river-birch";
  networking.useDHCP = true;

  time.timeZone = "America/Chicago";

  i18n.defaultLocale = "en_US.UTF-8";
  console = {
    font = "Lat2-Terminus16";
    useXkbConfig = true;
  };

  services.xserver.xkb.layout = "us";
  services.xserver.xkb.options = "caps:escape";

  environment.shells = with pkgs; [
    dash
  ];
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
      # magnolia (XPS 13)
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJc7mssoZiJ3laDCNTU6/C404j4g7nEjHDNbqrkazb7a ella@magnolia"
    ];
  };

  environment.systemPackages = with pkgs; [
    autoconf
    browsh
    cachix
    ccache
    llvmPackages_latest.clang-tools
    cmake
    dool
    foot
    gcc
    ghostty
    git
    gnumake
    iotop
    jq
    llama-cpp-service-package
    minhtml
    neovim
    ninja
    pandoc
    pkg-config
    plocate
    procps
    smartmontools
    sops
    sysstat
    util-linux
    wget
  ];
  # nixpkgs.overlays = [
  #   (self: super: {
  #     cudaPackages = super.cudaPackages_12;
  #   })
  # ];
  nixpkgs.overlays = [
    (self: super: {
      cudaPackages = super.cudaPackages_12.overrideScope (
        final: prev: {
          # cuDNN 9.12+ dropped kernels for compute capability < 7.5 and 9.11's
          # convolution kernels also fail on the GTX 1070 (sm_61); 9.10.2 works.
          cudnn = prev.cudnn.overrideAttrs (old: {
            passthru = old.passthru // {
              release = old.passthru.release // {
                version = "9.10.2.21";
                cuda_variant = [ "12" ];
                linux-x86_64.cuda12 = {
                  relative_path = "cudnn/linux-x86_64/cudnn-linux-x86_64-9.10.2.21_cuda12-archive.tar.xz";
                  sha256 = "d0defcbc4c6dad711ff4cb66d254036a300c9071b07c7b64199aacab534313c1";
                };
              };
            };
          });
        }
      );
    })
    (final: prev: {
      python3 = prev.python3.override {
        packageOverrides = pyFinal: pyPrev: {
          imageio = pyPrev.imageio.overridePythonAttrs (oldAttrs: {
            disabledTests = (oldAttrs.disabledTests or [ ]) ++ [
              "test_lagging_video_stream"
              "test_process_termination"
            ];
          });
        };
      };
      # sqlalchemy 2.1.10 triggers a DependencyConflict (< 2.1.0) in
      # opentelemetry-instrumentation-sqlalchemy 0.64b0's tests
      pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
        (pyFinal: pyPrev: {
          opentelemetry-instrumentation-sqlalchemy =
            pyPrev.opentelemetry-instrumentation-sqlalchemy.overridePythonAttrs
              (oldAttrs: {
                doCheck = false;
                pythonRelaxDeps = [ "sqlalchemy" ];
              });
          # fastapi 0.162.0 produces extra spans in
          # opentelemetry-instrumentation-fastapi 0.64b0's tests
          opentelemetry-instrumentation-fastapi =
            pyPrev.opentelemetry-instrumentation-fastapi.overridePythonAttrs
              (oldAttrs: {
                doCheck = false;
              });
          # pytest-xdist 3.8.0 crashes with KeyError on pytest 9.2.0 in
          # chromadb 1.5.9's checkPhase
          chromadb = pyPrev.chromadb.overridePythonAttrs (oldAttrs: {
            doCheck = false;
          });
        })
      ];
    })
  ];

  services.tailscale.enable = true;
  # nginx, syncthing, and minecraft bind to 100.64.0.5; let them do so before
  # tailscale0 has that address (at boot, or when a rebuild restarts tailscaled)
  boot.kernel.sysctl."net.ipv4.ip_nonlocal_bind" = 1;

  programs.mtr.enable = true;
  programs.gnupg.agent = {
    enable = true;
    enableSSHSupport = true;
  };

  services.openssh = {
    enable = true;
    # 17227 is opened for the home lan by networking.firewall.extraCommands;
    # openFirewall would re-open it on every interface, including public v6
    openFirewall = false;
    ports = [ 17227 ];
    # the default list also has an rsa key; keep the ed25519 and pq ones
    hostKeys = [
      { type = "ed25519"; path = "/etc/ssh/ssh_host_ed25519_key"; }
      { type = "mldsa44-ed25519"; path = "/etc/ssh/ssh_host_mldsa44_ed25519_key"; }
    ];
    settings = {
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
      PasswordAuthentication = false;
      X11Forwarding = true;
      # pq hybrids first; curve25519 for clients without pq
      KexAlgorithms = [
        "mlkem768x25519-sha256"
        "sntrup761x25519-sha512"
        "sntrup761x25519-sha512@openssh.com"
        "curve25519-sha256"
        "curve25519-sha256@libssh.org"
      ];
      # nixos defaults, then plain hmac-sha2-256 for clients without etm
      Macs = [
        "hmac-sha2-512-etm@openssh.com"
        "hmac-sha2-256-etm@openssh.com"
        "umac-128-etm@openssh.com"
        "hmac-sha2-256"
      ];
    };
  };

  networking.firewall.extraCommands =
    # game streaming and ssh from the home lan only. the old blanket lists are
    # gone: 17228 is only the initrd dropbear (no firewall there), and nginx,
    # forgejo, pds, llama.cpp, minecraft, syncthing, authelia, lldap and
    # mealie all bind to loopback or to 100.64.0.5, so they never need a hole
    # for eno1
    lanRules "iptables" "tcp" lanTCPPorts
    + lanRules "iptables" "udp" lanUDPPorts
    + lanRules "ip6tables" "tcp" lanTCPPorts
    + lanRules "ip6tables" "udp" lanUDPPorts;

  nix.package = pkgs.nixVersions.latest;
  nix.settings = {
    experimental-features = [
      "nix-command"
      "flakes"
    ];
    # 6 cores / 8 GB RAM: running fewer builds at once keeps large CUDA
    # compiles out of swap
    cores = 5;
    max-jobs = 2;
    substituters = [
      "https://cache.nixos-cuda.org"
    ];
    trusted-public-keys = [
      "cache.nixos-cuda.org:74DUi4Ye579gUqzH4ziL9IyiJBlDpMRn9MBN8oNan9M="
    ];
  };
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 30d";
  };
  nix.optimise.automatic = true;

  # a nixpkgs bump takes ~2 h here (mostly onnxruntime with CUDA, which no
  # cache has), so this runs twice a week and finishes before syncoid at 04:00
  system.autoUpgrade = {
    enable = true;
    flake = "/home/ella/.config/dotfiles/nixos#river-birch";
    upgrade = false; # --upgrade only updates channels; does nothing with flakes
    operation = "switch";
    dates = "Sun,Wed 01:00";
    randomizedDelaySec = "30min";
    persistent = true; # run on the next boot if a run was missed
    # never: the fast pool's key is entered by hand over initrd ssh, so an
    # unattended reboot would leave the machine offline until someone unlocks
    # it. new kernels and nvidia drivers take effect at the next manual reboot
    allowReboot = false;
    flags = [ "-L" ]; # full build logs in the journal
  };
  # update the lock as ella, so the repo gets no root-owned files and the
  # bump is an ordinary commit. with uncommitted changes, skip the whole run
  # (the unit fails) rather than deploy a half-finished edit
  systemd.services.nixos-upgrade.preStart = ''
    cd /home/ella/.config/dotfiles/nixos
    if ! ${pkgs.util-linux}/bin/runuser -u ella -- git diff --quiet HEAD; then
      echo "uncommitted changes in $PWD; skipping upgrade" >&2
      exit 1
    fi
    ${pkgs.util-linux}/bin/runuser -u ella -- \
      env HOME=/home/ella nix flake update --commit-lock-file
  '';
  # the build itself runs as root, and libgit2 (like git) refuses to open a
  # repo owned by another user, so trust ella's dotfiles system-wide
  programs.git = {
    enable = true;
    config.safe.directory = "/home/ella/.config/dotfiles";
  };
  nixpkgs.config = {
    allowUnfree = true;
    allowUnsupportedSystem = false;
    # cudaSupport is enabled per package (llama-cpp, onnxruntime) rather than
    # globally, so packages that don't use the GPU still come from the cache
    cudaCapabilities = [ "6.1" ];
  };

  boot.loader.grub = {
    enable = true;
    # Each initrd is ~205M (nvidia modules + firmware) and /boot is 1G
    configurationLimit = 3;
    zfsSupport = true;
    efiSupport = true;
    efiInstallAsRemovable = true;
    mirroredBoots = [
      {
        devices = [ "nodev" ];
        path = "/boot";
      }
    ];
  };

  hardware.graphics.enable = true;
  services.xserver.videoDrivers = [ "nvidia" ];
  hardware.nvidia = {
    modesetting.enable = true;
    powerManagement = {
      enable = false;
      finegrained = false;
    };
    open = false;
    nvidiaSettings = true;
    package = config.boot.kernelPackages.nvidiaPackages.legacy_580;
  };
  boot.blacklistedKernelModules = [ "nouveau" ];
  boot.extraModprobeConfig = ''
    options nvidia_drm modeset=1 fbdev=1
  '';
  boot.initrd.kernelModules = [
    "nvidia"
    "nvidia_modeset"
    "nvidia_uvm"
    "nvidia_drm"
    "e1000e"
  ];

  boot.kernelModules = [ "e1000e" ];
  boot.kernelParams = [
    "ip=192.168.1.100::192.168.1.254:255.255.255.0:river-birch:eno1:none"
    "zswap.enabled=1"
    "zswap.compressor=zstd"
    "zswap.max_pool_percentage=20"
    "zswap.shrinker_enabled=1"
    # headless: reboot after a panic instead of sitting on the panic screen
    "panic=30"
  ];

  # headless: if a mount fails, keep booting so ssh comes up, rather than
  # stopping at an emergency shell that only a local console can reach
  systemd.enableEmergencyMode = false;
  # reset the machine via the iTCO hardware watchdog if the system hard-hangs
  systemd.settings.Manager.RuntimeWatchdogSec = "30s";

  boot.initrd.network = {
    enable = true;
    ssh = {
      enable = true;
      port = 17228;
      hostKeys = [ /etc/ssh/ssh_host_ed25519_key ];
      authorizedKeys = [
        # dogwood (MacBook Pro)
        "sk-ecdsa-sha2-nistp256@openssh.com AAAAInNrLWVjZHNhLXNoYTItbmlzdHAyNTZAb3BlbnNzaC5jb20AAAAIbmlzdHAyNTYAAABBBAt70jTDz3GXo/P/6rPvhyGb7qthNZvL2yU/xq276gfNk/RvXvWYhRu8NG6K2c+5ef399JxJiy/WWkwXGzotEC4AAAAEc3NoOg== ella@dogwood"
        # ginkgo (Desktop)
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIG8Rt9FfbktkJgZYJE7xMh7gXT3D0MfCEpVNMByC8dZl ella@ginkgo"
        # trillium (iPhone)
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJfe2kyaRYcyo4CnzpJYiR/w6wXJV8QhHU5FqVAR1kxF ella@primrose"
        # magnolia (XPS 13)
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJc7mssoZiJ3laDCNTU6/C404j4g7nEjHDNbqrkazb7a ella@magnolia"
      ];
      extraConfig = "PermitRootLogin yes";
    };
  };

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
  system.stateVersion = "25.05"; # Did you read the comment?
}

{
  config,
  lib,
  pkgs,
  ...
}:
# Game streaming. Sunshine captures a headless sway over wlr-screencopy, and
# before every stream the sway output is resized to the Moonlight client's
# exact resolution and refresh rate. Both run as ella's user services; linger
# starts that user manager at boot, so nothing has to log in.
let
  systemctl = "${config.systemd.package}/bin/systemctl";
  swaymsg = lib.getExe' pkgs.sway "swaymsg";
  dash = lib.getExe pkgs.dash;
  # pkgs.dash only ships bin/dash, but sway looks up `sh` by name
  dashAsSh = pkgs.runCommand "dash-as-sh" { } ''
    mkdir -p $out/bin
    ln -s ${dash} $out/bin/sh
  '';

  # stopped for the length of a stream (see streaming-mode below), to leave
  # memory for the game
  pausedServices = [
    "llama-cpp"
    "immich-machine-learning"
    "immich-server"
    "mealie"
    "open-webui"
  ];
  pausedUnits = map (name: "${name}.service") pausedServices;

  # ARC limit during a stream. by default it can take most of this machine's 8G
  streamingArcMax = 1024 * 1024 * 1024;
  arcMax = "/sys/module/zfs/parameters/zfs_arc_max";
  streamingFlag = "/run/streaming-mode";

  # the flag file holds the ARC limit to go back to: zfs_arc_max can't be set
  # back to 0 (automatic) while zfs is loaded. lowering the limit doesn't shrink
  # the ARC by itself either, dropping the slab caches does
  enterStreamingMode = pkgs.writers.writeDash "enter-streaming-mode" ''
    ${lib.getExe pkgs.gawk} '$1 == "c_max" { print $3 }' /proc/spl/kstat/zfs/arcstats > ${streamingFlag}
    # wait for llama.cpp, so the GPU is free before the stream starts
    ${systemctl} stop llama-cpp.service
    ${systemctl} stop --no-block ${toString pausedUnits}
    echo ${toString streamingArcMax} > ${arcMax}
    echo 2 > /proc/sys/vm/drop_caches
  '';
  leaveStreamingMode = pkgs.writers.writeDash "leave-streaming-mode" ''
    if [ -s ${streamingFlag} ]; then
      ${pkgs.coreutils}/bin/cat ${streamingFlag} > ${arcMax}
    fi
    ${pkgs.coreutils}/bin/rm -f ${streamingFlag}
    ${systemctl} start --no-block ${toString pausedUnits}
  '';

  swayConfig = pkgs.writeText "sway-headless.conf" ''
    # placeholder until the first client connects; see global_prep_cmd
    output HEADLESS-1 mode --custom 1920x1080@60Hz

    default_border none
    # every tiled window (Big Picture, a game) takes the whole output, so a
    # game launched from Steam doesn't end up side by side with it. dialogs
    # float and are left alone
    for_window [tiling] fullscreen enable

    xwayland enable

    # give the user manager this session's sockets, then tell systemd sway is
    # up; graphical-session.target, and Sunshine after it, waits for this
    exec ${systemctl} --user import-environment DISPLAY WAYLAND_DISPLAY SWAYSOCK && ${config.systemd.package}/bin/systemd-notify --ready
  '';
in
{
  users.users.ella = {
    linger = true;
    # there's no logind seat session, so uaccess tags never apply. the groups
    # stand in for them: input for sway's libinput backend and Sunshine's
    # virtual pads (which Steam also reads), uinput because hardware.uinput's
    # rule overrides Sunshine's group for /dev/uinput, and video because
    # Sunshine opens /dev/dri/card1 to hand captured frames to CUDA/NVENC
    # (without it, it silently falls back to libx264)
    extraGroups = [
      "input"
      "uinput"
      "video"
    ];
  };

  systemd.user.services.sway-headless = {
    description = "Headless sway for Sunshine";
    unitConfig.ConditionUser = "ella";
    wantedBy = [ "default.target" ];
    wants = [ "graphical-session-pre.target" ];
    after = [ "graphical-session-pre.target" ];
    bindsTo = [ "graphical-session.target" ];
    before = [ "graphical-session.target" ];
    # sway runs `exec` lines with execlp("sh"), and NixOS user units get a
    # minimal PATH without it
    path = [ dashAsSh ];
    environment = {
      # headless for the output, libinput for Sunshine's uinput devices
      WLR_BACKENDS = "headless,libinput";
      # don't exit if there are no input devices yet
      WLR_LIBINPUT_NO_DEVICES = "1";
      WLR_RENDER_DRM_DEVICE = "/dev/dri/renderD128";
      # no seat session to ask; open devices directly, via the groups above
      LIBSEAT_BACKEND = "noop";
    };
    serviceConfig = {
      # ready comes from systemd-notify at the end of swayConfig
      Type = "notify";
      NotifyAccess = "all";
      ExecStart = "${lib.getExe pkgs.sway} --unsupported-gpu --config ${swayConfig}";
      ExecStopPost = "${systemctl} --user unset-environment DISPLAY WAYLAND_DISPLAY SWAYSOCK";
      Restart = "on-failure";
      RestartSec = "5s";
    };
  };

  services.sunshine = {
    enable = true;
    # without CUDA, Sunshine can't hand wlr-captured frames to NVENC.
    # cudaSupport is per package here (see configuration.nix), so turn it on
    package = pkgs.sunshine.override { cudaSupport = true; };
    autoStart = true;
    # the lan-only rules in configuration.nix already cover these ports
    openFirewall = false;
    settings = {
      capture = "wlr";
      encoder = "nvenc";
      # the firewall has v6 rules for these ports too
      address_family = "both";
      # HEVC Main only; HDR isn't possible with this capture path, so don't
      # offer Main10
      hevc_mode = 2;
      # match the virtual output to the client before every app
      global_prep_cmd = builtins.toJSON [
        {
          do = "${dash} -c \"${swaymsg} -- output HEADLESS-1 mode --custom \${SUNSHINE_CLIENT_WIDTH}x\${SUNSHINE_CLIENT_HEIGHT}@\${SUNSHINE_CLIENT_FPS}Hz\"";
          undo = "";
        }
        # free up the GPU and memory for the length of the stream
        {
          do = "${systemctl} start streaming-mode.service";
          undo = "${systemctl} stop streaming-mode.service";
        }
      ];
    };
    applications.apps = [
      {
        name = "Steam Big Picture";
        cmd = "${config.programs.steam.package}/bin/steam -gamepadui";
        image-path = "steam.png";
      }
    ];
  };

  # graphical-session.target is only ordered after sway, so it's reached even
  # when sway fails to start, and Sunshine would come up with no display and
  # sit there. tie it to sway directly instead: it only runs while sway is up,
  # and every start or restart of sway brings it back
  systemd.user.services.sunshine = {
    bindsTo = [ "sway-headless.service" ];
    after = [ "sway-headless.service" ];
    wantedBy = [ "sway-headless.service" ];
    # if Sunshine dies mid-stream the undo above never runs, so leave
    # streaming mode here too
    serviceConfig.ExecStopPost = "-${systemctl} stop streaming-mode.service";
  };

  # Active while a stream runs: starting it stops pausedServices and shrinks the
  # ARC, stopping it undoes both. The flag file keeps anything else (a request
  # can't, but a nixos switch could) from starting them in the meantime; /run is
  # cleared at boot, so a reboot mid-stream can't leave them stuck off
  systemd.services = lib.mkMerge [
    {
      streaming-mode = {
        description = "Free up memory and the GPU while Sunshine streams";
        # a switch mid-stream would otherwise restart this and bounce everything
        restartIfChanged = false;
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = enterStreamingMode;
          # unlike ExecStop, this also runs if ExecStart fails
          ExecStopPost = leaveStreamingMode;
        };
      };
    }
    (lib.genAttrs pausedServices (_: {
      unitConfig.ConditionPathExists = "!${streamingFlag}";
    }))
  ];

  # Sunshine runs as ella's user service, so let ella (and only for this
  # unit) start and stop it over the system bus without a password
  security.polkit.extraConfig = ''
    polkit.addRule(function (action, subject) {
      if (action.id == "org.freedesktop.systemd1.manage-units" &&
          action.lookup("unit") == "streaming-mode.service" &&
          subject.user == "ella") {
        var verb = action.lookup("verb");
        if (verb == "start" || verb == "stop") {
          return polkit.Result.YES;
        }
      }
    });
  '';

  # the Sunshine module turns avahi on, and avahi opens 5353 on every
  # interface. clients add the host by address instead
  services.avahi.enable = false;

  # Sunshine makes its own virtual sink through the pulse API
  services.pipewire = {
    enable = true;
    pulse.enable = true;
  };
  security.rtkit.enable = true;

  programs.steam = {
    enable = true;
    # shows up in Steam as plain "GE-Proton" whatever its version, so picking it
    # as the default under Settings > Compatibility survives updates
    extraCompatPackages = [ pkgs.proton-ge-bin ];
  };
}

{
  lib,
  config,
  pkgs,
  ...
}:
let
  cfg = config.services.forgejo;
  srv = cfg.settings.server;
  smtp = config.programs.msmtp.accounts.default;
in
{
  services.forgejo = {
    enable = true;
    # the module defaults to forgejo-lts
    package = pkgs.forgejo;
    database.type = "sqlite3";
    lfs.enable = true;
    settings = {
      DEFAULT = {
        APP_NAME = "Ellaforge";
      };
      server = {
        DOMAIN = "git.elladunbar.com";
        ROOT_URL = "https://${srv.DOMAIN}/";
        # loopback only; nginx and the runner are the only clients
        HTTP_ADDR = "127.0.0.1";
        HTTP_PORT = 3000;
        # an ip, not "localhost", which also resolves to ::1 where nothing listens
        LOCAL_ROOT_URL = "http://127.0.0.1:3000/";
      };
      service = {
        DISABLE_REGISTRATION = true;
        # issue/pr/push notifications for watched repos, not just account mail
        ENABLE_NOTIFY_MAIL = true;
      };
      # through the migadu account in mail.nix
      mailer = {
        ENABLED = true;
        PROTOCOL = "smtps";
        SMTP_ADDR = smtp.host;
        SMTP_PORT = smtp.port;
        USER = smtp.user;
        FROM = "${cfg.settings.DEFAULT.APP_NAME} <${smtp.from}>";
      };
    };
    secrets.mailer.PASSWD = config.sops.secrets.smtp-password.path;
  };

  services.forgejo-runner.instances.default = {
    enable = true;
    settings = {
      runner.labels = [
        "native:host"
      ];
      # the cache server and proxy listen on every interface at random ports;
      # host jobs keep their own caches in the runner's home anyway
      cache.enabled = false;
      server.connections.default = {
        url = srv.LOCAL_ROOT_URL;
        # from /var/lib/gitea-runner/default/.runner of the original registration
        uuid = "82fa1183-d4bc-41e4-95ae-8a24faaa0c31";
      };
    };
    secrets.server.connections.default.token_url = config.sops.secrets.forgejo-runner-token.path;
  };

  # forgejo is Type=notify, so this waits until it is actually accepting
  # connections instead of crash-looping the runner during startup
  systemd.services.forgejo-runner-default = {
    wants = [ "forgejo.service" ];
    after = [ "forgejo.service" ];
  };

  # forgejo serves files in custom/public/assets/img over its embedded ones,
  # so swap every copy of the F logo for the little guy
  systemd.tmpfiles.rules =
    let
      logos =
        pkgs.runCommand "forgejo-logos"
          {
            nativeBuildInputs = [ pkgs.resvg ];
          }
          ''
            mkdir $out
            cp ${./forgejo/logo.svg} $out/logo.svg
            cp ${./forgejo/logo.svg} $out/favicon.svg
            resvg -w 512 $out/logo.svg $out/logo.png
            resvg -w 180 $out/logo.svg $out/favicon.png
            resvg -w 180 $out/logo.svg $out/apple-touch-icon.png
            resvg -w 200 $out/logo.svg $out/avatar_default.png
            # shown while migrating a repo; make him hop instead of drawing the F
            sed -e 's|viewBox="[^"]*"|viewBox="121 115 1800 1800"|' \
              -e 's|<g |<style>@keyframes hop{0%,to{transform:translateY(0)}50%{transform:translateY(-120px)}}g{animation:hop 1s ease-in-out infinite}</style>\n  <g |' \
              $out/logo.svg > $out/forgejo-loading.svg
          '';
    in
    [
      "d ${cfg.customDir}/public 0750 ${cfg.user} ${cfg.group} - -"
      "d ${cfg.customDir}/public/assets 0750 ${cfg.user} ${cfg.group} - -"
      "L+ ${cfg.customDir}/public/assets/img - - - - ${logos}"
    ];

  sops.secrets.forgejo-admin-password.owner = "forgejo";
  systemd.services.forgejo.preStart =
    let
      adminCmd = "${lib.getExe cfg.package} admin user";
      pwd = config.sops.secrets.forgejo-admin-password;
      user = "super";
    in
    # sh
    ''
      ${adminCmd} create \
      --admin \
      --email "root@localhost" \
      --username ${user} \
      --password "$(tr -d '\n' < ${pwd.path})" \
      || true
    '';
}

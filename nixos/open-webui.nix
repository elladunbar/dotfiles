{ config, ... }:
let
  llamacpp = config.services.llama-cpp.settings;
in
{
  # root-owned: systemd reads the env file below before dropping to
  # open-webui's DynamicUser
  sops.secrets."open-webui/oidc-client-secret".sopsFile = ./secrets/sso.yaml;
  sops.templates."open-webui.env".content = ''
    OAUTH_CLIENT_SECRET=${config.sops.placeholder."open-webui/oidc-client-secret"}
  '';

  services.open-webui = {
    enable = true;
    # only nginx reaches it; pine's caddy serves it as https://ai.elladunbar.com
    # (8080 is taken by llama-cpp)
    host = "127.0.0.1";
    port = 8081;
    environmentFile = config.sops.templates."open-webui.env".path;

    # open-webui runs on CPU so llama-cpp keeps the GTX 1070
    environment = {
      SCARF_NO_ANALYTICS = "True";
      DO_NOT_TRACK = "True";
      ANONYMIZED_TELEMETRY = "False";

      WEBUI_URL = "https://ai.elladunbar.com";

      # expose all models from llama-cpp's router endpoint to every member of
      # group:ai automatically (access is already gated by authelia)
      ENABLE_OLLAMA_API = "false";
      ENABLE_OPENAI_API = "true";
      OPENAI_API_BASE_URL = "http://${llamacpp.host}:${toString llamacpp.port}/v1";
      OPENAI_API_KEY = "not-needed";
      BYPASS_MODEL_ACCESS_CONTROL = "true";

      # sso through authelia (see authelia.nix) is the only way in; only
      # members of the lldap group ai are let through, and members of admins
      # get the admin role
      ENABLE_SIGNUP = "false";
      ENABLE_LOGIN_FORM = "false";
      ENABLE_OAUTH_SIGNUP = "true";
      OAUTH_MERGE_ACCOUNTS_BY_EMAIL = "true";
      OAUTH_PROVIDER_NAME = "SSO";
      OPENID_PROVIDER_URL = "https://auth.elladunbar.com/.well-known/openid-configuration";
      OAUTH_CLIENT_ID = "open-webui";
      OAUTH_SCOPES = "openid profile email groups";
      ENABLE_OAUTH_ROLE_MANAGEMENT = "true";
      OAUTH_ROLES_CLAIM = "groups";
      OAUTH_ALLOWED_ROLES = "ai";
      OAUTH_ADMIN_ROLES = "admins";
    };
  };
}

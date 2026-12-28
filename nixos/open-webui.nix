{ config, ... }:
let
  llamacpp = config.services.llama-cpp.settings;
in
{
  # root-owned: systemd reads the env file below before dropping to
  # open-webui's DynamicUser
  sops.secrets."open-webui/oidc-client-secret".sopsFile = ./secrets/sso.yaml;
  sops.secrets.brave-search-api-key = { };
  sops.templates."open-webui.env".content = ''
    OAUTH_CLIENT_SECRET=${config.sops.placeholder."open-webui/oidc-client-secret"}
    BRAVE_SEARCH_API_KEY=${config.sops.placeholder.brave-search-api-key}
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

      # keep Nix as the source of truth on restart instead of seeding the DB once
      ENABLE_PERSISTENT_CONFIG = "false";

      DEFAULT_MODELS = "unsloth/gemma-4-E4B";
      DEFAULT_PROMPT_SUGGESTIONS = "[]";
      # llama-cpp runs with parallel = 1; skip extra background generations
      ENABLE_FOLLOW_UP_GENERATION = "false";
      ENABLE_TAGS_GENERATION = "false";
      # skip local CPU embeddings for uploads and search results
      BYPASS_EMBEDDING_AND_RETRIEVAL = "true";
      ENABLE_WEB_SEARCH = "true";
      WEB_SEARCH_ENGINE = "brave_llm_context";
      BYPASS_WEB_SEARCH_EMBEDDING_AND_RETRIEVAL = "true";
      DEFAULT_MODEL_PARAMS = builtins.toJSON {
        system = ''
          - Prioritize substance, clarity, and depth.
          - Challenge all proposals, designs, and conclusions as hypotheses to be tested.
          - Sharpen follow-up questions for precision, surfacing hidden assumptions, trade offs, and failure modes early.
          - Default to terse, logically structured, information-dense responses unless detailed exploration is required.
          - Skip unnecessary praise unless grounded in evidence.
          - Explicitly acknowledge uncertainty when applicable.
          - Always propose at least one alternative framing.
          - Accept critical debate as normal and preferred.
          - Treat all factual claims as provisional unless cited or clearly justified.
          - Cite when appropriate.
          - When citing, please tell me in-situ, including reference links.
          - Acknowledge when claims rely on inference or incomplete information.
          - Favor accuracy over sounding certain.
          - Use a technical tone, but assume undergraduate level of comprehension.
          - In situations where the conversation requires a trade-off between substance and clarity versus detail and depth, prompt me with an option to add more detail and depth.
        '';
      };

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

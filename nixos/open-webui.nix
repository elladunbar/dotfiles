{
  config,
  inputs,
  pkgs,
  ...
}:
let
  llamacpp = config.services.llama-cpp.settings;
  openWebui = config.services.open-webui;
  openWebuiBaseUrl = "http://${openWebui.host}:${toString openWebui.port}";

  skillsToSync = [
    {
      id = "socratic-tutor";
      path = "${inputs.agent-skills}/socratic-tutor/SKILL.md";
    }
  ];

  skillsManifest = pkgs.writeText "open-webui-skills.json" (builtins.toJSON skillsToSync);

  syncOpenWebuiSkills = pkgs.writers.writePython3Bin "sync-open-webui-skills"
    {
      libraries = [ pkgs.python3Packages.pyyaml ];
    }
    ''
      import json
      import os
      import re
      import time
      import urllib.error
      import urllib.request
      import yaml

      BASE_URL = "${openWebuiBaseUrl}"
      SKILLS_MANIFEST = (
          "${skillsManifest}"
      )
      PUBLIC_READ_GRANTS = [
          {"principal_type": "user", "principal_id": "*", "permission": "read"}
      ]


      def wait_for_server(timeout=60):
          deadline = time.time() + timeout
          health_url = f"{BASE_URL}/health"
          while time.time() < deadline:
              try:
                  with urllib.request.urlopen(health_url, timeout=2) as resp:
                      if resp.status == 200:
                          return
              except Exception:
                  pass
              time.sleep(1)
          raise RuntimeError(
              f"Open WebUI did not become healthy at {BASE_URL} within {timeout}s"
          )


      def api_request(method, path, api_key, payload=None):
          data = (
              json.dumps(payload).encode("utf-8") if payload is not None else None
          )
          headers = {
              "Authorization": f"Bearer {api_key}",
              "Content-Type": "application/json",
          }
          req = urllib.request.Request(
              f"{BASE_URL}{path}", data=data, headers=headers, method=method
          )
          try:
              with urllib.request.urlopen(req, timeout=15) as resp:
                  body = resp.read().decode("utf-8")
                  return resp.status, json.loads(body) if body else None
          except urllib.error.HTTPError as err:
              body = err.read().decode("utf-8", errors="replace")
              if err.code == 404:
                  return 404, None
              raise RuntimeError(
                  f"{method} {path} failed with HTTP {err.code}: {body}"
              ) from err


      def parse_skill_md(path):
          with open(path, "r", encoding="utf-8") as f:
              content = f.read()
          match = re.match(r"^---\n(.*?)\n---\n", content, re.DOTALL)
          if not match:
              raise ValueError(f"Missing YAML frontmatter in {path}")
          meta = yaml.safe_load(match.group(1)) or {}
          return meta["name"], meta.get("description"), content


      def main():
          key_file = os.environ["OPEN_WEBUI_API_KEY_FILE"]
          with open(key_file, "r", encoding="utf-8") as f:
              api_key = f.read().strip()

          with open(SKILLS_MANIFEST, "r", encoding="utf-8") as f:
              skills = json.load(f)

          wait_for_server()

          for skill in skills:
              skill_id = skill["id"]
              name, description, content = parse_skill_md(skill["path"])
              status, _ = api_request(
                  "GET", f"/api/v1/skills/id/{skill_id}", api_key
              )

              payload = {
                  "id": skill_id,
                  "name": name,
                  "description": description,
                  "content": content,
                  "is_active": True,
              }

              if status == 404:
                  payload["access_grants"] = PUBLIC_READ_GRANTS
                  api_request("POST", "/api/v1/skills/create", api_key, payload)
                  print(f"Created skill {skill_id}")
              else:
                  api_request(
                      "POST",
                      f"/api/v1/skills/id/{skill_id}/update",
                      api_key,
                      payload,
                  )
                  api_request(
                      "POST",
                      f"/api/v1/skills/id/{skill_id}/access/update",
                      api_key,
                      {"access_grants": PUBLIC_READ_GRANTS},
                  )
                  print(f"Synced skill {skill_id}")


      if __name__ == "__main__":
          main()
    '';
in
{
  # root-owned: systemd reads the env file below before dropping to
  # open-webui's DynamicUser
  sops.secrets."open-webui/oidc-client-secret".sopsFile = ./secrets/sso.yaml;
  sops.secrets."open-webui/api-key" = { };
  sops.secrets."open-webui/openrouter-api-key" = { };
  sops.secrets.brave-search-api-key = { };
  sops.templates."open-webui.env".content = ''
    OAUTH_CLIENT_SECRET=${config.sops.placeholder."open-webui/oidc-client-secret"}
    BRAVE_SEARCH_API_KEY=${config.sops.placeholder.brave-search-api-key}
    OPENAI_API_KEYS=not-needed;${config.sops.placeholder."open-webui/openrouter-api-key"}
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
      OPENAI_API_BASE_URLS = "http://${llamacpp.host}:${toString llamacpp.port}/v1;https://openrouter.ai/api/v1";
      BYPASS_MODEL_ACCESS_CONTROL = "true";

      # keep Nix as the source of truth on restart instead of seeding the DB once
      ENABLE_PERSISTENT_CONFIG = "false";

      # allow admin API keys (non-admins remain blocked by default)
      ENABLE_API_KEYS = "true";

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

  systemd.services.open-webui-sync-skills = {
    description = "Sync declarative skills into Open WebUI";
    after = [ "open-webui.service" ];
    requires = [ "open-webui.service" ];
    wantedBy = [ "multi-user.target" ];
    restartTriggers = [ syncOpenWebuiSkills ];
    environment.OPEN_WEBUI_API_KEY_FILE = config.sops.secrets."open-webui/api-key".path;
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${syncOpenWebuiSkills}/bin/sync-open-webui-skills";
    };
  };
}

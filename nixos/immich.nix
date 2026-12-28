{ config, pkgs, ... }:

{
  nixpkgs.overlays = [
    (final: prev: {
      # onnxruntime only builds its LLM/MoE CUDA kernels for SM75+, but the CUDA
      # provider references their host-side symbols unconditionally. With only
      # sm_61 (GTX 1070) the provider fails to load with an undefined
      # MoeGemmRunner symbol and immich falls back to a broken OpenVINO device.
      # Compiling that library (and its FP4 sibling, split out in 1.32) as
      # compute_75 PTX supplies the symbols; immich never runs those kernels.
      #
      # nccl is only for multi-GPU, and the OpenVINO provider crashes on this
      # machine, so both are left out.
      onnxruntime =
        (prev.onnxruntime.override {
          cudaSupport = true;
          ncclSupport = false;
          openvinoSupport = false;
        }).overrideAttrs
          (old: {
            # since 1.32 qmoe_offload.cc includes nvtx3/nvToolsExt.h even with
            # NVTX profiling off, and nixpkgs doesn't provide it
            buildInputs = old.buildInputs ++ [ final.cudaPackages.nvtx ];
            # nixpkgs' postFixup calls remove-references-to without declaring it
            nativeBuildInputs = old.nativeBuildInputs ++ [ final.removeReferencesTo ];
            postPatch = old.postPatch + ''
              substituteInPlace cmake/onnxruntime_providers_cuda.cmake \
                --replace-fail \
                'onnxruntime_filter_cuda_archs(_ort_llm_cuda_architectures MIN_SM 75)' \
                'onnxruntime_filter_cuda_archs(_ort_llm_cuda_architectures MIN_SM 75)
              if(NOT _ort_llm_cuda_architectures)
                set(_ort_llm_cuda_architectures "75-virtual")
              endif()' \
                --replace-fail \
                'onnxruntime_filter_cuda_archs(_ort_llm_fp4_cuda_architectures MIN_SM 75)' \
                'onnxruntime_filter_cuda_archs(_ort_llm_fp4_cuda_architectures MIN_SM 75)
              if(NOT _ort_llm_fp4_cuda_architectures)
                set(_ort_llm_fp4_cuda_architectures "75-virtual")
              endif()'
            '';
          });
    })
  ];

  # loaded by the immich module through LoadCredential, so root-owned is fine
  sops.secrets."immich/oidc-client-secret".sopsFile = ./secrets/sso.yaml;

  users.users.immich.extraGroups = [
    "render"
    "video"
  ];

  # pinned, as the default follows system.stateVersion. each major version has
  # its own data directory, so changing this without migrating the data first
  # starts immich on an empty database. immich 3.4 supports 14 through 19
  services.postgresql.package = pkgs.postgresql_19;

  services.immich = {
    enable = true;
    port = 2283;
    # only nginx reaches immich (on loopback); no firewall hole needed
    openFirewall = false;

    # enables access to all devices
    accelerationDevices = null;

    database = {
      enable = true;
      createDB = true;
    };

    settings = {
      server = {
        externalDomain = "https://photos.elladunbar.com";
        loginPageMessage = "Welcome to Ella Dunbar's self-hosted photo storage!";
      };

      # sso through authelia (see authelia.nix). the first sso login is linked
      # to the existing account with the same email, so the email in lldap
      # must match it. anyone authelia lets through without an account gets
      # one, as a regular user with no quota. password login stays on as a
      # fallback
      oauth = {
        enabled = true;
        issuerUrl = "https://auth.elladunbar.com";
        clientId = "immich";
        clientSecret._secret = config.sops.secrets."immich/oidc-client-secret".path;
        tokenEndpointAuthMethod = "client_secret_basic";
        buttonText = "Log in with SSO";
        autoRegister = true;
      };

      # welcome, album invite and album update mail, through the migadu
      # account in mail.nix
      notifications.smtp =
        let
          smtp = config.programs.msmtp.accounts.default;
        in
        {
          enabled = true;
          from = "Immich <${smtp.from}>";
          transport = {
            host = smtp.host;
            port = smtp.port;
            secure = true; # implicit tls
            username = smtp.user;
            password._secret = config.sops.secrets.smtp-password.path;
          };
        };

      # near the top of immich's recall benchmark at ~1 GiB less memory than
      # the SO400M models; the 1070's 8 GiB is shared with llama-cpp
      machineLearning.clip.modelName = "ViT-L-16-SigLIP2-256__webli";

      # one ML request at a time so concurrent jobs don't exhaust VRAM
      # (ocr already defaults to 1)
      job = {
        faceDetection.concurrency = 1;
        smartSearch.concurrency = 1;
      };
    };
  };

  systemd = {
    tmpfiles.rules = [
      "d /var/cache/immich/matplotlib 0700 immich immich -"
    ];
    services = {
      immich-machine-learning = {
        environment = {
          MPLCONFIGDIR = "/var/cache/immich/matplotlib";
          # unload each model after 1 min idle instead of 5, so models from
          # other job types don't hold VRAM while one job type runs
          MACHINE_LEARNING_MODEL_TTL = "60";
        };
      };
    };
  };
}

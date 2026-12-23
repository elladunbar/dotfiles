{
  config,
  lib,
  osConfig,
  pkgs,
  ...
}:
let
  # models never to pick, as provider/model the way `pi --list-models` shows
  # them, e.g. "xiaomi/mimo-v2.6-pro-ultraspeed"
  exclude = [ ];

  # prices are weighted by the tokens pi used in this many days, once there are
  # enough of them to be representative. until then, input and output count 3:1
  usageDays = 90;
  minUsageTokens = 1000000;

  setDefaultModel = pkgs.writeShellApplication {
    name = "pi-set-default-model";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.curl
      pkgs.findutils
      pkgs.gawk
      pkgs.jq
      config.programs.pi-coding-agent.package
    ];
    text = ''
      key_file=$1
      settings=$PI_CODING_AGENT_DIR/settings.json
      tmp=$(mktemp -d)
      trap 'rm -rf "$tmp"' EXIT

      # only lists models from providers that are signed in
      timeout 30 pi --list-models </dev/null |
        awk 'NR > 1 && NF >= 2 { print $1 "/" $2 }' >"$tmp/available"

      # prices per million tokens. this also lists models the plan doesn't
      # include, so it can't replace --list-models
      echo '{"type":"get_available_models"}' |
        timeout 30 pi --mode rpc --no-session |
        jq -c 'select(.command == "get_available_models") | .data.models
          | map({ key: "\(.provider)/\(.id)", value: .cost }) | from_entries' >"$tmp/costs"

      # the tokens of every request in pi's session files. forks copy their
      # parent's messages, so count each one once
      since=$(date -u -d '${toString usageDays} days ago' +%Y-%m-%dT%H:%M:%S)
      if [ -d "$PI_CODING_AGENT_DIR/sessions" ]; then
        find "$PI_CODING_AGENT_DIR/sessions" -type f -name '*.jsonl' \
          -mtime -${toString usageDays} -exec cat {} +
      fi |
        jq -cR --arg since "$since" 'fromjson? | objects | select((.timestamp // "") >= $since)
          | (.message.timestamp? // .timestamp) as $time | (.message.usage? // .usage?) | objects
          | { $time, input: (.input // 0), output: (.output // 0),
              cacheRead: (.cacheRead // 0), cacheWrite: (.cacheWrite // 0) }' |
        jq -cs 'unique' >"$tmp/usage"

      page=1
      while [ "$page" -le 10 ]; do
        # the key goes through stdin to stay out of the process list
        printf 'x-api-key: %s\n' "$(cat "$key_file")" |
          curl -fsS --connect-timeout 5 --max-time 15 -H @- \
            "https://artificialanalysis.ai/api/v2/language/models/free?page=$page" \
            >"$tmp/page-$page.json"
        [ "$(jq -r '.pagination.has_more' "$tmp/page-$page.json")" = true ] || break
        page=$((page + 1))
      done

      # match on the slug (claude-haiku-4-5), or on the words of the name in any
      # order without the effort, so "Claude 4.5 Haiku (Max)" is claude-haiku-4.5.
      # a model scored at several efforts counts with its best score.
      #
      # a model's price is what the recorded requests would have cost on it, per
      # million tokens. the pick is the elbow of score against that price, on a
      # linear scale: of the models that nothing as cheap beats, it's the one
      # furthest above the straight line from the cheapest to the most capable.
      # with no such bulge, it's the most capable
      jq -s --rawfile available "$tmp/available" \
        --slurpfile costs "$tmp/costs" --slurpfile usage "$tmp/usage" \
        --argjson exclude ${lib.escapeShellArg (builtins.toJSON exclude)} '
        def slug: ascii_downcase | gsub("[^a-z0-9]+"; "-");
        def words: ascii_downcase | gsub("\\(.*?\\)"; "") | [scan("[a-z0-9.]+")] | sort;
        def tokens: .input + .output + .cacheRead + .cacheWrite;
        # pi reports a cache write price of 0 where writes cost the same as input
        def request_price($cost): . as $u
          | ($u.input + $u.cacheRead + $u.cacheWrite) as $prompt
          | ([ $cost.tiers[]? | select($prompt > .inputTokensAbove) ]
              | max_by(.inputTokensAbove) // $cost) as $c
          | $u.input * $c.input + $u.output * $c.output + $u.cacheRead * $c.cacheRead
            + $u.cacheWrite * (if $c.cacheWrite > 0 then $c.cacheWrite else $c.input end);
        ($usage[0] | map(tokens) | add // 0) as $total
        | ($total >= ${toString minUsageTokens}) as $measured
        | def price: . as $cost | if $cost == null then null
            elif $measured then ([ $usage[0][] | request_price($cost) ] | add) / $total
            else (3 * $cost.input + $cost.output) / 4 end;
        def percent($field): ($usage[0] | map(.[$field]) | add) * 1000 / $total | round / 10;
        [ .[].data[]
          | { slug: (.slug | slug), words: (.name | words),
              score: .evaluations.artificial_analysis_intelligence_index }
          | select(.score != null) ] as $scored
        | [ $available | split("\n")[] | select(. != "") | select(IN($exclude[]) | not)
            | { ref: ., provider: sub("/.*"; ""), model: sub("^[^/]*/"; "") }
            | (.model | slug) as $slug | (.model | words) as $words
            | .score = ([ $scored[] | select(.slug == $slug or .words == $words) | .score ] | max)
            | .price = ($costs[0][.ref] | price) ]
        | map(select(.score != null and .price != null)) as $usable
        | (reduce ($usable | sort_by(.price, -.score))[] as $m ([];
            if length == 0 or $m.score > .[-1].score then . + [$m] else . end)) as $frontier
        | (if ($frontier | length) < 3 then $frontier[-1] else
            $frontier[0] as $a | $frontier[-1] as $b
            | ($frontier | map(. + { bulge: ((.score - $a.score) / ($b.score - $a.score)
                - (.price - $a.price) / ($b.price - $a.price)) }) | max_by(.bulge))
            | if .bulge > 0.000001 then . else $b end
          end) as $best
        | { best: $best,
            basis: (if $measured then
                "pi: prices weighted by \($total) tokens used in ${toString usageDays} days: \(percent("input"))% input, \(percent("cacheRead"))% cache read, \(percent("cacheWrite"))% cache write, \(percent("output"))% output"
              else "pi: prices weighted 3:1 input to output, only \($total) tokens used in ${toString usageDays} days" end),
            table: ($usable | sort_by(.price, -.score) | map(
              "pi: \(if .ref == $best.ref then "*" else " " end) \(.score)  $\(.price * 1000 | round / 1000)/M  \(.ref)")),
            unusable: map(select(.score == null or .price == null) | .ref) }
      ' "$tmp"/page-*.json >"$tmp/result"

      jq -r '.basis, .table[], (.unusable | select(length > 0) | "pi: no score or price for \(join(", "))")' "$tmp/result"
      if ! jq -e '.best' "$tmp/result" >/dev/null; then
        echo "pi: none of the available models has a score and a price" >&2
        exit 1
      fi

      [ -s "$settings" ] || echo '{}' >"$settings"
      # written next to the original so that mv replaces it atomically
      new=$(mktemp "$settings.XXXXXX")
      trap 'rm -rf "$tmp" "$new"' EXIT
      jq --slurpfile result "$tmp/result" '
        .defaultProvider = $result[0].best.provider | .defaultModel = $result[0].best.model
      ' "$settings" >"$new"
      mv "$new" "$settings"
      jq -r '.best | "pi: default model is \(.ref), intelligence index \(.score), the elbow of score against price"' "$tmp/result"
    '';
  };
in
{
  # on every switch, make pi's default the available model at the elbow of
  # Artificial Analysis's Intelligence Index (https://artificialanalysis.ai)
  # against price.
  # this also runs at boot, maybe before the network is up. any failure keeps
  # the current default and never fails the activation
  home.activation.piDefaultModel = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    PI_CODING_AGENT_DIR=${lib.escapeShellArg config.programs.pi-coding-agent.configDir} \
      run ${lib.getExe setDefaultModel} \
      ${osConfig.sops.secrets.artificial-analysis-api-key.path} ||
      echo "pi: keeping the current default model" >&2
  '';
}

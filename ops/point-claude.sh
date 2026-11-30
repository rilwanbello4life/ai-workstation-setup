#!/usr/bin/env bash
# Point Claude Code at whatever is serving, and print the command that starts it.
#
#   ./point-claude.sh           find the server, update the settings, print the command
#   ./point-claude.sh 8082      this port only - the caller knows what it just started
#   ./point-claude.sh --check   report the drift, write nothing
#
# Why this exists: ~/.claude/settings.json names the model by the id the
# server reports - 'qwen3.8-flash-next-nvfp4-nvfp4', not the preset name -
# beside the base URL, the context window and the flags that keep a local
# box quiet. Retyping that after every switch is where the drift starts:
# Claude answers from the pack you switched away from, and the settings file
# is the only place that knows. So the scripts that start a model call this
# one - switch.sh, up.sh, ai-resume - and it asks the running server for
# everything: /v1/models is the truth about the id and the window, and a
# preset list would only ever be a second opinion.
#
# The writing itself belongs to the engine: for Strata this runs
# 'strata connect claude-code --write --yes', which is tested against Claude
# Code, merges with the file, and keeps a *.strata-bak-* of what it
# replaces. What it wrote is then checked against the server, because that
# writer reads strata's own state and state that is missing makes it
# describe a generic server rather than this one; the built-in merge below
# takes over when that happens, and is the only writer for Basalt - same
# API, not a Strata server, so strata's writer cannot describe it. What
# either writer touches is the model routing and nothing else - anything
# else the file holds is left alone.
#
# Only the engines that speak the Anthropic API are pointed at. llama.cpp
# answers OpenAI only, so 8081 is refused with the reason rather than
# written into a file Claude reads. When both speakers answer, 8080 wins
# the probe - the caller that means 8082 says so.

source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../server" && pwd)/common.sh"
require_not_root

CHECK=no
PORT=""
while (( $# )); do
    case "$1" in
        --check)   CHECK=yes; shift ;;
        -h|--help) sed -n '2,31p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
        ''|*[!0-9]*) die "Unknown argument: $1 (try --help)" ;;
        *)         PORT="$1"; shift ;;
    esac
done

SETTINGS="$HOME/.claude/settings.json"

# Claude Code speaks the Anthropic API; only these two engines answer it.
if [[ "$PORT" == 8081 ]]; then
    info "llama.cpp (8081) answers the OpenAI API only - Claude Code cannot read it."
    info "settings.json left pointing at what it can speak to."
    exit 0
fi
PORTS=("$PORT")
[[ -n "$PORT" ]] || PORTS=(8080 8082)

have curl   || die "curl is missing."
have python3 || die "python3 is missing."

# Ask the server for its id and its window. An explicit port means the
# caller started this server seconds ago and Basalt in particular takes a
# few to bind, so that case waits; a probe is a question asked once.
MODEL_ID="" CTX=""
for p in "${PORTS[@]}"; do
    tries=1
    [[ "$PORT" == "$p" ]] && tries=18
    for (( i = 0; i < tries; i++ )); do
        MODEL_ID="" CTX=""
        if json="$(curl -fsS -m 4 "http://127.0.0.1:$p/v1/models" 2>/dev/null)"; then
            read -r MODEL_ID CTX < <(printf '%s' "$json" | python3 -c '
import json, sys
try:
    m = (json.load(sys.stdin).get("data") or [{}])[0]
except Exception:
    sys.exit()
lim = m.get("limit") or {}
print(m.get("id") or "", m.get("max_model_len") or lim.get("context") or "")') || true
            [[ -n "$MODEL_ID" ]] && { PORT="$p"; break 2; }
        fi
        (( i + 1 < tries )) && sleep 5
    done
done

if [[ -z "$MODEL_ID" ]]; then
    info "No Anthropic-speaking server is answering on ${PORTS[*]}."
    info "Start one:  ./ops/switch.sh strata <preset>   or   ./ops/switch.sh basalt <pack>"
    exit 0
fi

BASE="http://127.0.0.1:$PORT"
export SETTINGS MODEL_ID CTX BASE

# What the file says right now, for the report and for --check. The
# comparison is by value, not bytes: strata's writer and the built-in
# merge may order keys differently, and only the values are load-bearing.
was="$(python3 - <<'PY'
import json, os
try:
    print(json.load(open(os.environ["SETTINGS"])).get("env", {}).get("ANTHROPIC_MODEL", ""))
except Exception:
    print("")
PY
)"

# The load-bearing values, compared by value and not bytes: the two
# writers may order keys differently, and only the values decide whether
# Claude answers from the right pack. Prints the drifted keys, empty for
# clean. Checked after --check, and again after strata's writer ran -
# that writer reads strata's own state, and state that is missing or
# stale makes it describe a generic 'strata' server rather than this one.
settings_drift() {
    python3 - <<'PY'
import json, os
want = {"ANTHROPIC_BASE_URL": os.environ["BASE"], "ANTHROPIC_MODEL": os.environ["MODEL_ID"]}
if os.environ["CTX"]:
    want["CLAUDE_CODE_MAX_CONTEXT_TOKENS"] = os.environ["CTX"]
try:
    env = json.load(open(os.environ["SETTINGS"])).get("env", {})
except FileNotFoundError:
    print("no settings.json")
    raise SystemExit
except Exception:
    print("unreadable JSON")
    raise SystemExit
bad = [k for k, v in want.items() if env.get(k) != v]
print(", ".join(bad) if bad else "")
PY
}

if [[ "$CHECK" == yes ]]; then
    drift="$(settings_drift)"
    if [[ -z "$drift" ]]; then
        ok "Claude Code already points at $MODEL_ID on $BASE."
    else
        err "settings.json does not match what is serving: $drift."
        err "  Run:  ./ops/point-claude.sh"
        exit 1
    fi
    exit 0
fi

# A run that would change nothing changes nothing: no write, and in
# particular no fresh *.strata-bak-* from strata's writer.
if [[ -z "$(settings_drift)" ]]; then
    ok "Claude Code already points at $MODEL_ID on $BASE."
else
    wrote=no
    if [[ "$PORT" == 8080 ]] && have strata; then
        # The engine's own writer. Its report is forty lines of advice for a
        # first-time setup; the machine path keeps the verdict and prints its
        # own, and a backup of the replaced file is strata's to keep.
        strata connect claude-code --write --yes >/dev/null 2>&1 || true
        [[ -z "$(settings_drift)" ]] && wrote=yes
    fi
    if [[ "$wrote" != yes ]]; then
        if [[ "$PORT" == 8080 ]]; then
            info "strata's writer did not produce what is serving; using the built-in merge."
        fi
        # The built-in merge, and the only writer Basalt gets: the model
        # routing and nothing else. Flags already in the file are never
        # overruled, only supplied where absent.
        export PORT
        python3 - <<'PY' || die "Could not update $SETTINGS - the reason is on stderr above."
import json, os, sys

path, model, ctx, port = (os.environ[k] for k in ("SETTINGS", "MODEL_ID", "CTX", "PORT"))
try:
    cfg = json.load(open(path))
except FileNotFoundError:
    cfg = {}
except json.JSONDecodeError:
    sys.exit(f"refusing to overwrite unreadable JSON: {path}")

env = cfg.setdefault("env", {})
env["ANTHROPIC_BASE_URL"] = f"http://127.0.0.1:{port}"
env.setdefault("ANTHROPIC_AUTH_TOKEN", "strata-local")
for k in ("ANTHROPIC_MODEL", "ANTHROPIC_SMALL_FAST_MODEL",
          "ANTHROPIC_DEFAULT_SONNET_MODEL", "ANTHROPIC_DEFAULT_OPUS_MODEL",
          "ANTHROPIC_DEFAULT_HAIKU_MODEL"):
    env[k] = model
if ctx:
    env["CLAUDE_CODE_MAX_CONTEXT_TOKENS"] = str(ctx)
for k in ("CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC", "DISABLE_AUTOUPDATER",
          "DISABLE_TELEMETRY"):
    env.setdefault(k, "1")
env.setdefault("CLAUDE_CODE_MAX_OUTPUT_TOKENS", "32768")
cfg.setdefault("skipDangerousModePermissionPrompt", True)

os.makedirs(os.path.dirname(path), exist_ok=True)
tmp = path + ".tmp"
with open(tmp, "w") as f:
    f.write(json.dumps(cfg, indent=2) + "\n")
os.replace(tmp, path)
PY
    fi

    if [[ -n "$was" && "$was" != "$MODEL_ID" ]]; then
        ok "Claude Code now points at $MODEL_ID on $BASE (was $was)."
    else
        ok "Claude Code now points at $MODEL_ID on $BASE."
    fi
fi

# The line the whole exercise exists to make copyable - printed whether
# this run wrote the file or found it already right.
echo
echo "Start it:"
echo
echo "claude --allow-dangerously-skip-permissions"

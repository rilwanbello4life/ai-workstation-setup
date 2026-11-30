#!/usr/bin/env bash
# Replace the workload of the kind you are starting, not everything else.
#
#   ./switch.sh strata <preset>     a Strata MoE pack on 8080
#   ./switch.sh llamacpp <file>     a GGUF on llama.cpp, 8081
#   ./switch.sh basalt <pack>       a .basalt pack on 8082
#   ./switch.sh comfyui             image and video, 8188
#   ./switch.sh stop <kind>         one workload down, the rest stay up
#   ./switch.sh none                stop all four, free everything
#   ./switch.sh status              what holds the GPU right now
#
# A target takes over its own kind and leaves the others up: a Strata swap
# stops the pack already serving, a llama.cpp swap stops the server that
# already has 8081, ComfyUI replaces its own process. They do coexist now,
# and the setting that makes that real is Strata's --vram-reserve-mib
# (ubuntu/common.sh) - the kit ships it at 0, so a pack claims the whole card
# and a second workload gets whatever the card has left over - the kit now
# ships a 384 MiB room there rather than none, because that is what the MTP
# draft layer's graph captures need and a full card refuses them. A small GGUF or
# a quantised image pipeline that fits that starts; a 12 GB one against a 14
# GB pack does not, and the loader is what says so. 16 GB still has to hold
# what you ask of it, and a start that is short does not refuse cleanly: it
# dies deep in a CUDA library, or the desktop locks up while the kernel pages.
# So the question is never "does the launcher allow it", it is "does the card
# hold it" - and 'status' answers that.
#
# Room is what Strata's --vram-reserve-mib leaves, and it is overridable per
# start - STRATA_VRAM_RESERVE_MIB=6144 ./switch.sh strata <preset> hands back
# 6 GiB instead of the none this kit asks for by default - but a room big
# enough for a 9 GB GGUF is not a room this card has: with that GGUF up, what
# is left is under Strata's own floor,
# so the 14B checker the agent layer wants (reference/agent-orchestration.md)
# runs beside a pack on a 32 GB card, not here. Two answers on this box mean
# a smaller GGUF in the room you left, or the 14B while no pack is resident.
# switch.sh status is what shows the room; a start that is short of it dies
# deep in a CUDA library rather than saying so.
#
# Basalt is the fifth name here, and the one that moves the arithmetic off the
# card. It reads its own .basalt packs - nothing is shared with the other four,
# a .basalt file is read by no other engine and a GGUF by none of it - so its
# rows in the lists below are its own. What makes it different is that its
# limit is RAM, not VRAM: the default pack is 67 GB on disk and the engine
# mmaps it, while a Strata pack pins 25-62 GB of system RAM beside it, and
# 89 GB of RAM holds one of them, not both. So a basalt start that fails here
# fails in its loader over a full memory bar rather than over a full card, and
# --stop-others is the option that answers it. --vram-reserve-mib does not:
# it moves memory between the two halves of one card, and this pair is short
# of a different resource entirely.
#
# --stop-others stops all four first, for when the card really is full.
# --pause-cluster frees the platform's ~15 GB of RAM as well, which the
# largest packs need. ops/up.sh or 'ai-resume' brings that back. Neither
# flag needs giving for unsloth-ud-q4_k_xl: it is the one pack that cannot
# fit while anything else is resident, so switching to it applies both on its
# own (the table is ubuntu/common.sh: strata_pack_needs_machine).
#
# Background: reference/ports.md ("What can run at the same time")

source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../server" && pwd)/common.sh"
require_not_root

PAUSE_CLUSTER=no
STOP_OTHERS=no
args=()
for a in "$@"; do
    case "$a" in
        --pause-cluster) PAUSE_CLUSTER=yes ;;
        --stop-others) STOP_OTHERS=yes ;;
        -h|--help) sed -n '2,55p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) args+=("$a") ;;
    esac
done
set -- ${args[@]+"${args[@]}"}

[[ "$(uname -s)" == "Linux" ]] || die "This is for the Ubuntu side, not $(uname -s)."

# Basalt's own paths - the same three ubuntu/14-basalt.sh writes. Named here
# rather than inside its branch, because a stop needs the binary's path and a
# stop must not depend on the branch that starts it.
BASALT_BIN="$APPS/basalt/bin/basalt"
BASALT_CONFIG="$APPS/basalt/basalt_config.json"
BASALT_PACK_DIR="$AI_ROOT/basalt"

# The settings helper beside this script. A start that Claude Code can speak
# to ends by pointing its settings at what came up (ops/point-claude.sh);
# a settings write must never fail a model start, so every call ends in
# '|| true'.
POINT_CLAUDE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/point-claude.sh"

TARGET="${1:-status}"
ARG="${2:-}"

# ---------------------------------------------------------------------------
gpu_holders() {
    # Processes with the card open, by name. nvidia-smi is authoritative here;
    # pgrep would miss a pack that Strata launched under another name.
    have nvidia-smi || return 0
    nvidia-smi --query-compute-apps=pid,process_name --format=csv,noheader 2>/dev/null
}

# One function per workload, so a target can name the one it replaces. STOPPED
# is a global rather than a local, because the count is what the caller reports
# after stopping - and stopping is what four of the five branches do.
STOPPED=0

# The unit that keeps a pack outliving its terminal is still there after the
# pack is gone. Its main process is a watch loop that ends when the engine
# stops answering, and a switch answers on the new pack long before that loop
# has polled twice, so the old unit survives the switch with nothing under it
# and keeps asking `strata launch --status` every 15 seconds about a pack it
# does not own. Checked on this box: two `run-p*.service` units active after
# one switch, the older one holding no process. They are found by their
# command line, because a transient unit's name carries nothing to match on -
# systemd-run files the command it was given as the unit's description.
stop_strata_units() {
    local u
    while read -r u; do
        [[ -n "$u" ]] || continue
        systemctl --user stop "$u" 2>/dev/null || true
    done < <(systemctl --user list-units --type=service --no-pager 2>/dev/null \
                | awk '/strata launch/ {print $1}' | grep -E '^run-[a-z0-9-]+\.service$')
}

stop_strata() {
    have strata && strata launch --status >/dev/null 2>&1 || return 0
    info "Stopping Strata."
    strata launch --stop >/dev/null 2>&1 || true
    stop_strata_units
    STOPPED=$(( STOPPED + 1 ))
}

stop_llamacpp() {
    pgrep -f 'llama-server' >/dev/null 2>&1 || return 0
    info "Stopping llama.cpp."
    pkill -f 'llama-server' 2>/dev/null || true
    STOPPED=$(( STOPPED + 1 ))
}

stop_comfyui() {
    pgrep -f 'ComfyUI/main.py' >/dev/null 2>&1 || return 0
    info "Stopping ComfyUI."
    pkill -f 'ComfyUI/main.py' 2>/dev/null || true
    STOPPED=$(( STOPPED + 1 ))
}

# Basalt's three processes - the wrapper, the Python server it starts, and the
# engine that server spawns - all carry the binary's own path in their
# command line, the server as --engine-bin. That path is the whole pattern,
# and it has to be: the module name alone is not. Strata's server is
# 'python -m serve.server' as well, so a pattern on that name answers for both
# engines, and asking to stop Basalt would take the pack already serving down
# with it. The word 'basalt' alone is wrong at the other end: it matches the
# phase that installs it, the hf download that fetches a pack, and any command
# line that merely names a pack's path.
stop_basalt() {
    pgrep -f "$BASALT_BIN" >/dev/null 2>&1 || return 0
    info "Stopping Basalt."
    pkill -f "$BASALT_BIN" 2>/dev/null || true
    STOPPED=$(( STOPPED + 1 ))
}

# One name for one workload, so a caller can say which kind it means without
# knowing which function that kind is. 'all' is what none and --stop-others use.
stop_one() {
    case "$1" in
        strata)   stop_strata ;;
        llamacpp) stop_llamacpp ;;
        basalt)   stop_basalt ;;
        comfyui)  stop_comfyui ;;
        all)      stop_strata; stop_llamacpp; stop_basalt; stop_comfyui ;;
        *)        return 1 ;;
    esac
}

# What a start stops: the workload of the same kind, unless --stop-others says
# otherwise. Stopping the same kind is never optional. A Strata pack loaded on
# top of the pack already serving keeps both resident, and the second one's KV
# pool has nowhere to go; a llama-server beside the one on 8081 answers from
# the wrong port half the time. What is different is the *other* kinds - they
# stay up, and the card, not this script, decides whether they fit.
stop_for_target() {
    STOPPED=0
    if [[ "$STOP_OTHERS" == yes ]]; then
        stop_one all
    else
        stop_one "$TARGET" || true
    fi
    # Give the driver a moment to actually release the memory; starting the
    # next workload against a card that is still freeing looks like an OOM.
    (( STOPPED )) && sleep 3
    if [[ "$STOP_OTHERS" == yes ]]; then
        ok "Stopped $STOPPED model server(s); the card is free."
    else
        ok "Stopped $STOPPED model server(s). The others are left running."
    fi
}

stop_everything() {
    STOPPED=0
    stop_one all
    (( STOPPED )) && sleep 3
    ok "Stopped $STOPPED model server(s)."
}

show_status() {
    section "What holds the GPU"
    # The '|| true' matters: without it, set -e kills the script here on any
    # machine where nvidia-smi exists but fails, and the only thing on screen
    # is the section header.
    local apps; apps="$(gpu_holders || true)"
    if [[ -n "$apps" ]]; then
        printf '%s\n' "$apps" | sed 's/^/    /'
    else
        info "Nothing is using the GPU."
    fi

    if have strata; then
        strata launch --status 2>/dev/null | sed 's/^/    /' || true
    fi

    echo
    if have nvidia-smi; then
        nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader \
            2>/dev/null | sed 's/^/    VRAM: /' || true
    fi
    free -g 2>/dev/null | awk 'NR<=2 {print "    " $0}' || true
}

# ---------------------------------------------------------------------------
case "$TARGET" in
status)
    show_status
    ;;

stop)
    [[ -n "$ARG" ]] || die "Which kind? ./switch.sh stop <strata|llamacpp|basalt|comfyui>"
    section "Stopping $ARG"
    STOPPED=0
    stop_one "$ARG" || die "Unknown kind '$ARG'. One of: strata, llamacpp, basalt, comfyui."
    (( STOPPED )) && sleep 3
    if (( STOPPED )); then
        ok "Stopped $STOPPED model server(s). The others are left running."
    else
        info "Nothing of that kind was running."
    fi
    show_status
    ;;

none)
    section "Stopping everything"
    stop_everything
    show_status
    ;;

strata)
    [[ -n "$ARG" ]] || {
        have strata && strata launch --list-presets 2>/dev/null | sed 's/^/    /'
        die "Which preset? ./switch.sh strata <preset>"
    }
    have strata || die "strata is not installed. Run ubuntu/07-strata.sh --install."

    # The tier-G preparation, applied whether or not the flags were given.
    # This pack cannot fit while the platform or another server is resident
    # (ubuntu/common.sh: strata_pack_needs_machine), and what it costs to
    # skip the preparation is not a clean refusal but twenty minutes of the
    # desktop restarting an engine that dies at warm-up. Setting the flags
    # before stop_for_target makes the preparation run in the only order that
    # works: every workload down, the driver given its moment, the cluster
    # paused, and only then the start.
    if strata_pack_needs_machine "$ARG"; then
        if [[ "$PAUSE_CLUSTER" != yes || "$STOP_OTHERS" != yes ]]; then
            info "$ARG needs the whole machine: stopping every workload and pausing the cluster first."
        fi
        PAUSE_CLUSTER=yes
        STOP_OTHERS=yes
    fi

    section "Switching to Strata: $ARG"
    stop_for_target

    if [[ "$PAUSE_CLUSTER" == yes ]]; then
        have ai-pause || die "ai-pause is missing - run server/01-server-base.sh --apply."
        info "Pausing the cluster to free ~15 GB."
        ai-pause --cluster || ai-pause || true
        info "The cluster stays paused; 'ai-resume' or 'r1wc start pause' brings it back."
    fi

    # Set here as well as in the generated shell environment, because this
    # is the one that cannot go stale. The shell file is only rewritten when
    # a setup script runs, so a machine installed before that value existed
    # keeps launching Strata without it - and the symptom appears three hops
    # away, as a provider error in n8n or Open WebUI rather than as Strata
    # declining a Host header. Exported, not assumed: Strata reads it once,
    # at startup, so a value added to the shell later does nothing until the
    # pack is restarted.
    export STRATA_ALLOWED_HOSTS="${STRATA_ALLOWED_HOSTS:-localhost,127.0.0.1,strata.platform.svc.cluster.local,strata.platform.svc,strata,10.42.0.1}"

    # The engine settings for this card, applied at the start rather than only
    # baked into the preset. ubuntu/07-strata.sh writes them into the presets it
    # installs, but a preset that predates this change has never seen them, and
    # re-stating the same values costs nothing. A --set given on the command
    # line still wins over both, which is user_args.py's merge rule: the
    # person's value sits over whatever was generated.
    strata_args_for "$ARG"
    info "Loading. The desktop will be sluggish for 1-3 minutes."
    strata_detached --preset "$ARG" --yes --no-tui "${STRATA_ARGS[@]}" \
        || die "Strata failed to launch. Try: strata launch --preset $ARG"
    ok "Serving on http://127.0.0.1:8080/v1"
    # Saying what stayed up, because it is the card's answer rather than this
    # script's: a workload that kept its process is only useful if the 16 GB
    # still holds it, and 'status' is the one command that shows the cost.
    if gpu_holders | grep -qiE 'llama-server|ComfyUI|basalt'; then
        info "Something else still holds the card. ./switch.sh status shows what each of them costs."
    fi
    "$POINT_CLAUDE" 8080 || true
    ;;

llamacpp)
    launcher="$APPS/start-llama-server.sh"
    [[ -x "$launcher" ]] || die "Not found: $launcher. Run ubuntu/04-llamacpp.sh."
    [[ -n "$ARG" ]] || {
        info "Available GGUFs in $AI_ROOT/gguf:"
        ls -1 "$AI_ROOT/gguf" 2>/dev/null | sed 's/^/    /' || info "    (none - run ubuntu/10-models.sh text)"
        die "Which model? ./switch.sh llamacpp <file.gguf>"
    }

    section "Switching to llama.cpp: $ARG"
    stop_for_target
    info "Starting in the background; log: /tmp/llama-server.log"
    nohup "$launcher" "$ARG" >/tmp/llama-server.log 2>&1 &
    sleep 5
    if pgrep -f 'llama-server' >/dev/null 2>&1; then
        ok "Serving on http://127.0.0.1:8081/v1"
        info "Claude Code is not pointed here - llama.cpp answers the OpenAI API only."
    else
        err "It did not stay up. Last lines:"
        tail -n 20 /tmp/llama-server.log | sed 's/^/    /'
        err "A card that is already full fails inside the loader, which is what these lines are."
        err "To free everything first: ./switch.sh llamacpp \"$ARG\" --stop-others"
        exit 1
    fi
    ;;

basalt)
    [[ -x "$BASALT_BIN" ]] || die "Not found: $BASALT_BIN. Run ubuntu/14-basalt.sh."
    [[ -n "$ARG" ]] || {
        info "Basalt packs in $BASALT_PACK_DIR:"
        found="$(find "$BASALT_PACK_DIR" -maxdepth 1 -name '*.basalt' -printf '%f\n' 2>/dev/null | sort || true)"
        if [[ -n "$found" ]]; then printf '%s\n' "$found" | sed 's/^/    /'
        else info "    (none - run ubuntu/14-basalt.sh)"
        fi
        die "Which pack? ./switch.sh basalt <file.basalt>"
    }
    # A bare name is resolved here rather than handed over: the engine makes
    # the path absolute against the config file's directory, so a name given
    # as it comes would be looked for beside the config, not beside the packs.
    pack="$ARG"
    [[ -f "$pack" ]] || pack="$BASALT_PACK_DIR/$ARG"
    [[ -f "$pack" ]] || die "No such pack: $ARG. Basalt packs live in $BASALT_PACK_DIR."

    section "Switching to Basalt: $ARG"
    stop_for_target
    # The platform's ~15 GB is worth asking for here more than it is for a
    # Strata pack: this engine's limit is RAM, and 15 GB of it is the
    # difference between a pack that maps and one that pages.
    if [[ "$PAUSE_CLUSTER" == yes ]]; then
        have ai-pause || die "ai-pause is missing - run server/01-server-base.sh --apply."
        info "Pausing the cluster to free ~15 GB."
        ai-pause --cluster || ai-pause || true
    fi
    info "Starting in the background; log: /tmp/basalt.log"
    # The pack goes on the command line as well as in the config, because the
    # command line wins over the config for every model: a start that names a
    # pack starts that pack, whatever the config was left naming.
    nohup "$BASALT_BIN" serve --config "$BASALT_CONFIG" "$pack" >/tmp/basalt.log 2>&1 &
    sleep 5
    if pgrep -f "$BASALT_BIN" >/dev/null 2>&1; then
        ok "Serving on http://127.0.0.1:8082/v1"
        info "Its stats page - the loading, the tok/s, where the experts ended up - is http://127.0.0.1:8082/"
        "$POINT_CLAUDE" 8082 || true
    else
        err "It did not stay up. Last lines:"
        tail -n 20 /tmp/basalt.log | sed 's/^/    /'
        err "On this box the short resource is RAM, not VRAM: a 67 GB pack and the 25-62 GB a Strata pack pins do not fit in 89 GB."
        err "To stop the others first: ./switch.sh basalt \"$ARG\" --stop-others"
        exit 1
    fi
    ;;

comfyui)
    launcher="$APPS/start-comfyui.sh"
    [[ -x "$launcher" ]] || die "Not found: $launcher. Run ubuntu/05-comfyui.sh."

    section "Switching to ComfyUI"
    stop_for_target
    info "Starting in the background; log: /tmp/comfyui.log"
    nohup "$launcher" >/tmp/comfyui.log 2>&1 &
    sleep 5
    if pgrep -f 'ComfyUI/main.py' >/dev/null 2>&1; then
        ok "Web UI on http://127.0.0.1:8188"
    else
        err "It did not stay up. Last lines:"
        tail -n 20 /tmp/comfyui.log | sed 's/^/    /'
        err "A card that is already full fails inside the loader, which is what these lines are."
        err "To free everything first: ./switch.sh comfyui --stop-others"
        exit 1
    fi
    ;;

*)
    die "Unknown target '$TARGET'. One of: strata, llamacpp, basalt, comfyui, stop <kind>, none, status."
    ;;
esac

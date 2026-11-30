#!/usr/bin/env bash
# Phase 8.13 - Basalt: the second Flash-Next engine, and the packs it needs.
#
#   ./14-basalt.sh              the engine, its venv, and one pack
#   ./14-basalt.sh --show       what is in place, and what the floors say
#   ./14-basalt.sh --list-packs the packs on the hub, smallest first
#   ./14-basalt.sh --pack NAME  fetch that pack instead of the default
#   ./14-basalt.sh --no-pack    the engine only, no 67 GB download
#
# Basalt is a fork of Strata (MIT, credited in the archive's own
# THIRD_PARTY_LICENSES) aimed at the same card and the same family of models,
# so it is not a second thing to learn: it is the same hybrid engine with the
# mixture-of-experts placement made a tiered decision - experts the card does
# not hold go to page-locked RAM, and below that to the file itself, which is
# why a 67 GB pack runs on a 16 GB card at all.
#
# The question asked - "do I need to download additional models for it" - is
# yes, and the reason is the container, not the weights. A `.basalt` file
# carries the dense weights, the experts, the source tensors (embedding, PLE
# table, native projections, head), the draft layer and the 8-bit
# hyper-connection copies in one file of its own format. It reads no GGUF, and
# Strata reads no `.basalt`, so the moment a pack is fetched the same
# Flash-Next weights exist on this machine twice, in two formats that neither
# engine can convert. Nothing here is reusable across engines, and the cost is
# the whole pack: 67 GB for the tier this box's default sits in.
#
# Four facts decide whether the engine runs at all. All four are checked
# before the 69 MB archive is fetched rather than discovered after it, because
# every one of them fails in a way that looks like a working install:
#
#   sm_120        Blackwell only. Every other architecture is refused, with
#                 one exception in a multi-GPU tier this box does not have.
#                 nvidia-smi's compute_cap is the answer, and 12.0 is it.
#   CUDA 13       the archive holds no CUDA libraries - upstream's own
#                 sentence is "They hold no CUDA libraries and no Python
#                 environment" - so libcudart.so.13 has to be on the loader
#                 path already. ldconfig says whether it is.
#   driver R580+  the archives are built with CUDA 13.0.2, whose Linux
#                 minimum is 580.95.05. Below that the failure is not a
#                 refusal: an older 615 build made every reply loop endlessly,
#                 and 615.71.09 fixed it (upstream #514). A reply that loops
#                 or garbles is a driver bug to fix before anything else, not
#                 a config bug to chase.
#   AVX2          the CPU expert kernels. /proc/cpuinfo says whether the host
#                 has it.
#
# Two more decide where it lands:
#
#   port 8082     upstream's default is 8080, which is Strata's on this
#                 machine, and 8081 is llama.cpp's. One port is one server;
#                 the second to bind fails, and reads as a dead service
#                 rather than as a collision.
#   .venv         `bin/basalt serve` defaults --python to .venv/bin/python
#                 "in the source tree" - the binary's own usage line - and
#                 basalt-bench reads data/bench beside it. So the archive's
#                 tree is kept whole and IS $APPS/basalt: bin/, serve/, data/,
#                 .venv and basalt_config.json all sit at one level, and the
#                 venv is created there rather than beside it.
#
# The RAM arithmetic decides what can run beside what, and it is worth
# reading before the download: this box has 89 GB of RAM, and a Strata pack
# already pins 25-62 GB of it. A 67 GB basalt pack wants the same room for the
# experts the card does not hold. So basalt and Strata are alternatives here,
# not co-residents - ops/switch.sh knows this server now, so a start stops the
# basalt pack already serving, but the other kind stays up and will not fit
# beside it. Ask for --stop-others, or leave the engine to free its own VRAM
# with idle-sleep, which is in the Use block below.
#
# Safe to re-run. The archive is fetched once, the venv is skipped when it is
# already there, and a basalt_config.json you have been editing is left alone
# rather than overwritten.
#
# Background: reference/filesystem-map.md (where it lands),
#             reference/ports.md (what listens where),
#             reference/manual-ubuntu.md (the phases, in order)

source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
require_not_root

# Pinned to a release rather than to "latest": the digest below belongs to
# this archive, and a release that moved without this line being bumped would
# be fetched and then refused on the digest rather than silently installed.
VERSION=0.5.7
ARCHIVE="basalt-v${VERSION}-linux-x64.tar.gz"
ARCHIVE_URL="https://github.com/jesdga95/basalt/releases/download/v${VERSION}/${ARCHIVE}"
ARCHIVE_SHA256=a390c775c41d54454ca21c1e547855bf6c251732533ca387e8b890e538090525

HUB_REPO=jesdga/Qwen3.8-Flash-Next-Basalt
PACK_DEFAULT=Qwen3.8-FN-UD-IQ1_M.basalt
PACK_NEED_GB=140        # the pack is 67 GB; hf stages a copy before it lands
BASALT_PORT=8082
BASALT_DIR="$APPS/basalt"
BASALT_PACK_DIR="$AI_ROOT/basalt"
BASALT_CONFIG="$BASALT_DIR/basalt_config.json"

SHOW_ONLY=no
LIST_PACKS=no
NO_PACK=no
PACK="$PACK_DEFAULT"
while [[ $# -gt 0 ]]; do
    case "$1" in
        --show)       SHOW_ONLY=yes ;;
        --list-packs) LIST_PACKS=yes ;;
        --no-pack)    NO_PACK=yes ;;
        --pack)       PACK="${2:-}"
                      [[ -n "$PACK" ]] || die "--pack wants a name; see --list-packs."
                      shift ;;
        *)            die "Unknown argument: $1" ;;
    esac
    shift
done

packs_on_hub() {
    have hf || { warn "hf is not installed, so the hub cannot be listed."; return 1; }
    hf models ls "$HUB_REPO" 2>/dev/null \
        | awk '$1 ~ /^[0-9]+$/ && $NF ~ /\.basalt$/ { printf "%-34s %8.1f GiB\n", $NF, $1/1073741824 }' \
        | sort -k2 -n
}

# ---------------------------------------------------------------------------
# The floors. Printed in both modes, because --show is the command that asks
# "would this run on this box" - and the answer needs the four facts, not a
# guess from whether the directory exists.
section "State"

[[ -d "$BASALT_DIR" ]] && ok "Engine: $BASALT_DIR" || info "Engine: not installed"
[[ -x "$BASALT_DIR/.venv/bin/python" ]] && ok "venv: $BASALT_DIR/.venv" || info "venv: not created"
if [[ -f "$BASALT_CONFIG" ]]; then
    ok "Config: $BASALT_CONFIG, port $(jq -r '.server.port // 8080' "$BASALT_CONFIG" 2>/dev/null || echo unknown)"
else
    info "Config: not written"
fi
if [[ -d "$BASALT_PACK_DIR" ]]; then
    while IFS= read -r f; do
        ok "Pack: ${f##*/} ($(du -sm "$f" | cut -f1) MiB)"
    done < <(find "$BASALT_PACK_DIR" -maxdepth 1 -name '*.basalt' | sort)
else
    info "Pack: none - $BASALT_PACK_DIR does not exist"
fi

FATAL=no
if [[ "$(uname -m)" != x86_64 ]]; then
    err "Not x86-64: $(uname -m). The archives are x64."
    FATAL=yes
fi
if grep -qw avx2 /proc/cpuinfo; then
    ok "AVX2: the CPU expert kernels have their instruction set"
else
    err "No AVX2 on this CPU. The engine refuses at start, upstream's own floor."
    FATAL=yes
fi
if have nvidia-smi; then
    # No `head -n1` in these two: pipefail is on, and on a box with more than
    # one card the writer is killed by the reader's closed pipe, which reads
    # as a failed floor rather than as the first card's answer. A here-string
    # hands the whole output to `read`, which simply stops at the first line.
    read -r cap <<< "$(nvidia-smi --query-gpu=compute_cap --format=csv,noheader 2>/dev/null)" || true
    cap="${cap//[[:space:]]/}"
    if [[ "$cap" == 12.0 ]]; then
        ok "sm_120: compute capability $cap - the only architecture this engine builds for"
    else
        err "Compute capability ${cap:-none}, not 12.0. Blackwell only; the engine refuses."
        FATAL=yes
    fi
    read -r drv <<< "$(nvidia-smi --query-gpu=driver_version --format=csv,noheader 2>/dev/null)" || true
    drv="${drv//[[:space:]]/}"
    if [[ "${drv%%.*}" =~ ^[0-9]+$ ]] && [[ 10#"${drv%%.*}" -ge 580 ]]; then
        ok "Driver $drv: on the R580 branch the archives were built against"
    else
        warn "Driver ${drv:-none}: below the R580 branch the archives will not run. The"
        warn "failure there is not a refusal - an older 615 build made every reply loop"
        warn "endlessly, and 615.71.09 fixed it (upstream #514). Garbled output is the"
        warn "driver, not your config."
    fi
else
    err "No nvidia-smi: there is no NVIDIA card for this engine to run on."
    FATAL=yes
fi
libs="$(ldconfig -p 2>/dev/null)"
if [[ "$libs" == *libcudart.so.13* ]]; then
    ok "CUDA 13 runtime: libcudart.so.13 is on the loader path"
else
    warn "No libcudart.so.13 on the loader path. The archive holds no CUDA libraries, so"
    warn "the engine cannot start until the CUDA 13 runtime is installed beside it."
fi
ram_gb="$(awk '/^MemTotal:/ { printf "%d", $2/1048576 }' /proc/meminfo)"
ram_free_gb="$(awk '/^MemAvailable:/ { printf "%d", $2/1048576 }' /proc/meminfo)"
info "RAM: ${ram_gb} GB total, ${ram_free_gb} available. A pack is 67 GB on disk, and the"
info "experts the card does not hold go to page-locked RAM under it - a Strata pack"
info "already pins 25-62 GB of the same room, so the two engines are alternatives here."

if [[ "$LIST_PACKS" == yes ]]; then
    section "Packs on the hub"
    packs_on_hub || true
    exit 0
fi

if [[ "$SHOW_ONLY" == yes ]]; then
    info "Nothing changed. Run without --show to write it."
    exit 0
fi

[[ "$FATAL" == yes ]] && die "A floor this engine needs is not met. Fix it, then re-run."

# ---------------------------------------------------------------------------
section "The archive"

if [[ -x "$BASALT_DIR/bin/basalt" ]]; then
    ok "Already in place: $BASALT_DIR"
else
    mkdir -p "$APPS"
    tmp="$(mktemp -d "$APPS/.basaltstage.XXXXXX")"
    if ! curl -fsSL --retry 3 -o "$tmp/$ARCHIVE" "$ARCHIVE_URL"; then
        rm -rf "$tmp"
        die "Could not fetch $ARCHIVE_URL. The release may have moved; bump VERSION."
    fi

    # The digest is asked from GitHub when jq can read it, and the pinned one
    # is the fallback - so a run with no network still refuses a corrupt file
    # rather than installing it.
    want="$ARCHIVE_SHA256"
    if have jq; then
        api="$(curl -fsL -H 'Accept: application/vnd.github+json' \
                   "https://api.github.com/repos/jesdga95/basalt/releases/latest" 2>/dev/null \
                   | jq -r --arg n "$ARCHIVE" '.assets[]? | select(.name==$n) | .digest' \
                   || true)"
        api="${api#sha256:}"
        [[ -n "$api" ]] && want="$api"
    else
        warn "No jq, so the digest is checked against the pin above rather than GitHub's."
    fi
    got="$(sha256sum "$tmp/$ARCHIVE" | cut -d' ' -f1)"
    if [[ "$got" != "$want" ]]; then
        rm -rf "$tmp"
        die "Digest mismatch: got ${got:0:12}, wanted ${want:0:12}. Nothing was installed."
    fi
    ok "Digest verified: ${got:0:12}"

    # Extracted into its own fresh directory, and the tree moved rather than
    # copied, so bin/, serve/, data/, .venv and the config stay at one level -
    # which is where the binary's default --python and basalt-bench's default
    # data/bench expect them.
    mkdir -p "$tmp/tree"
    tar -xzf "$tmp/$ARCHIVE" -C "$tmp/tree"
    # The top directory is read back from the tree rather than from the
    # listing: the version is in the archive's own directory name, and a
    # listing piped into head would end on tar's SIGPIPE under pipefail.
    top="$(find "$tmp/tree" -mindepth 1 -maxdepth 1 -printf '%f\n')"
    if [[ ! -d "$tmp/tree/${top:-none}" ]]; then
        rm -rf "$tmp"
        die "The archive did not unpack to a single top directory. Nothing was installed."
    fi
    mv "$tmp/tree/$top" "$BASALT_DIR"
    rm -rf "$tmp"
    ok "Installed $BASALT_DIR (v$VERSION, $(du -sm "$BASALT_DIR" | cut -f1) MiB)"
fi

# ---------------------------------------------------------------------------
section "The venv"

# Upstream's own instruction, with the box's Python rather than a downloaded
# one: the requirements' version markers were written against the interpreter
# that is already here, and uv only makes the solve faster.
if [[ -x "$BASALT_DIR/.venv/bin/python" ]]; then
    ok "Already there: $BASALT_DIR/.venv"
else
    if ! python3 -m venv "$BASALT_DIR/.venv" 2>/dev/null; then
        warn "python3 -m venv failed - python3-venv is not installed. Install it and re-run;"
        warn "the engine's server half will not run without this venv."
    else
        ok "Created $BASALT_DIR/.venv on Python $(python3 -V | cut -d' ' -f2)"
        if have uv; then
            uv pip install --python "$BASALT_DIR/.venv/bin/python" -r "$BASALT_DIR/requirements.txt" \
                && ok "Requirements installed" \
                || warn "Requirements did not install. The server half will fail until they do."
        else
            "$BASALT_DIR/.venv/bin/pip" install -r "$BASALT_DIR/requirements.txt" \
                && ok "Requirements installed" \
                || warn "Requirements did not install. The server half will fail until they do."
        fi
    fi
fi

# ---------------------------------------------------------------------------
section "The pack"

mkdir -p "$BASALT_PACK_DIR"
pack_path=""

if [[ "$NO_PACK" == yes ]]; then
    info "Skipped, as asked. The engine is installed; a pack is what answers."
elif [[ -f "$BASALT_PACK_DIR/$PACK" ]]; then
    ok "Already there: $BASALT_PACK_DIR/$PACK"
    pack_path="$BASALT_PACK_DIR/$PACK"
else
    avail_gb="$(disk_avail_gb "$BASALT_PACK_DIR")"
    if [[ "${avail_gb:-0}" -lt "$PACK_NEED_GB" ]]; then
        warn "Only ${avail_gb:-0} GB free under $BASALT_PACK_DIR, and the pack is 67 GB with"
        warn "a staged copy beside it. Refusing to start a download that cannot finish."
    else
        info "Fetching $PACK from $HUB_REPO - 67 GB, the slowest step here by a wide margin."
        printf '%s\t%s\n' "$HUB_REPO::$PACK" "$PACK" | ledger_progress basalt "Pack progress"
        if hf download "$HUB_REPO" "$PACK" --local-dir "$BASALT_PACK_DIR"; then
            if [[ -f "$BASALT_PACK_DIR/$PACK" ]]; then
                pack_path="$BASALT_PACK_DIR/$PACK"
                ledger_mark basalt "$HUB_REPO::$PACK" ok "fetched to $BASALT_PACK_DIR"
                ok "Pack: $PACK ($(du -sm "$BASALT_PACK_DIR/$PACK" | cut -f1) MiB)"
            else
                ledger_mark basalt "$HUB_REPO::$PACK" failed "hf reported success, no file"
                warn "No $PACK under $BASALT_PACK_DIR despite hf answering success."
            fi
        else
            ledger_mark basalt "$HUB_REPO::$PACK" failed "hf download failed"
            warn "The pack did not download. The engine is still usable for probe and bench."
        fi
    fi
fi

# ---------------------------------------------------------------------------
section "The config"

_write_config() {
    local tmp="$1" model="${2:-}"
    printf '{\n  "version": 2,\n' > "$tmp"
    if [[ -n "$model" ]]; then
        # An absolute path: the docs say paths in the config are relative to
        # the config file, and a relative one would silently follow wherever
        # the config is copied.
        printf '  "models": [\n    { "model": "%s", "kv": "int8" }\n  ],\n' "$model" >> "$tmp"
    else
        printf '  "models": [],\n' >> "$tmp"
    fi
    # resident-experts is what keeps the experts the card does not hold in
    # page-locked RAM, falling back to a file mapping when RAM is short - the
    # setting that makes a 67 GB pack run on 16 GB of card at all.
    printf '  "engine": { "resident-experts": true },\n' >> "$tmp"
    printf '  "server": { "port": %s }\n}\n' "$BASALT_PORT" >> "$tmp"
}

tmp="$(mktemp)"
_write_config "$tmp" "$pack_path"
if [[ -f "$BASALT_CONFIG" ]]; then
    if cmp -s "$tmp" "$BASALT_CONFIG"; then
        ok "Already current: $BASALT_CONFIG"
    else
        warn "Left alone: $BASALT_CONFIG differs from what this phase would write."
        info "What it would have been:"
        sed 's/^/  /' "$tmp"
    fi
else
    cat "$tmp" > "$BASALT_CONFIG"
    ok "Wrote $BASALT_CONFIG - port $BASALT_PORT"
fi
rm -f "$tmp"
# Probed against the engine itself: an empty models list is refused at start,
# with `"models" must be a list of at least one {"model": FILE, ...}`, so a
# --no-pack run leaves a config that is correct in shape and inert in fact.
[[ -z "$pack_path" ]] && warn "No pack, so the config names no model - the engine refuses to start until one is added."
rm -f "$tmp"

# ---------------------------------------------------------------------------
section "Check"

# The binary answering is the interesting half: it proves the engine links
# against the CUDA runtime that is actually on this box, rather than against
# the one the archive was built on.
if [[ -x "$BASALT_DIR/bin/basalt" ]]; then
    "$BASALT_DIR/bin/basalt" --help >/dev/null 2>&1 \
        && ok "The engine runs on this box" \
        || warn "The engine did not answer --help. Read the floors above before anything else."
fi
[[ -x "$BASALT_DIR/.venv/bin/python" ]] \
    && "$BASALT_DIR/.venv/bin/python" -I -c 'import jinja2, yaml' 2>/dev/null \
        && ok "The server's dependencies are in the venv" \
        || warn "The venv cannot import jinja2 and yaml - the server half will not start."

section "Use"

cat <<EOF
  Start it, from anywhere:

      "$BASALT_DIR/bin/basalt" serve --config "$BASALT_CONFIG"

  It listens on 127.0.0.1:$BASALT_PORT and speaks the OpenAI and Anthropic
  APIs, so the client that talks to Strata talks to it unchanged. Opening that
  address is the engine's own page: the model loading behind it, tokens per
  second while a reply streams, and which experts ended up in VRAM, in RAM or
  on the SSD. /health and /metrics answer beside it.

  Why $BASALT_PORT: upstream's default is 8080, which is Strata's here, and
  8081 is llama.cpp's. One port is one server - the second to bind fails, and
  a failed bind reads as a dead service rather than as a collision.

  The card, and how it gets back. switch.sh and r1wc know this server now, so
  a start replaces the basalt pack already serving and leaves the others up:

      ./ops/switch.sh basalt Qwen3.8-FN-UD-IQ1_M.basalt
      r1wc start basalt                         # the same call, from the console
      r1wc stop basalt                          # this one down, the rest up

  What that does not buy you is the pair, and the reason is not the card. This
  engine's limit is RAM: the pack is 67 GB and the engine maps it, while a
  Strata pack pins 25-62 GB of system RAM beside it and this box has 89 GB. So
  the option that answers is a stop rather than a reserve - Strata's
  --vram-reserve-mib moves memory between the two halves of one card, and this
  pair is short of a different resource:

      ./ops/switch.sh basalt <pack> --stop-others    # the other three first
      ./ops/switch.sh basalt <pack> --pause-cluster  # the platform's ~15 GB

  idle-sleep is the one knob that does share a card honestly:

      "engine": { "resident-experts": true, "idle-sleep": 300 }
                                                # Linux only: after this many
                                                # seconds idle the card is
                                                # released and the engine wakes
                                                # in seconds when asked again

  The other two knobs worth knowing before a start fails: max-context (8192
  by default, and the KV cache grows with it) and vram-reserve-mib (700 by
  default, kept free on the main card for graphs and scratch - this engine's
  own default, not the kit's, and unrelated to Strata's reserve).

  Watching it:

      tail -f \$HOME/.cache/basalt/*/engine.log    # the engine's own lines
      "$BASALT_DIR/bin/basalt-probe"               # tune expert placement first
      "$BASALT_DIR/bin/basalt-bench"               # the pack's speed, in tiers

  A different tier, if 67 GB is the wrong trade:

      ./14-basalt.sh --list-packs                  # smallest first, with sizes
      ./14-basalt.sh --pack Qwen3.8-FN-UD-IQ4_XS.basalt

  The packs are one model family - Qwen3.8-Flash-Next. The engine also runs
  DeepSeek-V4.1-Flash, Qwen3.8-27B, Hy4-flash and Inkling 2 Mini, each from
  its own hub repo; those are a fetch of their own, not a switch.
EOF

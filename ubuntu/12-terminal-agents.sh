#!/usr/bin/env bash
# Phase 8.11 - terminal coding agents: opencode and OpenClaw.
#
#   ./12-terminal-agents.sh          install what is missing, wire both
#   ./12-terminal-agents.sh --show   report what is in place, change nothing
#
# Neither agent owns a model. `strata connect` points each at whichever pack is
# serving on 8080, with that pack's real context ceiling written into its
# config, so switching packs with `strata launch --preset` changes no
# configuration and both agents inherit the switch. They are front-ends
# beside Pi: opencode is the coding instrument, OpenClaw is the one that keeps
# sessions and memory across restarts.
#
# Three facts decide where they land, and all three come from npm:
#
#   1. The default global prefix is /usr/local, which is root-owned and which
#      this script does not sudo into. Both installs take --prefix ~/.local
#      instead - the directory the kit already keeps private CLIs in (strata,
#      hf, uv) and the one env.sh puts on PATH.
#
#   2. OpenClaw refuses to install against the distro's Node. Its preinstall
#      check wants Node 24.22.1+ or 26.12.1+ - below that, npm prints nothing
#      useful and "quietly installs an empty 0.0.1 placeholder", so the CLI
#      looks installed and answers nothing. The floor is therefore checked
#      before installing rather than discovered afterwards. Node 26 is
#      downloaded from nodejs.org, verified against the published SHASUMS256.txt,
#      unpacked to ~/.local/lib/node-v26 and linked at ~/.local/bin/node - the
#      directory PATH reads first. The distro package stays put; only this
#      user's shells change. That shadow is worth knowing because it is
#      PATH-order: a shell whose PATH lacks ~/.local/bin (a bare cron line, a
#      systemd unit with no Path= line) still sees Node 22, and an install run
#      from there is the placeholder again.
#
#   3. Both config files are written by `strata connect`, which carries its own
#      tested shape for each app, rather than hand-written JSON. The compaction
#      buffer and context ceiling it sets are measured against the serving pack,
#      and it keeps a backup of any file it replaces.
#
# What the apps print, and what to read into it:
#
#   - opencode downloads one plug-in from npm the first time it starts, so the
#     first run can take over a minute and needs internet once. In a script or
#     over ssh, run it as `opencode run "task" < /dev/null` - it waits for a
#     tty otherwise.
#   - OpenClaw with no log path tries to append a day-named file in whatever
#     directory it was called from and reports "records dropped". `logging.file`
#     is set here so that activity record survives. Its own note calls the
#     SQLite reclamation and 'semantic vector embeddings unavailable' lines
#     harmless.
#   - The embedded agent writes notes and memory into a workspace folder, so
#     one is created under ~/ai/agents and kept there: memory across sessions
#     depends on it existing and staying put.

source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
require_not_root
# No `set -e` here, and the reason is the shape of this script: every
# "is it already there" test is a bare `and` chain, and a failed one is the
# answer "not installed yet", not a failure. Failures are named where they
# matter - the fetch, the checksum, npm.

NODE_MIN=24.22.1                                  # OpenClaw's own preinstall floor
NODE_DIR="$HOME/.local/lib/node-v26"
NODE_TARBALL=node-v26.13.1-linux-x64.tar.gz
AGENT_WS="$HOME/ai/agents"
OC_WS="$AGENT_WS/openclaw"
OC_LOG="$HOME/.openclaw/logs/openclaw.log"

SHOW_ONLY=no
for arg in "$@"; do
    [[ "$arg" == "--show" ]] && SHOW_ONLY=yes
done

# ---------------------------------------------------------------------------
section "State"

node_ver="$(node --version 2>/dev/null | tr -d 'v' || true)"
node_ok=no
[[ -x "$NODE_DIR/bin/node" ]] && node_ok=yes
# sort -V answers the floor question that a string compare gets wrong: 24.9
# is newer than 24.10, and 22 is older than the floor in both directions.
if [[ -n "$node_ver" && "$node_ok" != yes ]] \
   && [[ "$(printf '%s\n%s\n' "$NODE_MIN" "$node_ver" | sort -V | head -n1)" == "$NODE_MIN" ]]; then
    node_ok=yes
fi

have opencode && oc_ver="$(opencode --version 2>/dev/null || true)"
have openclaw && cl_ver="$(openclaw --version 2>/dev/null | head -n1 || true)"

printf '  node      %s%s\n' "${node_ver:-none}" \
       "$([[ "$node_ok" == yes ]] && echo '  ok for OpenClaw' || echo '  below the OpenClaw floor')"
printf '  opencode  %s\n' "${oc_ver:-not installed}"
printf '  openclaw  %s\n' "${cl_ver:-not installed}"
for f in "$HOME/.config/opencode/opencode.json" "$HOME/.openclaw/openclaw.json"; do
    [[ -f "$f" ]] && printf '  config    %s\n' "$f" || printf '  config    %s not written yet\n' "$f"
done

if [[ "$SHOW_ONLY" == yes ]]; then
    info "Nothing changed. Run without --show to install what is missing."
    exit 0
fi

# ---------------------------------------------------------------------------
section "Node"

# Only fetched when the serving Node is below the floor: a machine that
# already runs Node 26 does not need a second one.
if [[ "$node_ok" == yes ]]; then
    ok "Node $node_ver clears the OpenClaw floor ($NODE_MIN)."
else
    info "Node $node_ver is below the OpenClaw floor. Installing Node 26 into ~/.local - the distro package is left alone."
    tmp="$(mktemp -d)"
    got_url=no
    curl -fsSL "https://nodejs.org/dist/v26.13.1/SHASUMS256.txt" -o "$tmp/SHASUMS256.txt" || got_url=yes
    curl -fsSL "https://nodejs.org/dist/v26.13.1/$NODE_TARBALL" -o "$tmp/$NODE_TARBALL" || got_url=yes
    if [[ "$got_url" == yes ]]; then
        rm -rf "$tmp"
        die "Could not fetch Node. OpenClaw will not install on Node $node_ver; see https://nodejs.org/en/download."
    fi
    ( cd "$tmp" && grep " $NODE_TARBALL\$" SHASUMS256.txt | sha256sum -c - ) \
        || { rm -rf "$tmp"; die "Checksum mismatch on $NODE_TARBALL - not unpacking it."; }
    mkdir -p "$NODE_DIR"
    mkdir -p "$tmp/extracted"
    tar -xzf "$tmp/$NODE_TARBALL" -C "$tmp/extracted"
    cp -a "$tmp/extracted/node-v26.13.1-linux-x64/"{bin,lib,include,share} "$NODE_DIR"/
    rm -rf "$tmp"
    ln -sf "$NODE_DIR/bin/node" "$HOME/.local/bin/node"
    ok "Node now $(node --version) first on PATH, from $NODE_DIR."
fi

# ---------------------------------------------------------------------------
section "The two agents"

# One npm prefix for both, and both are re-runnable: an installed CLI is left
# alone rather than reinstalled, which is what keeps a re-run from costing the
# 300 MB openclaw unpack again.
for pkg in "@opencode/cli" "openclaw"; do
    case "$pkg" in
        @opencode/cli) name=opencode ;;
        openclaw)      name=openclaw ;;
    esac
    if have "$name"; then
        ok "Already installed: $name"
        continue
    fi
    info "npm i -g --prefix ~/.local $pkg"
    npm i -g --prefix "$HOME/.local" "$pkg" >/dev/null 2>&1 \
        || warn "npm could not install $pkg - it stays uninstalled and the wiring below will have nothing to configure."
    have "$name" && ok "Installed $name ($($name --version 2>/dev/null | head -n1))." \
        || warn "$name is not on PATH; check the npm log at ~/.npm/_logs."
done

# ---------------------------------------------------------------------------
section "Wiring to the serving pack"

# strata connect is the only writer of these files: it knows both apps' shapes,
# measures the context ceiling against what is actually serving, and backs up
# whatever it replaces. --yes stands in for its confirm; nothing else here
# asks, which is what makes the whole script one command on a terminal it is
# not attached to.
for harness in opencode openclaw; do
    if ! have "$harness"; then
        warn "Skipping wiring for $harness - not installed."
        continue
    fi
    strata connect "$harness" --write --yes >/dev/null 2>&1 \
        && ok "Configured $harness against the pack serving on 8080." \
        || warn "strata connect could not configure $harness; run it in full to see why."
done

if [[ -d "$AGENT_WS" ]] || mkdir -p "$AGENT_WS" 2>/dev/null; then
    mkdir -p "$OC_WS" "$(dirname "$OC_LOG")"
    openclaw config set logging.file "$OC_LOG" >/dev/null 2>&1 \
        && ok "OpenClaw log records go to $OC_LOG." \
        || warn "Could not set the OpenClaw log path; expect 'records dropped' at every call."
    openclaw config set agents.defaults.workspace "$OC_WS" >/dev/null 2>&1 \
        && ok "OpenClaw workspace (its notes and memory) is $OC_WS." \
        || warn "Could not set the OpenClaw workspace; memory across sessions will not persist."
fi

# ---------------------------------------------------------------------------
section "Use"

cat <<EOF
  opencode run "your task" < /dev/null    one-shot, from a script or over ssh
  opencode                                the interactive TUI
  openclaw agent --local --agent main --session-id demo --thinking low -m "your task"
  openclaw chat                           the terminal UI

  Both follow whatever Strata is serving, so a pack switch is one command and
  no config edit:  strata launch --preset nvfp4-nvfp4
  The pack's own token limits are what the agents were given; if you switch to
  a pack with a different window, re-run this script (or just strata connect)
  so the two agree again.
  OpenClaw's daemon is yours to ask for, not this script's:  openclaw onboard --install-daemon
EOF

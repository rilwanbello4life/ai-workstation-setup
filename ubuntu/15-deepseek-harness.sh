#!/usr/bin/env bash
# Phase 8.15 - DeepSeek Harness: the dsh web UI, started at boot.
#
#   ./15-deepseek-harness.sh          install what is missing, enable the unit
#   ./15-deepseek-harness.sh --show   report what is in place, change nothing
#
# dsh is the third front-end beside opencode and OpenClaw (phase 8.11), and
# it is wired the same way: `strata connect deepseek-harness` points it at
# whichever pack is serving on 8080, so a pack switch changes no config here.
# What differs is the lifecycle. opencode and OpenClaw are invoked per task;
# dsh serves a browser UI on 3080, and a UI you have to remember to start is
# a UI you will not use. So this is the one harness that gets a unit.
#
# Three decisions worth writing down:
#
#   1. A USER unit, not a system one. dsh is a per-user tool: its sessions
#      live in ~/.dsh and its workspace under ~/Documents. The voice phase
#      (06) set the precedent for user units, and boot-time start without a
#      login needs lingering, which this machine already has
#      (loginctl show-user $USER --property=Linger). The script checks rather
#      than assumes: without lingering the unit installs but never boots.
#
#   2. Absolute paths for node and dsh, resolved at install time. The npm
#      bin is a symlink into a versioned package directory, and the node that
#      must run it is the kit's ~/.local Node, not the distro one - the same
#      PATH-order trap phase 8.11 documents for systemd units. ExecStart
#      therefore names the interpreter and the entry script directly, and the
#      unit carries a PATH anyway so anything dsh shells out to resolves the
#      same tools a terminal would.
#
#   3. 127.0.0.1 only. dsh rejects wildcard binds outright, and the UI needs
#      no LAN exposure - remote reach is Tailscale's job (phase 8.8). The
#      port is 3080 because that is where the harness was first run; it is
#      written into the unit, ports.md, and status.sh so the three agree.

source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
require_not_root

PKG="@deepseek-ai/dsh"
DSH_HOME="$HOME/Documents/deepseek-harness"
DSH_PORT=3080
UNIT="dsh-web.service"
UNIT_PATH="$HOME/.config/systemd/user/$UNIT"

SHOW_ONLY=no
for arg in "$@"; do
    [[ "$arg" == "--show" ]] && SHOW_ONLY=yes
done

# ---------------------------------------------------------------------------
section "State"

have dsh && dsh_ver="$(dsh --version 2>/dev/null | head -n1 || true)" \
          || dsh_ver=""
printf '  dsh        %s\n' "${dsh_ver:-not installed}"
printf '  node       %s\n' "$(node --version 2>/dev/null || echo none)"
linger="$(loginctl show-user "$USER" --property=Linger 2>/dev/null | cut -d= -f2)"
printf '  linger     %s\n' "${linger:-unknown}"
[[ -f "$UNIT_PATH" ]] && printf '  unit       %s\n' "$UNIT_PATH" \
                      || printf '  unit       not written yet\n'
if systemctl --user is-active --quiet "$UNIT" 2>/dev/null; then
    printf '  service    running on 127.0.0.1:%s\n' "$DSH_PORT"
else
    printf '  service    not running\n'
fi

if [[ "$SHOW_ONLY" == yes ]]; then
    info "Nothing changed. Run without --show to install what is missing."
    exit 0
fi

# ---------------------------------------------------------------------------
section "Install"

# Re-runnable like the rest of the kit: an installed CLI is left alone.
if have dsh; then
    ok "Already installed: dsh ($dsh_ver)."
else
    info "npm i -g --prefix ~/.local $PKG"
    npm i -g --prefix "$HOME/.local" "$PKG" >/dev/null 2>&1 \
        || die "npm could not install $PKG; check ~/.npm/_logs."
    have dsh || die "dsh is not on PATH after install; check the npm log at ~/.npm/_logs."
    ok "Installed dsh ($(dsh --version 2>/dev/null | head -n1))."
fi

# The workspace dsh keeps its default session in. dsh works without it, but
# creating it here means the first open of the UI is not a question.
mkdir -p "$DSH_HOME"
ok "Workspace home: $DSH_HOME"

# ---------------------------------------------------------------------------
section "Boot service"

# Resolve the real entry script behind the npm bin symlink, and the node that
# should run it - the kit's Node, which is what dsh was first run under.
dsh_entry="$(readlink -f "$(command -v dsh)")"
node_bin="$HOME/.local/lib/node-v26/bin/node"
[[ -x "$node_bin" ]] || node_bin="$(command -v node)"
[[ -x "$node_bin" && -f "$dsh_entry" ]] || die "Could not resolve node or the dsh entry script."

cat > "$UNIT_PATH" <<EOF
[Unit]
Description=DeepSeek Harness web UI (dsh)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=$DSH_HOME
Environment=PATH=$HOME/.local/bin:/usr/local/bin:/usr/bin:/bin
ExecStart=$node_bin $dsh_entry --profile web --host 127.0.0.1 --port $DSH_PORT --no-open
Restart=on-failure
RestartSec=10

[Install]
WantedBy=default.target
EOF
ok "Unit written: $UNIT_PATH"

if [[ "$linger" != yes ]]; then
    warn "Lingering is off, so user units will not start at boot."
    info "Enable it with: loginctl enable-linger $USER"
fi

systemctl --user daemon-reload
# Something may already hold 3080 - a hand-started dsh, for instance. Say so
# rather than letting the unit fail in a loop against a busy port.
if ss -tln "src 127.0.0.1:$DSH_PORT" 2>/dev/null | grep -q LISTEN \
   && ! systemctl --user is-active --quiet "$UNIT" 2>/dev/null; then
    warn "Port $DSH_PORT is already answering but not from this unit."
    info "Stop the hand-started dsh first, then: systemctl --user restart $UNIT"
else
    systemctl --user enable --now "$UNIT" \
        && ok "dsh-web enabled and running on 127.0.0.1:$DSH_PORT." \
        || warn "The unit did not come up: systemctl --user status $UNIT"
fi

# ---------------------------------------------------------------------------
section "Wiring to the serving pack"

# Same rule as phase 8.11: strata connect is the only writer of harness
# configs - it knows the shape, measures the context ceiling against the
# serving pack, and backs up what it replaces.
strata connect deepseek-harness --write --yes >/dev/null 2>&1 \
    && ok "Configured deepseek-harness against the pack serving on 8080." \
    || warn "strata connect could not configure deepseek-harness; run it in full to see why."

# ---------------------------------------------------------------------------
section "Use"

cat <<EOF
  http://127.0.0.1:$DSH_PORT            the browser UI (Tailscale for remote)
  systemctl --user status $UNIT         service state
  strata launch --preset <pack>         switch packs; dsh follows on restart

  The UI keeps its sessions under ~/.dsh and its workspace under
  $DSH_HOME. After a pack switch, restart the unit so
  dsh picks up the new context ceiling: systemctl --user restart $UNIT
EOF

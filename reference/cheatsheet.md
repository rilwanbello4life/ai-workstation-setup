# Cheat sheet — every path, every command

Copy-paste page. Absolute paths throughout, so every line here works from any
directory and in a shell that never read `~/.bashrc`.

Companions: [filesystem-map.md](filesystem-map.md) says *where* things live and
why; [ports.md](ports.md) says what listens where; [user-guide.md](user-guide.md)
explains the reasoning behind the commands below. This page is the one that
trades the "why" for something to type.

## The repository

```
/home/rilwan/Projects/ai-workstation-setup
```

Every script below sits under that root. `/home/rilwan/ai/docs` is a symlink to
`reference/` beside it, so the pages are readable from the AI drive as well.

The four variables that decide where anything lives are set in
`/home/rilwan/.config/ai-workstation/paths.sh` — that file is yours, it is
never regenerated — and read back by every script:

| Variable | Value on this box | Holds |
|---|---|---|
| `AI_HOME` | `/home/rilwan/ai` | the whole AI tree |
| `AI_ROOT` | `/home/rilwan/ai/models` | model weights, one directory per engine |
| `APPS` | `/home/rilwan/ai/apps` | application checkouts and their virtualenvs |
| `AI_OUTPUT` | `/home/rilwan/ai/output` | generated images and video |
| `HF_HOME` | `/home/rilwan/ai/cache` | Hugging Face cache (`hf` writes `hub/` under it) |
| `SRV_ROOT` | `/srv` | platform state: databases, secrets, backups, game worlds |

## The build scripts — run once each

| Absolute path | What it does |
|---|---|
| `/home/rilwan/Projects/ai-workstation-setup/ubuntu/setup-all.sh` | the whole Ubuntu sequence in order |
| `.../ubuntu/01-nvidia.sh` | NVIDIA driver, open kernel modules only |
| `.../ubuntu/02-tune-linux.sh` | memlock, swappiness, CPU governor, console mode |
| `.../ubuntu/03-python-cuda.sh` | Python toolchain, PyTorch sanity check on `sm_120` |
| `.../ubuntu/04-llamacpp.sh` | build llama.cpp against `sm_120` |
| `.../ubuntu/05-comfyui.sh` | ComfyUI checkout and its virtualenv |
| `.../ubuntu/06-voice.sh` | Whisper + Kokoro server, user unit `voice-server.service` — `server/01-server-base.sh` promotes it to a system unit |
| `.../ubuntu/07-strata.sh` | Strata and its packs — `--tier all`, `--catalogue`, `--status`, `--reconcile` |
| `.../ubuntu/08-remote-access.sh` | Tailscale, Open WebUI on phones |
| `.../ubuntu/09-gaming.sh` | Proton, GameMode, anti-cheat reality check |
| `.../ubuntu/10-models.sh` | everything that is not a Strata pack, from `models/manifest.tsv` |
| `.../ubuntu/11-shell-env.sh` | write `env.sh`, wire `~/.profile` and `~/.bashrc` |
| `.../ubuntu/12-terminal-agents.sh` | opencode and OpenClaw, plus Node in `~/.local` |
| `.../ubuntu/13-shell-completion.sh` | case-insensitive autocomplete for the kit's commands |
| `.../ubuntu/14-basalt.sh` | Basalt, its venv, and one `.basalt` pack — `--list-packs`, `--pack NAME`, `--no-pack` |

| Absolute path | What it does |
|---|---|
| `.../server/setup-all.sh` | the whole server sequence in order |
| `.../server/01-server-base.sh` | `/srv`, lingering, sleep suppression — **nothing else in the sequence works before this** |
| `.../server/02-k3s.sh` | k3s, and `~/.kube/config` |
| `.../server/03-platform.sh` | Postgres, LiteLLM, n8n, Open WebUI |
| `.../server/04-agents.sh` | the prompt store, the roles, the starter workflows |
| `.../server/05-game-servers.sh` | Minecraft, Valheim, anything matching the template |
| `.../server/06-friends.sh` | per-person LiteLLM keys, profiles, skills |
| `.../server/07-backup.sh` | `/srv/backups`, the nightly timer, offsite |
| `.../server/08-gitops.sh` | Argo CD, `/srv/gitops/source`, the render |
| `.../server/09-gpu-queue.sh` | the GPU queue, per-user profiles, batch jobs |
| `.../server/10-sandbox.sh` | build, enter or remove the code sandbox VM |

`.../` is `/home/rilwan/Projects/ai-workstation-setup/` above. Most of these take
`--show` (report, change nothing) and `--apply` (do it without asking).

## The ops scripts — run forever

```sh
R=/home/rilwan/Projects/ai-workstation-setup/ops      # short for the lines below

$R/up.sh                        # after every boot: verify, undo a leftover pause
$R/up.sh --model nvfp4-nvfp4    # and load that Strata preset
$R/switch.sh status             # what holds the GPU right now
$R/switch.sh none               # stop all four, free everything
$R/down.sh                      # snapshot Postgres, stop the cluster cleanly
$R/r1wc.sh --install            # once: puts 'r1wc' on PATH
$R/reorganise-home.sh           # move ~/apps into ~/ai/apps, rewrite the venvs
```

`switch.sh` in full:

```sh
$R/switch.sh strata   <preset>              # 8080, Strata's own packs
$R/switch.sh llamacpp <file.gguf>           # 8081, a GGUF
$R/switch.sh basalt   <file.basalt>         # 8082, a .basalt pack
$R/switch.sh comfyui                        # 8188, image and video
$R/switch.sh stop <strata|llamacpp|basalt|comfyui>
$R/switch.sh <target> --stop-others         # stop the other three first
$R/switch.sh <target> --pause-cluster       # free the platform's ~15 GB too
```

`switch.sh strata unsloth-ud-q4_k_xl` applies both flags itself — it is the
one pack that cannot fit while anything else is resident
(`ubuntu/common.sh: strata_pack_needs_machine`).

## Commands already on PATH

| Command | Absolute path |
|---|---|
| `ai-status` | `/usr/local/bin/ai-status` |
| `ai-pause` / `ai-resume` | `/usr/local/bin/ai-pause` `/usr/local/bin/ai-resume` |
| `ai-console-mode` | `/usr/local/bin/ai-console-mode` |
| `agent-roles` / `agent-runs` | `/usr/local/bin/agent-roles` `/usr/local/bin/agent-runs` |
| `platform-backup` / `platform-restore` | `/usr/local/bin/platform-backup` `/usr/local/bin/platform-restore` |
| `gitops` | `/usr/local/bin/gitops` |
| `gpu-probe` | `/usr/local/bin/gpu-probe` |
| `gaming-check` | `/usr/local/bin/gaming-check` |
| `k3s` `kubectl` `crictl` `ctr` `helm` | `/usr/local/bin/…` |
| `claude` | `/usr/local/bin/claude` → `/usr/local/lib/node_modules/@anthropic-ai/claude-code/bin/claude.exe` |
| `strata` `hf` `uv` `node` | `/home/rilwan/.local/bin/…` |
| `opencode` `openclaw` | `/home/rilwan/.local/bin/…` |
| `llama-server` `llama-cli` `llama-bench` `llama-quantize` | `/home/rilwan/.local/bin/…` |

`games`, `friends` and `queue` belong to phases 16, 17 and 21 and are **not on
this box** — run `/home/rilwan/Projects/ai-workstation-setup/status.sh` to see
which phases have been applied. `r1wc` is not installed either until you run
`ops/r1wc.sh --install`. **Basalt is never on PATH**: its binary is
`/home/rilwan/ai/apps/basalt/bin/basalt`, and `ops/switch.sh` is what starts it.

## The five model servers

| Server | Port | Start | Stop | Ask it what is loaded | Its models live in |
|---|---|---|---|---|---|
| **Strata** | 8080 | `$R/switch.sh strata nvfp4-nvfp4` | `strata launch --stop` | `strata launch --status` | `/home/rilwan/Documents/Strata`, symlinked at `/home/rilwan/ai/models/strata` |
| **llama.cpp** | 8081 | `$R/switch.sh llamacpp <file.gguf>` | `$R/switch.sh stop llamacpp` | `curl -s 127.0.0.1:8081/v1/models` | `/home/rilwan/ai/models/gguf` |
| **Basalt** | 8082 | `$R/switch.sh basalt <file.basalt>` | `$R/switch.sh stop basalt` | `curl -s 127.0.0.1:8082/v1/models` | `/home/rilwan/ai/models/basalt` |
| **ComfyUI** | 8188 | `$R/switch.sh comfyui` | `$R/switch.sh stop comfyui` | browser at `http://127.0.0.1:8188` | `/home/rilwan/ai/models/comfyui` |
| **Voice** | 8100 | `sudo systemctl start voice-server` | `sudo systemctl stop voice-server` | `curl -s 127.0.0.1:8100/v1/models` | `/home/rilwan/ai/models/voice` |

Basalt's stats page — the loading, the tok/s, where the experts ended up — is
`http://127.0.0.1:8082/` itself; `/health` and `/metrics` answer beside the API.

**Strata and Basalt cannot both be up.** Basalt's limit is RAM, not VRAM: a
67 GB pack mapped beside the 25–62 GB a Strata pack pins does not fit in 89 GB.
`--stop-others` is the answer; `--vram-reserve-mib` is the wrong knob for it.

**A Strata pack started through `switch.sh` or `up.sh` is not a child of the
terminal that started it.** Both run the launch inside a transient user unit
(`systemd-run --user --collect --slice=user.slice`), so closing the editor, the
terminal or the SSH session does not take the 70 GB engine with it. The cost is
one line in `systemctl --user list-units` per running pack, and it disappears
on its own the moment the engine stops answering:

```sh
systemctl --user list-units 'run-*'          # which pack is held, and by which unit
journalctl --user -u run-pNNN-iNNN.service   # that pack's own output
```

Voice is the opposite shape: it is a **system** unit, so it needs `sudo`, and it
survives logout on its own. If it loops with `status=203/EXEC`, its `ExecStart`
names paths a `reorganise-home.sh` moved — `./server/01-server-base.sh --apply`
rewrites the unit from the current paths.

## Coding platforms — connect, then run

Installed on this box:

| Platform | Where |
|---|---|
| Claude Code | `/usr/local/bin/claude` |
| opencode | `/home/rilwan/.local/bin/opencode` |
| OpenClaw | `/home/rilwan/.local/bin/openclaw` |
| Open WebUI | browser, `http://127.0.0.1:3000` — needs no connection setup, it goes through LiteLLM |

`strata connect` knows nine harnesses: `opencode`, `codex`, `claude-code`,
`cline`, `omp`, `pi`, `hermes`, `openclaw`, `deepseek-harness`. The six not
installed here still get a correct config file from `--write`; the app just has
to be there before it can run.

### Point them at Strata (8080)

```sh
strata connect                        # the app list and what each supports
strata connect claude-code            # print the settings, change nothing
strata connect claude-code --write    # write the file, backing up what it replaces
strata connect claude-code --check    # one prompt and one tool call through the server
strata connect opencode --write
strata connect openclaw --write
```

Files it writes: `~/.claude/settings.json`, `~/.config/opencode/opencode.json`,
`~/.openclaw/openclaw.json`. A replaced file is kept as `*.strata-bak-*`.
`--preset <name>` takes the address, key and model from a saved Strata preset
instead of the running one.

For Claude Code this is automated: `ops/switch.sh`, `ops/up.sh` and
`ai-resume` run it after a model comes up — through `ops/point-claude.sh`,
which verifies the result against the serving `/v1/models`, falls back to its
own merge for Basalt, and prints the `claude` line below ready to copy.
`./ops/point-claude.sh --check` reports drift without writing.

### Run them

```sh
claude -p "one task, then exit"
claude                                       # interactive
claude --dangerously-skip-permissions        # no confirmation for edits or commands
claude --allow-dangerously-skip-permissions  # the same switch, newer spelling
claude --permission-mode bypassPermissions   # the same thing, as a mode

opencode                                     # TUI
opencode --auto                              # auto-approve what is not explicitly denied
opencode run "task" < /dev/null              # scripts, cron, ssh — it waits for stdin otherwise

openclaw chat                                # terminal UI
openclaw agent --local --agent main --session-id demo --thinking low -m "task"
```

`--dangerously-skip-permissions` removes the gate that asks before every edit
and every shell command. Nothing about it is local-only: the model still runs
whatever it decides to run, on your own files. It is reasonable against a local
model because there is no Anthropic account and no telemetry in the loop, not
because the switch is safe.

OpenClaw has no blanket bypass flag. Its equivalent is the approval policy:

```sh
openclaw approvals pending                    # what is waiting
openclaw approvals resolve                    # answer one
openclaw approvals allowlist                  # per-agent standing grants
openclaw approvals set                        # replace the policy with a JSON file
```

### Point them at Basalt (8082)

Same command, three more flags — `--url`, `--model` and `--key` override
everything, so the harness file is written against Basalt instead of Strata:

```sh
strata connect claude-code --url http://127.0.0.1:8082 --model basalt --key basalt-local --write
strata connect opencode    --url http://127.0.0.1:8082 --model basalt --key basalt-local --write
strata connect openclaw    --url http://127.0.0.1:8082 --model basalt --key basalt-local --write
```

Then the run commands above are unchanged — the address lives in the config
file, not in the command.

Four things that differ from the Strata half:

- **The model name has to match what the server reports.** With one model
  configured Basalt accepts any name at all, but as soon as you configure an
  alias, that is the name. Give it one, in `/home/rilwan/ai/apps/basalt/basalt_config.json`:

  ```json
  { "version": 2,
    "models": [ { "model": "/home/rilwan/ai/models/basalt/Qwen3.8-FN-UD-IQ1_M.basalt",
                  "alias": "basalt", "kv": "int8" } ],
    "engine": { "resident-experts": true },
    "server": { "port": 8082 } }
  ```

  Then `--model basalt` everywhere, and switching packs means editing that file,
  not re-writing every harness config. Check what it answers with
  `curl -s 127.0.0.1:8082/v1/models`.
- **The key is a formality.** Basalt requires no key by default, so
  `--key basalt-local` is what the harness sends and the server ignores. If you
  start it with `--api-key` (or `--api-key-file`), pass the same value to
  `strata connect` — otherwise the harness's requests are refused.
- **opencode keeps the provider label `strata`.** The `baseURL` is Basalt's;
  only the key in `providers` is named after the engine that wrote it. Rename
  the key in the JSON if the label matters to you.
- **Basalt is not in the LiteLLM gateway.** Nothing in `server/` names 8082, so
  Open WebUI's dropdown, n8n and the agent roles do not reach it. Point things
  at `http://127.0.0.1:8082/v1` directly, or add it to LiteLLM's `model_list`
  if you want the quota accounting.

For a tool `strata connect` does not know, the same two variables are enough —
Basalt speaks both APIs:

```sh
export ANTHROPIC_BASE_URL=http://127.0.0.1:8082      # no /v1: the app adds /v1/messages
export ANTHROPIC_MODEL=basalt
# OpenAI-compatible clients: base URL http://127.0.0.1:8082/v1
```

## What is actually running

```sh
ai-status
/home/rilwan/Projects/ai-workstation-setup/status.sh        # every phase, audited
/home/rilwan/Projects/ai-workstation-setup/ops/switch.sh status
/home/rilwan/Projects/ai-workstation-setup/ops/r1wc.sh status
/home/rilwan/Projects/ai-workstation-setup/ops/r1wc.sh models   # every model on every server

ss -tlnp | grep -E '127.0.0.1:(8080|8081|8082|8188|8100)'
pgrep -af 'llama-server|ComfyUI|serve.server|basalt'
du -sh /home/rilwan/ai/* /srv/*
df -h /home /srv
```

`pgrep` on `basalt` alone matches more than the server — the installing phase and
a download that names a pack. The binary's path is the pattern that is not
ambiguous: `/home/rilwan/ai/apps/basalt/bin/basalt`.

## Downloads — where they land and how to list them

```sh
cd /home/rilwan/Projects/ai-workstation-setup/ubuntu
./10-models.sh --status                 # the manifest models
./07-strata.sh --tier all --status      # the Strata packs
./07-strata.sh --tier all --reconcile   # adopt packs Strata already has
./14-basalt.sh --list-packs             # the .basalt packs on the hub, smallest first
./14-basalt.sh --pack NAME              # fetch that pack instead of the default
```

Every confirmed download is recorded in `/home/rilwan/ai/models/.downloads.tsv`
— that file, not the filesystem, is what a later run consults. `hf`
(`/home/rilwan/.local/bin/hf`) writes its cache under `HF_HOME`,
`/home/rilwan/ai/cache/hub`. A Basalt download stages in a fresh
`/home/rilwan/ai/apps/.basaltstage.*` directory and is moved into place only
after its digest matches.

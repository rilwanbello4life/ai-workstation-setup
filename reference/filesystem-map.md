# Filesystem map — where everything ends up

Absolute paths for everything the kit installs on the Ubuntu side, so you can find a model, a log, a secret or a launcher without reading a script to work out where it went.

The commands themselves — and the recipes that point the coding agents at whichever engine is serving — are in [cheatsheet.md](cheatsheet.md).

Paths are shown for the user `rilwan`. Three variables decide them, all set in [`../ubuntu/common.sh`](../ubuntu/common.sh) and all overridable by exporting them before you run anything:

| Variable | Before reorganising | After `ops/reorganise-home.sh` | Holds |
|---|---|---|---|
| `AI_HOME` | `/home/rilwan/ai` | `/home/rilwan/ai` | Everything AI, the one directory to move or back up |
| `AI_ROOT` | `/home/rilwan/ai` | `/home/rilwan/ai/models` | Model weights |
| `APPS` | `/home/rilwan/apps` | `/home/rilwan/ai/apps` | Application checkouts and their virtualenvs |
| `AI_OUTPUT` | `$AI_ROOT/comfyui/output` | `/home/rilwan/ai/output` | Generated images and video |
| `HF_HOME` | `$AI_ROOT/hf-cache` | `/home/rilwan/ai/cache` | Hugging Face cache |
| `SRV_ROOT` | `/srv` | `/srv` | Platform state: databases, secrets, backups, game worlds |

The kit reads `/home/rilwan/.config/ai-workstation/paths.sh` before applying any of these defaults, and `ops/reorganise-home.sh` is what writes it. Until it has run, the defaults in the first column apply and nothing has moved. That file is yours to edit; `env.sh` beside it is generated and is not.

The repository itself lives at `/home/rilwan/Projects/ai-workstation-setup`.

The split is deliberate. `AI_ROOT` is large and re-downloadable, so it is never backed up. `SRV_ROOT` is small and irreplaceable, so all of it is. `APPS` is rebuildable from Git.

## Models — the terabyte

```
/home/rilwan/ai/
├── strata/                                    Strata model packs       see caveat below
├── gguf/
│   ├── Qwen2.5-14B-Instruct-Q4_K_M.gguf       llama.cpp default        ~9 GB
│   └── one of the unlocked four, optional     fetched by name only, 13–61 GB
├── comfyui/
│   ├── models/
│   │   ├── diffusion_models/
│   │   │   ├── z_image_turbo_bf16.safetensors         image            ~16 GB
│   │   │   └── wan2.2_ti2v_5B_fp16.safetensors        video            ~10 GB
│   │   ├── text_encoders/
│   │   │   ├── qwen_3_4b.safetensors
│   │   │   └── umt5_xxl_fp8_e4m3fn_scaled.safetensors
│   │   └── vae/
│   │       ├── ae.safetensors
│   │       └── wan2.2_vae.safetensors
│   └── output/                                generated images and video
├── basalt/
│   └── Qwen3.8-FN-UD-IQ1_M.basalt             Basalt default pack      67 GB
├── voice/
│   ├── kokoro/                                speech synthesis         ~0.4 GB
│   └── whisper/                               faster-whisper CT2       ~1.5 GB
└── hf-cache/
    └── hub/                                   Hugging Face cache; HF_HOME points here
```

Everything except `strata/` is placed by [`../models/manifest.tsv`](../models/manifest.tsv) through `ubuntu/10-models.sh`. What each entry is and why it was chosen: [`../models/MANIFEST.md`](../models/MANIFEST.md).

**Strata does not store its packs under `AI_ROOT`.** This was an open question in earlier versions of this document and is now settled: on this machine the library is `/home/rilwan/.local/share/strata`, holding **568 GB**, while the `/home/rilwan/ai/strata` the kit creates sits empty beside it. `status.sh` used to measure the empty one and so reported almost nothing; it now resolves the real store and says which path it measured.

Strata chooses that location itself and remembers it in `/home/rilwan/.config/strata/settings.json` under `data_dir`. The documented default on Linux is `$XDG_DATA_HOME/strata`, which is where the engine components and the install also live.

Find the library, and what is in it:

```sh
strata models list
python3 -c 'import json,os;print(json.load(open(os.path.expanduser("~/.config/strata/settings.json"))).get("data_dir"))'
du -sh ~/.local/share/strata
```

To move it, use Strata rather than `mv` — the settings file has to follow the data:

```sh
strata launch --data-dir /home/rilwan/ai/models/strata --move-data
```

`ops/reorganise-home.sh` does **not** move it. It points `ai/models/strata` at wherever the library actually is with a symlink, so the packs show up where this map says models live without the setting and the data being able to disagree. `--undo` removes the symlink and never the data behind it.

## What has been downloaded

Every confirmed download is recorded in `$AI_ROOT/.downloads.tsv` — `/home/rilwan/ai/.downloads.tsv` before reorganising, `/home/rilwan/ai/models/.downloads.tsv` after. That file, not the filesystem, is what later runs consult; see [the download ledger](../models/MANIFEST.md#the-download-ledger).

```sh
cd ~/Projects/ai-workstation-setup/ubuntu
./10-models.sh --status                 # the manifest models
./07-strata.sh --tier all --status      # the Strata packs
./07-strata.sh --tier all --reconcile   # adopt packs Strata already has
```

Strata packs are reconciled from `strata models list`, because there is no directory the ledger could check.

## Applications

```
/home/rilwan/ai/apps/   (was /home/rilwan/apps)
├── llama.cpp/
│   └── build/bin/
│       ├── llama-server                       the OpenAI-compatible server on 8081
│       ├── llama-cli
│       ├── llama-bench
│       └── llama-quantize
├── ComfyUI/
│   ├── .venv/                                 its own Python environment
│   └── custom_nodes/                          ComfyUI Manager and anything you add
├── voice/
│   ├── .venv/
│   ├── server.py                              copied from the kit, not symlinked
│   └── requirements.txt
├── basalt/
│   ├── bin/basalt                             the engine; its server listens on 8082
│   ├── serve/                                 the Python server the wrapper starts
│   ├── .venv/                                 its own Python environment
│   ├── basalt_config.json                     which pack, which port
│   └── docs/                                  upstream's own documentation
├── open-webui/
├── start-llama-server.sh                      serve a GGUF from ai/gguf
├── start-comfyui.sh
└── start-voice.sh
```

The launchers run in the foreground, so `Ctrl+C` stops them. `voice/server.py` is a **copy** — editing the kit does not change the installed server until you re-run `ubuntu/06-voice.sh`.

### Three things here do not survive being moved

Everything under `ai/models` is just data and can be relocated freely. The application directory is not, and all three cases fail in ways that do not mention the move:

| What | How it breaks | Fix |
|---|---|---|
| `ComfyUI/.venv`, `voice/.venv`, `basalt/.venv` | `bad interpreter: No such file or directory` — a venv writes its absolute path into `pyvenv.cfg`, the activate scripts and every shebang in `bin/` | `ops/reorganise-home.sh` rewrites and then verifies them; a venv that fails is reported for rebuild |
| `llama.cpp/build` | `The current CMakeCache.txt directory ... is different than the directory ... where CMakeCache.txt was created` | Not repairable and not worth repairing — the tree is discarded and rebuilt. `04-llamacpp.sh` now detects a stale cache and clears it itself |
| `~/.local/bin/llama-server` | A dangling absolute symlink | Repointed during the migration |

The binaries themselves contain no absolute paths; it is only CMake's *configuration* that is tied to a location. That distinction is why the build tree can be thrown away without losing anything but compile time.

## Platform state — the part worth backing up

```
/srv/
├── platform/
│   ├── postgres/                              the database: agent runs, prompts, n8n history
│   ├── n8n/
│   ├── litellm/
│   ├── openwebui/
│   ├── gpu-queue/
│   │   └── outputs/                           batch job results
│   ├── n8n-workflows/                         starter workflows exported by 04-agents.sh
│   └── secrets/                               mode 600, generated once, never regenerated
│       ├── postgres-password
│       ├── n8n-db-password
│       ├── n8n-encryption-key
│       ├── litellm-master-key
│       ├── litellm-salt-key
│       ├── openwebui-secret-key
│       ├── minecraft-rcon-password
│       ├── valheim-password
│       ├── argocd-admin-password
│       ├── searxng-secret                     SearXNG will not start without one
│       ├── sandbox-api-key                    what n8n sends to the code sandbox
│       ├── sandbox-registration-token
│       └── sandbox-runner-api-key
├── games/                                     game-server worlds
├── backups/
│   ├── postgres/                              pg-<timestamp>.sql.zst
│   ├── workflows/                             workflows-<timestamp>.json
│   └── manifests/
├── gitops/                                    phase 20 working tree
│   ├── source/                                Helm charts you edit
│   └── rendered/                              what Argo CD actually applies
└── gitops.git                                 the bare repo the cluster reads over git://
```

`/srv` is created and chowned to you by `server/01-server-base.sh --apply`. **Nothing else in the server sequence works until that has run** — see [troubleshooting.md](troubleshooting.md).

Secrets are generated once and persisted, so re-running the platform scripts does not invalidate existing credentials. Losing `/srv/platform/secrets` means losing access to the database.

## Commands on PATH

All in `/usr/local/bin/`, installed by the phase in brackets:

| Command | Phase | Does |
|---|---|---|
| `ai-status` | 12 | memory, VRAM, services and cluster at a glance |
| `ai-pause` / `ai-resume` | 12 | free or restore the platform's ~15 GB |
| `ai-console-mode` | 8.2 | drop the desktop to reclaim 1–1.5 GB of VRAM |
| `agent-roles` | 15 | inspect, diff and promote agent prompts |
| `agent-runs` | 15 | live view and pass rates per role |
| `games` | 16 | start, stop and check game servers |
| `friends` | 17 | per-person keys and quotas |
| `platform-backup` / `platform-restore` | 18 | run a backup now, or restore one |
| `gitops` | 20 | render, commit and sync |
| `queue` | 21 | submit and watch GPU batch jobs |
| `gpu-probe` | 21 | the host JSON endpoint on 8101 |
| `gaming-check` | 19 | Proton and anti-cheat readiness |

**Basalt is not on PATH at all.** Its binary is `/home/rilwan/ai/apps/basalt/bin/basalt`,
and `ops/switch.sh` is what starts and stops it — the wrapper, the Python server
it starts and the engine that server spawns all carry that path in their
command line, which is why it, and not the word `basalt`, is the pattern that
identifies it. Its per-model cache and `engine.log` live under
`/home/rilwan/.cache/basalt/<16 hex>`, one directory per configured model.

`strata`, `hf` and `uv` install to `/home/rilwan/.local/bin`. That directory is put on `PATH` by `/home/rilwan/.config/ai-workstation/env.sh`, the single generated file that both `~/.profile` and `~/.bashrc` source — see [the user guide](user-guide.md#make-the-helpers-reachable-from-anywhere). `ubuntu/10-models.sh` also adds it explicitly, because a script run by path is a non-interactive shell and reads neither file. `k3s`, `kubectl`, `crictl` and `ctr` are in `/usr/local/bin`, installed by the k3s installer.

The terminal coding agents (phase 8.11) also live under `~/.local`, because npm's default global prefix `/usr/local` is root-owned and this kit does not sudo:

| Path | What |
|---|---|
| `~/.local/bin/opencode`, `~/.local/bin/openclaw` | symlinks into `~/.local/lib/node_modules/`, written by `npm i -g --prefix ~/.local` |
| `~/.local/lib/node_modules/@opencode/cli`, `~/.local/lib/node_modules/openclaw` | 1.1 GB and 689 MB of CLI and dependencies |
| `~/.local/lib/node-v26/bin/node`, linked at `~/.local/bin/node` | **a PATH shadow, not a replacement.** Node 26.13.1, required by OpenClaw (floor 24.22.1+). `/usr/bin/node` stays at 22. Any shell whose `PATH` lacks `~/.local/bin` — a bare cron line, a systemd unit with no `Path=` — still sees 22, and OpenClaw installed from there is the empty `0.0.1` placeholder it warns about |
| `~/.config/opencode/opencode.json`, `~/.openclaw/openclaw.json` | both written by `strata connect`, which backs up whatever it replaces (`*.strata-bak-*`) |
| `~/ai/agents/openclaw` | OpenClaw's workspace — its notes and memory. Deleting it loses memory across sessions; moving it does the same, silently |
| `~/.openclaw/logs/openclaw.log` | set as `logging.file`; unset, OpenClaw tries a day-named file in the current directory and reports `records dropped` at every call |

| Script | Does |
|---|---|
| `ops/up.sh` | after a boot: wait for k3s, undo a leftover pause, report what is not running |
| `ops/switch.sh` | swap the one heavy workload the 16 GB card can hold |
| `ops/down.sh` | snapshot Postgres and stop the cluster cleanly before a shutdown |
| `ops/r1wc.sh` | the console: every service in one menu, with its own documentation |
| `server/10-sandbox.sh` | build, inspect, enter or remove the code sandbox VM |

The code sandbox is the one component that lives outside both the host and the cluster. The guest is multipass's, under `/var/snap/multipass/common/data/`, and inside it the service is `/home/ubuntu/sandbox` — a `compose.yaml` and a `.env` at mode 600. Nothing in there is worth backing up: the credentials are regenerable and the guest is disposable by design. `server/k8s/14-sandbox-bridge.yaml` is generated, holds that VM's address, and is gitignored for being true of exactly one machine.

## systemd units

System-wide, in `/etc/systemd/system/`:

| Unit | Phase | Purpose |
|---|---|---|
| `k3s.service` | 13 | the cluster |
| `ai-model-bridge.service` | 13 | per-service socat from a `/run/ai-model-bridge` socket to loopback; port list in `/etc/ai-model-bridge/services` |
| `platform-forward.service` | 14 | forwards 4000, 4100, 5678, 3000 and 8090 to `127.0.0.1` |
| `cpu-performance.service` | 8.2 | pins the governor across reboots |
| `gpu-probe.service` | 21 | the GPU JSON endpoint |
| `platform-backup.service` / `.timer` | 18 | nightly backups |
| `gitops-git-daemon.service` | 20 | serves `/srv/gitops.git` read-only to the cluster |
| `gitops-watch.service` / `.path` | 20 | re-renders when the source tree changes |
| `voice-server.service` | 8.6, promoted by 13 | Whisper and Kokoro on 8100 |

`voice-server` is installed as a user unit at 8.6 and `server/01-server-base.sh`
rewrites it as the system unit above, because a user unit stops at logout and a
voice server should not. The old file is renamed
`voice-server.service.replaced-by-system-unit` rather than deleted, and the
system unit is root-owned — a move that changed its paths leaves the system copy
naming paths that are no longer there, and `Restart=on-failure` then loops
`status=203/EXEC` forever. `./server/01-server-base.sh --apply` is what rewrites
it; `ops/reorganise-home.sh` can only see the user copy and says so.

What is **not** a unit is the model servers. Strata, llama.cpp, Basalt and
ComfyUI are started by hand, and the one exception is deliberate: a pack started
through `ops/switch.sh` or `ops/up.sh` runs inside a transient user unit
(`run-pNNN-iNNN.service` under `user.slice`) that exists only to keep the engine
off the terminal's own scope. It is never enabled, it is gone when the engine
stops answering, and it is the reason closing the editor no longer takes a
70 GB pack with it. A pack started by typing `strata launch` in an editor's
terminal still belongs to that editor's scope — see
[troubleshooting.md](troubleshooting.md).

User units need `systemctl --user`, and only run while you are logged in unless
lingering is enabled.

## Configuration and cluster data

| Path | What |
|---|---|
| `/home/rilwan/.kube/config` | kubectl credentials, copied from the root-only k3s file |
| `/home/rilwan/.config/ai-workstation/env.sh` | **generated.** The one place `AI_ROOT`, `HF_HOME`, `SRV_ROOT`, `PLATFORM_DIR`, `BACKUP_DIR`, `KUBECONFIG` and `~/.local/bin` on `PATH` are defined |
| `/home/rilwan/.profile` | sources `env.sh` — login shells and `ssh` |
| `/home/rilwan/.bashrc` | sources `env.sh` — terminals opened on the desktop |
| `/home/rilwan/.profile.bak-*` | the pre-migration copy, if the old inline exports were there |
| `/var/lib/ai-pause/*.replicas` | replica counts recorded by `ai-pause`. **Survives a reboot**, which is why `ops/up.sh` checks for workloads stuck at zero |
| `/etc/rancher/k3s/k3s.yaml` | the original k3s kubeconfig, root-only |
| `/var/lib/rancher/k3s/` | k3s state, container images and the local-path provisioner |
| `/var/lib/rancher/k3s/storage/` | PersistentVolume data for anything not pinned to `/srv` |
| `/etc/systemd/system/k3s.service.env` | k3s environment overrides |
| `/etc/apt/sources.list.d/` | the NVIDIA CUDA and container-toolkit repositories |

`/var/lib/rancher` belongs to root and k3s creates what it needs — you should never have to make a directory in there by hand.

## Finding things

```sh
ai-status                                   # the fast answer for "is it running"
./status.sh                                 # the full phase-by-phase report

du -sh /home/rilwan/ai/*                    # where the disk actually went
du -sh /srv/*
df -h /home /srv

systemctl list-units 'ai-*' 'platform-*' 'gitops-*' 'k3s*'
sudo systemctl status voice-server            # a system unit once 13 promoted it
systemctl --user list-units 'run-*'           # a Strata pack, and the unit holding it

ss -tlnp | grep 127.0.0.1                   # what is listening, and what owns it
kubectl -n platform get pods,pvc,svc
```

The port each service answers on is in [ports.md](ports.md); the disk budget and why the reserve exists is in [partition-layout.md](partition-layout.md).

# Services and ports

The AI stack's port map applies on both systems. Windows and Ubuntu each run their own copy and are never booted at once, so there is nothing to deconflict. The **server platform ports exist only on Ubuntu** — nothing from phases 12–21 is duplicated on the Windows side.

Everything binds to loopback only. None of these services has authentication, so none of them should ever be exposed to the network. For occasional remote access, an SSH tunnel is enough:

```bash
ssh -L 8188:localhost:8188 user@workstation
```

For routine access from a phone or laptop, see [remote-access.md](remote-access.md) — Tailscale plus `tailscale serve` publishes these as private HTTPS URLs without rebinding anything or opening a port.

| Service | Port | API | Compatible with |
|---|---|---|---|
| **Strata** | 8080 | `http://127.0.0.1:8080/v1` | OpenAI + Anthropic |
| **llama.cpp server** | 8081 | `http://127.0.0.1:8081/v1` | OpenAI |
| **Basalt** (optional) | 8082 | `http://127.0.0.1:8082/v1` | OpenAI + Anthropic |
| **LM Studio** | 1234 | `http://127.0.0.1:1234/v1` | OpenAI |
| **Voice server** | 8100 | `http://127.0.0.1:8100/v1` | OpenAI audio endpoints |
| **ComfyUI** | 8188 | web UI + `/prompt` | its own JSON graph API |
| **Open WebUI** (optional) | 3000 | web UI | front-end for the others |
| **DeepSeek Harness** (dsh) | 3080 | web UI | front-end for the others; user unit `dsh-web.service` |
| **Ollama** (if installed) | 11434 | `http://127.0.0.1:11434/v1` | OpenAI |

Open WebUI defaults to **8080**, which collides with Strata, so always start it with `--port 3000`. Basalt defaults to **8080** for the same reason — it is a second engine over the same card — so [`../ubuntu/14-basalt.sh`](../ubuntu/14-basalt.sh) writes **8082** into its config instead of leaving the collision to be discovered as a service that will not bind.

### Server platform — Ubuntu only

| Service | Port | API | Notes |
|---|---|---|---|
| **GPU queue** | 4100 | `http://127.0.0.1:4100/v1` | OpenAI-compatible; the front door for shared access |
| **LiteLLM gateway** | 4000 | `http://127.0.0.1:4000/v1` | OpenAI-compatible; needs a key |
| **n8n** | 5678 | web UI + `/api/v1` | Workflow editor and REST API |
| **Argo CD** | 8090 | web UI + API | GitOps; loopback only |
| **GPU probe** | 8101 | `http://127.0.0.1:8101/gpu` | Host process, not a pod; read-only JSON |
| **git daemon** | 9418 | `git://` | Host process; serves `/srv/gitops.git` read-only to the cluster |
| **Postgres** | 5432 | — | ClusterIP only; not forwarded to loopback |
| **Code sandbox** | 8080 | `http://sandbox.platform.svc.cluster.local:8080` | Inside the `n8n-sandbox` VM, not a pod |
| **SearXNG** | 8080 | `http://searxng.platform.svc.cluster.local:8080` | Web search for the n8n Assistant; cluster-internal |

Three things claim 8080 and none of them collide, because only one is on the host. Strata binds 8080 on the workstation itself; the sandbox binds 8080 inside its VM; SearXNG binds 8080 inside a pod. Each has its own address, and a port is only contended when two processes want the same one on the same interface.

Neither the sandbox nor SearXNG is forwarded to `127.0.0.1`, and that is deliberate rather than an oversight. Only n8n calls either of them, and a loopback forward would put an unauthenticated code-execution API and an open search proxy next to Strata's port — both are things that get found and used by whatever else is on the machine.

These run as pods, except the GPU probe and the git daemon, which are host systemd units that the cluster reaches through the unix-socket host bridge, and the sandbox, which is a VM reached by an explicit EndpointSlice. `platform-forward.service` port-forwards 4000, 4100, 5678, 3000 and 8090 to `127.0.0.1`, which is what keeps them compatible with the `tailscale serve` map below. Postgres is deliberately not forwarded — reach it with `kubectl -n platform exec -it deploy/postgres -- psql`.

**Ports 4000 and 4100 are the ones that change the security model.** Everything else on this page is unauthenticated and therefore loopback-only forever. LiteLLM has real keys with budgets and rate limits; the queue forwards those same keys to it rather than replacing them, so both are safe to share. See [sharing-with-friends.md](sharing-with-friends.md).

**4100 and 4000 do the same job differently.** Both speak the OpenAI API and both accept the same keys. The difference is what happens when the GPU is busy: LiteLLM returns `429` once `max_parallel_requests` is reached, while the queue holds the request and admits it when there is room. Send shared traffic to 4100 and keep 4000 for your own local tools, where a refusal is easier to notice than a wait. See [gpu-queue.md](gpu-queue.md).

### Reserved, not yet built

| Service | Port | Phase |
|---|---|---|
| **MCP gateway** | 4200 | 22 — Gmail, Drive and Calendar as agent tools |
| **Dictation router** | 4300 | 23 — speech in, dispatched action out |
| **Dashboard** | 4400 | 25 — Grafana over the whole platform |

Nothing listens on these yet. They are written down so that a later phase does not pick one by accident, and because the 4xxx block keeps platform services together. [roadmap.md](roadmap.md) specifies all three.

### Game servers — Ubuntu only, Tailscale-reachable

| Service | Port | Protocol |
|---|---|---|
| Minecraft | 25565 | TCP |
| Minecraft RCON | 25575 | TCP, ClusterIP only |
| Valheim | 2456–2457 | UDP |
| Monopoly (web) | 8123 | TCP, HTTP |

The Minecraft and Valheim servers use `LoadBalancer` services, so k3s binds them on the host rather than on loopback. Monopoly is not a pod: `monopoly.service` is a systemd user unit running `save.py` in `~/Projects/monopoly-ng`, which binds every interface and starts at boot through lingering. The firewall from `01-server-base.sh` denies inbound on everything except `tailscale0`, so in practice all of these are reachable by your tailnet and not from the internet.

### Internal names

Pods address the host-run model servers by DNS rather than by IP:

```
http://strata.platform.svc.cluster.local:8080/v1
http://llamacpp.platform.svc.cluster.local:8081/v1
http://voice.platform.svc.cluster.local:8100/v1
http://gpu-probe.platform.svc.cluster.local:8101/gpu
http://comfyui.platform.svc.cluster.local:8188
http://litellm.platform.svc.cluster.local:4000/v1
http://gpu-queue.platform.svc.cluster.local:4100/v1
http://postgres.platform.svc.cluster.local:5432
git://gitops.platform.svc.cluster.local:9418/gitops.git
```

Everything above that points at a host process — the model servers, the probe, ComfyUI and the git daemon — is an ordinary selector Service backed by a `socat` pod in the `host-model-proxy` DaemonSet, which dials a unix socket under `/run/ai-model-bridge`; `ai-model-bridge.service` on the host forwards each socket to `127.0.0.1`. No IP address is involved in the path, and the port list lives in `/etc/ai-model-bridge/services`. Strata itself never leaves `127.0.0.1`. The mechanism, and the address-based design it replaced, are explained in [kubernetes.md](kubernetes.md).

`gpu-queue` and `litellm` are ordinary Services with pod selectors, because both actually run in the cluster.

## Pointing clients at them

### Pi

`~/.pi/agent/models.json`:

```json
{
  "providers": {
    "strata": {
      "type": "openai",
      "baseUrl": "http://127.0.0.1:8080/v1",
      "apiKey": "local",
      "models": [{ "id": "strata", "name": "Strata (whichever pack is loaded)" }]
    },
    "llamacpp": {
      "type": "openai",
      "baseUrl": "http://127.0.0.1:8081/v1",
      "apiKey": "local",
      "models": [{ "id": "local", "name": "llama.cpp GGUF" }]
    }
  }
}
```

Switch between them mid-session with `/model`.

The `strata` provider points at whichever pack is currently serving — Strata runs one at a time on port 8080. Change which one with `strata launch --preset <name>`; the Pi config does not need editing.

### Any OpenAI client

```python
from openai import OpenAI
client = OpenAI(base_url="http://127.0.0.1:8080/v1", api_key="local")
```

### LM Studio Bionic

Add a custom OpenAI-compatible endpoint in settings pointing at `http://127.0.0.1:8080/v1`. You can then switch between a fast VRAM-resident small model and the 125B MoE inside one conversation.

## What can run at the same time

16 GB of VRAM does not stretch far, but it is no longer one workload's to keep. Strata starts with `--vram-reserve-mib 0` (`ubuntu/common.sh`, `STRATA_ENGINE_ARGS`), so a pack claims all 16 GB and whatever else is up gets what is left over — the card decides, not a reservation, and a workload that does not fit fails in its loader rather than being declined first.

| Combination | Works? |
|---|---|
| Strata + voice server (Whisper on CPU) | yes |
| Strata + Kokoro speech | yes, Kokoro is CPU-only |
| Strata + the server platform | yes, up to the IQ2_XS pack |
| Strata + a small GGUF on llama.cpp | yes — the GGUF has to fit what the pack left unclaimed, and at the shipped reserve of none that is the card's own leftover, not a promised room |
| Strata + the 9 GB `checker` GGUF | **no on this card.** A 9 GB GGUF and its KV leave less than Strata's own floor, so no reserve value makes the pair fit; it is a 32 GB card's pair |
| Strata + ComfyUI image generation | only if its working set fits what the pack left unclaimed — at the shipped reserve of none it does not; raise `--vram-reserve-mib` on that Strata start, or stop the language models first |
| ComfyUI + voice server | yes, if Whisper is on CPU |
| Strata + a game server | yes for one light server, at ~4 GB |
| Strata + gaming | no, and RAM is the limit before VRAM is |

Strata pins 25–40 GB of system RAM depending on the pack. Expect the desktop to be sluggish for 1–3 minutes while it loads.

Two answers on two ports are a thing you can ask for now, and that is what lets a task be handed between models rather than carried between them by hand: 8080 and 8081 are both OpenAI-compatible, so LiteLLM, n8n and Open WebUI can be pointed at either while both are up. What decides is arithmetic, not policy — `--vram-reserve-mib` says how much of the card Strata never claims, and everything else has to live in that. `--kv-resident 32768` is what makes the room affordable at all: a 131072-token session costs about 1.9 GB of VRAM with the whole KV pool on the card against roughly 0.75 GB streamed, and a bigger resident KV window buys back expert slots rather than conversation memory.

The reserve is a per-start choice for exactly that reason — `STRATA_VRAM_RESERVE_MIB=6144` in front of a `switch.sh strata` start hands back 6 GiB instead of the none this kit asks for by default, and what Strata gives up in exchange is its hot-expert cache, so its tokens come slower afterwards. Pay the room when a second workload is genuinely up, not on every start.

Some pairs are not this card's, at any reserve. The `checker` the agent layer wants is a 9 GB `Qwen2.5-14B-Instruct-Q4_K_M` parked beside a pack ([agent-orchestration.md](agent-orchestration.md) prices that trade at Strata running on roughly 5 GB of hot-expert room instead of 14). With the GGUF and its KV resident, what is left of 16.3 GB is under what Strata needs before a single expert is placed — its slotted base, prompt buffers and a streamed session come to about 7 GB on the engine's own fit math (`vram_fit.py` inside the Strata bundle, worked through in the comment above `STRATA_ENGINE_ARGS` in `ubuntu/common.sh`). So on this box a checker is a smaller GGUF in the room you left, or the 14B run while no pack is resident, or pointing the alias at the worker and accepting errors that correlate. That pair belongs to the 32 GB card it was written for.

Before anything heavy:

```sh
ai-status      # what is holding memory and VRAM right now
ai-pause       # free the platform's ~15 GB
```

`ops/switch.sh` already does the careful half of that: a target stops the workload of the same kind and leaves the others up, so nothing else has to be stopped just to make room. `--stop-others` is for the card that really is full, and `switch.sh status` is the one command that says what is left on it before you find out by failing. The launcher scripts still run in the foreground, so Ctrl+C is enough.

None of this happens at boot. llama.cpp and ComfyUI have no unit for the same reason a boot cannot choose which model answers; a Strata pack only comes up when `ops/up.sh --model` names one. Two live endpoints at once are both OpenAI-compatible, which is what lets a task be handed between them instead of around them.

On Ubuntu, `ai-console-mode off` buys back the 1–1.5 GB of VRAM the desktop holds. Every service above is a loopback listener rather than a desktop app, so they keep running and stay reachable over SSH from another machine.

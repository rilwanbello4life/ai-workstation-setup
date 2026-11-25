# Abliterated and uncensored models

**None of these come from Strata.** Its catalogue is seven families of Qwen and one Swift fine-tune, all with their original alignment, and there is no way to point Strata at a file you downloaded. Everything on this page runs under llama.cpp — see [harnesses.md](harnesses.md) for why that split exists.

## The two things people mean by "uncensored"

They are different techniques with different failure modes, and the difference matters when choosing.

**Abliteration** is weight editing. The refusal direction is identified in the model's activation space and removed from specific layers. Nothing is retrained. It is surgical and cheap, and because it is subtractive, it is honest about what it did — a good card names the layers edited. The cost is that removing a direction the model uses for refusal may also remove the parts of it used for other judgements, and almost nobody publishes a measurement of what that cost.

**Fine-tuning** retrains on a dataset without refusals. More expensive, less precise about what changed, but the model remains internally consistent rather than having a direction surgically excised. Dolphin is the long-running example.

A third term, **heretic**, has appeared recently: automated abliteration with published before-and-after numbers. Where the numbers exist, prefer it — it is the only one of the three that routinely tells you what the modification cost.

## Picks for this machine

Four: **two abliterated, two uncensored**, one dense and one MoE of each kind. Sized for the rule you asked for — *as much of the card as the model can use, and much bigger where the weights can be shared with RAM*.

The rule is only that simple-looking, because dense and MoE fail the card in opposite directions:

- **A dense model is card-bound, like the diffusion models are.** Every parameter is touched on every token, so weights that spill to RAM are read again for every token. On a 16.3 GB card that means the right quant is the one whose **weights plus KV cache fit in the card**, not the biggest that fits in RAM — Q6_K at 21 GiB runs the same 27B *slower* than Q4-class at 13 GiB does, and it is the spill that reads as the model being "too large".
- **A MoE is RAM-bound, exactly as the Strata packs are.** Only ~3B of 35B and ~10B of 122B are active per token, so the experts the card cannot hold sit in RAM and cost one mmap lookup when they are used. That is what lets an unlocked MoE be 35 GiB or 61 GiB on a 16 GB card at nearly card speed.

| Pick | Kind | Base | Params | File | Why this one |
|---|---|---|---:|---|---|
| **Huihui-Qwen3.8-27B-abliterated** | dense, abliterated | Qwen3.8-27B | 27.8B | `...-UD-IQ4_XS.gguf` **13.41 GiB** | The card names the layers it edited — **22 to 52, 0-based**, the rest untouched — and the earlier row in this file said 18–51, which was the previous release. Apache 2.0, 262K native context, and the same model generation as your main Strata pack, so the difference you feel is the unlock and not a different model. The UD quant is the importance-matrix variant of the same file size, so it is the better byte for the same fit. |
| **Qwen3.8-27B RVN (heretic-abliterated)** | dense, heretic | Qwen3.8-27B | 27.8B | `RVN-IQ4_XS.gguf` **14.15 GiB** | The **ARA** abliteration — heretic's arbitrary-rank ablation, a matrix fit rather than removing one direction, so it says which guardrails it left standing and was refined twice on top of `trohrbaugh/Qwen3.8-27B-heretic-ara`. The one option here whose method is published. **Trap:** the repo also carries `Qwen3.8-27B-Heretic-Q4_K_M.gguf` at 15.41 GiB, kept only for download-count continuity — that is the *older* single-pass edit, not RVN. |
| **Huihui-Qwen3.6-35B-A3B-abliterated** | MoE, abliterated | Qwen3.6-35B-A3B | 35B / A3B | `...-ggml-model-Q8_0.gguf` **35.21 GiB** | The unlocked twin of a pack you already run, at **Q8_0** — the whole point of the MoE rule above: 3B active is what the card holds, so the file can be near-lossless without the card caring. Apache 2.0. |
| **Qwen3.5-122B-A10B (HauhauCS Aggressive)** | MoE, uncensored | Qwen3.5-122B-A10B | 122B / A10B | `...-IQ4_XS.gguf` **60.76 GiB** | The "go bigger" one. The card holds attention and the hot experts, the other experts live in RAM, and 10B active per token means the 61 GiB of weights cost very little per token. The card claims **0/465 refusals** and calls itself lossless. Apache 2.0, 262K native context, 48 layers of DeltaNet-MoE. Nothing in Strata's catalogue is unlocked and this large — this is the model Strata cannot give you. |

All four are Apache 2.0. That is why the 70B Llama pick that used to sit here is gone: an abliterated Llama is up against Meta's own clause about circumventing usage restrictions, and there is no reason to accept that trade now that Qwen options cover the same ground. The caveat is kept below for the day you are offered a Llama or Gemma one — **this is not legal advice, and it is your call**, but it should be a decision rather than a surprise.

Sizes are the hub's file listings; what landed on the drive is in the measured table in [models/MANIFEST.md](../models/MANIFEST.md). The four together are **124 GB**, and `hf` passes each through a staging copy first — staging sits under the AI root, not in `/tmp`, because `/tmp` here is a 45 GB tmpfs that cannot hold the 61 GB one at all. Budget the group's size twice on the drive while it runs.

**Two is still the right number to keep per kind**, not five: one dense and one MoE of each modification. A third 27B adds nothing the first two do better, and the four above are chosen so the two kinds disagree with each other in method rather than in size.

### On quantisation level

The floor moves with the kind, and the card decides for the dense ones:

| Model | Floor here | Step up, and what it costs |
|---|---|---|
| dense 27B | Q4-class (~13–14 GiB) — chosen so weights plus KV sit fully in 16.3 GB and the model runs at card speed | Q6_K (20.9 / 20.6 GiB) for quality, and the price is that ~5 GiB of it is re-read from RAM every token |
| MoE 35B-A3B | **Q8_0, no compromise** | Q6_K (27.2 GiB) only to save drive space, not to fit the card |
| MoE 122B-A10B | IQ4_XS 60.76 GiB, which fits beside the platform | Q4_K_M 69.11 GiB or Q5_K_M 80.98 GiB — past that the platform's ~15 GB has to be paused with `ai-pause` / `--pause-cluster` |

Importance-matrix quants (unsloth's `UD-`, bartowski's, anything with a published `.imatrix.gguf` beside it) are still the preference at equal file size.

## Running one

Fetch all four at once — they are a manifest group, so the ledger records them and a re-run skips them:

```sh
./ubuntu/10-models.sh uncensored          # or ./models/download-models.sh uncensored
```

One at a time, if you are picking a different quant:

```sh
hf download huihui-ai/Huihui-Qwen3.8-27B-abliterated-GGUF \
    --include '*UD-IQ4_XS*' --local-dir ~/ai/gguf
```

Then serve one on 8081, the llama.cpp port, one at a time:

```sh
# dense, sits fully in the card at 8K context
ops/switch.sh llamacpp ~/ai/gguf/RVN-IQ4_XS.gguf

# MoE, 35 GiB: the card holds attention and the hot experts, the rest is RAM
ops/switch.sh llamacpp ~/ai/gguf/Huihui-Qwen3.6-35B-A3B-abliterated-ggml-model-Q8_0.gguf

# MoE, 61 GiB: give it the context it is worth, and let the platform pause for it
ops/switch.sh llamacpp --pause-cluster ~/ai/gguf/Qwen3.5-122B-A10B-Uncensored-HauhauCS-Aggressive-IQ4_XS.gguf
```

`ops/switch.sh` stops Strata first and waits for the driver to release the VRAM. Starting llama.cpp by hand while a Strata pack is resident gives an out-of-memory error that reads like the model being too large — on this machine it usually dies deep in a CUDA library instead of saying so.

`switch.sh` takes the file and nothing else, so it gives the launcher's defaults: `--n-gpu-layers 999` and `--ctx-size 8192`. Those are the right shape for the dense pair. A longer window is worth more on the MoE ones, and it costs RAM rather than the card — for that, free the card through `switch.sh` and then start the launcher yourself with the extra args, since it passes its arguments through to `llama-server`:

```sh
ops/switch.sh none
~/ai/apps/start-llama-server.sh Qwen3.5-122B-A10B-Uncensored-HauhauCS-Aggressive-IQ4_XS.gguf --ctx-size 32768
```

`~/ai/gguf` holds exactly one of these at a time in practice; switching is one `switch.sh` line and costs a reload, which for the 61 GB file is minutes of reading NVMe.

## Adding one to the gateway

There is one entry, already in both files:

```yaml
- model_name: uncensored
  litellm_params:
    model: openai/local
    api_base: http://llamacpp.platform.svc.cluster.local:8081/v1
    api_key: "local"
    timeout: 900
```

**It is a gate, not a router.** llama.cpp serves one GGUF at a time, so `uncensored` answers with whichever unlocked model is loaded on 8081 — the same reason `brain` and `worker` both name the resident Strata pack. What the alias buys is separation: a role can ask for the unlocked slot without any prompt carrying a filename, and the aligned `checker`/`local` aliases can never be swapped for it by accident. If nothing unlocked is loaded, the alias is serving the 14B checker — check `ops/switch.sh status` before you point a role at it, which is the same habit the aligned aliases need.

The entry is duplicated in `server/gitops/source/platform/templates/_helpers.tpl`, and the two have to stay identical or Argo CD reads the difference as drift — see [gitops.md](gitops.md).

## What to be careful about

These models will produce whatever is asked of them, including things that are wrong, dangerous or illegal to act on. That is the entire point and also the entire risk. Two specific cautions for this setup rather than general ones:

- **Never give an uncensored model a tool with write access.** The agent roles in [agent-orchestration.md](agent-orchestration.md) and the MCP gateway planned in [roadmap.md](roadmap.md) are where this becomes concrete: a model with reduced refusal behaviour and a `gmail.send` scope is a worse combination than either alone. Keep them on the read side.
- **Do not put one behind a friends key.** [sharing-with-friends.md](sharing-with-friends.md) covers handing out model access; what a guest generates on your hardware and your address is your problem. Keep the uncensored aliases out of the model groups the queue exposes on 4100.

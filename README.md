# Qwen3-Coder-Next-FP8 on Google Colab G4 (100% GPU VRAM)

> [!IMPORTANT]
> **For educational purposes only.**
>
> This project shows how to run an open-weight coding model on a rented Colab GPU and point an
> agentic coding harness at it. It is a learning exercise and an experiment.
>
> - **It is not a replacement for the Gemini API or Google Antigravity**, or for any other hosted, supported model service.
> - **It is not production infrastructure.** It comes with no uptime, no support, no SLA and no guarantee of output
>   quality.
> - **Check the terms yourself before using it:** the Google Colab terms of service for your plan, and the licence and terms
>   of every model and tool it uses. You are responsible for how you use it.
> - **Send it only public or throwaway code.** Your prompts and code are processed on a remote VM.
> - **It costs compute units while running.** Always run `./stop.sh` when you are done.

## Credit and source

This project is **adapted from [`alesha-pro/tools` → `colab-g4-glm53`](https://github.com/alesha-pro/tools/tree/main/colab-g4-glm53)**
by **Alexey Fateev** ([@alesha-pro](https://github.com/alesha-pro)), MIT licence, upstream commit
[`f097202`](https://github.com/alesha-pro/tools/tree/f097202af13ba588b4b2decc556a39de8e8e8dd0/colab-g4-glm53).
The Colab provisioning, SSH tunnel and stop flow come from that work. This variant swaps the model and server:

- **Model:** the **official, unmodified** [`Qwen/Qwen3-Coder-Next-FP8`](https://huggingface.co/Qwen/Qwen3-Coder-Next-FP8) (Apache-2.0),
  pinned revision `da6e2ed27304`. It is not an abliterated or "uncensored" variant, and it fits entirely in GPU VRAM, with no RAM or SSD offload.
- **Server:** [vLLM](https://github.com/vllm-project/vllm) `0.34.0` (Apache-2.0), with OpenAI- and Anthropic-compatible endpoints.
- **Added:** an idle auto-stop watchdog on the VM.

Both the upstream and this project's copyright notices are in [`LICENSE`](LICENSE) (MIT).

## Prerequisites

- A Google Colab plan with compute units (G4 is about 10 CU/hr).
- [`google-colab-cli`](https://github.com/googlecolab/google-colab-cli) (Apache-2.0), installed and signed in, e.g.
  `uv tool install google-colab-cli`, and available at `~/.local/bin/colab`, or set `COLAB_BIN`.
- Local: `bash`, `ssh`, `ssh-keygen`, `curl`, `python3`.

---

One-command launcher to run **official `Qwen/Qwen3-Coder-Next-FP8`** (80B total / 3B active, Apache-2.0) **completely inside GPU VRAM** on Google Colab's **G4** (`NVIDIA RTX PRO 6000 Blackwell`, 96 GB VRAM), using pinned **vLLM `v0.34.0`** (Apache-2.0) with native OpenAI (`/v1`) and Anthropic (`/v1/messages`) endpoints and `--tool-call-parser qwen3_coder`, tunneled to `http://127.0.0.1:18100`.

Adapted from [`alesha-pro/tools/colab-g4-glm53`](https://github.com/alesha-pro/tools/tree/main/colab-g4-glm53) (MIT, upstream commit `f097202af13ba588b4b2decc556a39de8e8e8dd0`).

---

## Why Colab G4 (96 GB) Instead of A100-80GB or H100-80GB

| Item | Size / Value | Notes |
|---|---:|---|
| **Weights** (`Qwen/Qwen3-Coder-Next-FP8`, rev `da6e2ed27304`) | **74.86 GiB** (`80.38 GB`) | 40 safetensors shards, official Qwen FP8 |
| **KV cache @ 131,072 ctx** (12 full-attn layers, `k_heads=2`, `head_dim=256`, BF16) | **3.00 GiB** | `24 KiB/token × 131,072` (36 of 48 layers are fixed-state Gated DeltaNet) |
| **KV cache @ 262,144 ctx** (native 256K max) | **6.00 GiB** | `24 KiB/token × 262,144` |
| **DeltaNet states + CUDA graphs + activations** | **~5.0 GiB** | Runtime overhead (`--gpu-memory-utilization 0.94`) |
| **Total VRAM needed @ 131K / 262K** | **~82.9 GiB / ~85.9 GiB** | **Does NOT fit in 80 GB A100/H100** (~79.2 GiB usable) |
| **Colab G4 usable VRAM (RTX PRO 6000 Blackwell)** | **95.6 GiB** | **~12.7 GiB headroom** @ 131K; **~9.7 GiB** @ 262K |

**Cost comparison:** Colab G4 is **~10.05 CU/hr** (vs. Colab H100-80GB at **~18.05 CU/hr**), so G4 is both the **only** single Colab GPU that fits the official FP8 weights + 131K–256K KV cache completely in VRAM **and** ~44% cheaper per hour than H100.

---

## Server & Compatibility

- **Inference server:** `vllm==0.34.0` (Apache-2.0).
- **Anthropic endpoint:** Native `vllm` `/v1/messages` support (no LiteLLM proxy required).
- **Tool calling:** `--enable-auto-tool-choice --tool-call-parser qwen3_coder`.
- **Idle auto-stop:** `/content/idle_watchdog.py` checks vLLM `/metrics` every 60s and stops `vllm` + powers off the VM after `--idle-minutes 30` (default) of zero running requests or token activity. Always still run `./stop.sh` when done to verify Colab billing stops.

---

## Quick Start

```bash
chmod +x start.sh stop.sh tunnel.sh

# Default: 131K context, 30m idle auto-stop, localhost:18100
./start.sh

# 262K context + background tunnel + 20m idle auto-stop
./start.sh --ctx 262144 --idle-minutes 20 --bg
```

### Connect Claude Code

```bash
ANTHROPIC_BASE_URL="http://127.0.0.1:18100" \
ANTHROPIC_AUTH_TOKEN="sk-local" \
ANTHROPIC_MODEL="Qwen/Qwen3-Coder-Next-FP8" \
CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1 \
claude
```

### Stop & End Billing

```bash
./stop.sh
```

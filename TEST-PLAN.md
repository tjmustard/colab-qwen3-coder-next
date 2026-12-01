# Test Plan: Qwen3-Coder-Next-FP8 on Colab G4 (manual test run)

**Hard time cap:** **45 minutes** (~7.5 CU at 10.05 CU/hr). Always run `./stop.sh` at the end and verify `colab usage` returns to `0.00/hr`.  
**Privacy limit:** Only use a **throwaway public-safe repo** — never point this at private repos or credentials.

---

## Test Session Configuration (a separate, isolated Claude Code session)

Point a separate, isolated Claude Code session (its own CLAUDE_CONFIG_DIR, no real credentials) at the local SSH tunnel using these exact values:

| Setting | Value |
|---|---|
| **Tunnel Port** | `18100` (localhost only: `127.0.0.1:18100`) |
| **`ANTHROPIC_BASE_URL`** | `http://127.0.0.1:18100` *(no `/v1` suffix; Claude Code appends `/v1/messages`)* |
| **`ANTHROPIC_AUTH_TOKEN`** | `sk-local` *(any non-empty string)* |
| **`ANTHROPIC_MODEL`** | `Qwen/Qwen3-Coder-Next-FP8` |
| **`CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC`** | `1` |
| **OpenAI Base URL (if needed)** | `http://127.0.0.1:18100/v1` |

```bash
export ANTHROPIC_BASE_URL="http://127.0.0.1:18100"
export ANTHROPIC_AUTH_TOKEN="sk-local"
export ANTHROPIC_MODEL="Qwen/Qwen3-Coder-Next-FP8"
export CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1
```

---

## Step 1: Launch & Record Cold Start

From this repository folder:

```bash
chmod +x start.sh stop.sh tunnel.sh
time ./start.sh --ctx 131072 --idle-minutes 30 --bg
```

**Record:**
- Cold-start wall time (from `./start.sh` start until `200 OK` summary prints)
- `nvidia-smi` memory used printed at step 4 (verify `<= 90 GiB` / 100% in VRAM)

---

## Step 2: Smoke Test (`/v1/models` + `/v1/messages` with `tool_use`)

```bash
# 1. Check /v1/models
curl -fsS http://127.0.0.1:18100/v1/models | python3 -m json.tool

# 2. Send an Anthropic /v1/messages request with a tool definition
curl -fsS http://127.0.0.1:18100/v1/messages \
  -H "Content-Type: application/json" \
  -H "x-api-key: sk-local" \
  -H "anthropic-version: 2023-06-01" \
  -d '{
    "model": "Qwen/Qwen3-Coder-Next-FP8",
    "max_tokens": 512,
    "tools": [{
      "name": "get_weather",
      "description": "Get current weather for a city",
      "input_schema": {
        "type": "object",
        "properties": {"city": {"type": "string"}},
        "required": ["city"]
      }
    }],
    "messages": [{"role": "user", "content": "What is the weather in Seattle?"}]
  }' | python3 -m json.tool
```

**Verify:**
- Response contains `"stop_reason": "tool_use"` and a well-formed `"type": "tool_use"` content block with `"name": "get_weather"` and `"input": {"city": "Seattle"}`.

---

## Step 3: Tiny Claude Code Task (Throwaway Public-Safe Repo)

Create a throwaway directory `/tmp/qwen-smoke-repo` with `git init`:

```bash
mkdir -p /tmp/qwen-smoke-repo && cd /tmp/qwen-smoke-repo && git init
```

Run Claude Code against the Colab G4 endpoint:

```bash
ANTHROPIC_BASE_URL="http://127.0.0.1:18100" \
ANTHROPIC_AUTH_TOKEN="sk-local" \
ANTHROPIC_MODEL="Qwen/Qwen3-Coder-Next-FP8" \
CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1 \
claude -p "Create math_utils.py with an is_prime(n: int) -> bool function and test_math_utils.py with pytest tests covering edge cases (0, 1, 2, negative, primes, composites). Run pytest and report the result."
```

**Record:**
1. **tok/s** (from vLLM `/content/vllm.log` or `curl -s http://127.0.0.1:18100/metrics | grep generation_tokens_total`)
2. **Time to first token (TTFT)**
3. **Tool-call success rate** (did Claude Code's Write/Edit/Bash tool calls parse cleanly on the first try?)
4. **Did `pytest` pass on the first pass?**
5. **Cold-start minutes** and **Compute Units (CU) used** (from `./stop.sh` output)

---

## Step 4: Stop & Verify Billing Stopped

```bash
cd /path/to/colab-qwen3-coder-next
./stop.sh
```

Record the outputs of Steps 1–4 for your notes.

#!/usr/bin/env bash
# One-command launcher: provisions Google Colab G4 (RTX PRO 6000 Blackwell 96 GB),
# installs pinned vLLM (v0.34.0, Apache-2.0), downloads official Qwen/Qwen3-Coder-Next-FP8
# (pinned revision da6e2ed27304dd39abadd9c82ef50e8de67bdd4c, Apache-2.0),
# starts vLLM 100% in GPU VRAM with native OpenAI (/v1) + Anthropic (/v1/messages)
# and --tool-call-parser qwen3_coder on remote :8090, starts an idle auto-stop watchdog,
# and opens an SSH port-forward tunnel to http://127.0.0.1:<PORT>.
#
# Adapted from alesha-pro/tools/colab-g4-glm53 (MIT, commit f097202af13ba588b4b2decc556a39de8e8e8dd0).
#
# Usage:
#   ./start.sh [--ctx 131072|262144] [--idle-minutes 30] [--port 18100] [--session qwen3coder] [--bg] [--no-wait]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COLAB_BIN="${COLAB_BIN:-$HOME/.local/bin/colab}"
KEY="${COLAB_SSH_KEY:-$HOME/.ssh/id_ed25519_colab}"

HF_REPO="Qwen/Qwen3-Coder-Next-FP8"
HF_REV="da6e2ed27304dd39abadd9c82ef50e8de67bdd4c"
VLLM_VERSION="0.34.0"
MODEL_DIR="Qwen3-Coder-Next-FP8"
MODEL_NAME="Qwen/Qwen3-Coder-Next-FP8"

CTX="131072"
IDLE_MINUTES="30"
LOCAL_PORT="18100"
SESSION="qwen3coder"
TUNNEL_MODE="fg"
WAIT_FOR_GPU="1"

while [ $# -gt 0 ]; do
  case "$1" in
    --ctx)
      [ $# -ge 2 ] || { echo "Missing value for --ctx" >&2; exit 1; }
      CTX="$2"; shift 2
      ;;
    --idle-minutes)
      [ $# -ge 2 ] || { echo "Missing value for --idle-minutes" >&2; exit 1; }
      IDLE_MINUTES="$2"; shift 2
      ;;
    --port)
      [ $# -ge 2 ] || { echo "Missing value for --port" >&2; exit 1; }
      LOCAL_PORT="$2"; shift 2
      ;;
    --session|-s)
      [ $# -ge 2 ] || { echo "Missing value for $1" >&2; exit 1; }
      SESSION="$2"; shift 2
      ;;
    --bg)           TUNNEL_MODE="--bg"; shift ;;
    --no-wait)      WAIT_FOR_GPU="0"; shift ;;
    -h|--help)
      sed -n '2,16p' "$0"
      exit 0
      ;;
    *) echo "Unknown arg: $1" >&2; exit 1 ;;
  esac
done

if ! command -v "$COLAB_BIN" >/dev/null 2>&1 && [ ! -x "$COLAB_BIN" ]; then
  echo "[start] Error: colab CLI not found at '$COLAB_BIN'." >&2
  echo "[start] Install google-colab-cli or set COLAB_BIN=/path/to/colab." >&2
  exit 1
fi

LOCAL_IS_TTY=0
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  LOCAL_IS_TTY=1
fi

if [ "$LOCAL_IS_TTY" -eq 1 ]; then
  C_RESET=$'\033[0m'
  C_BOLD=$'\033[1m'
  C_DIM=$'\033[2m'
  C_CYAN=$'\033[36m'
  C_GREEN=$'\033[32m'
  C_YELLOW=$'\033[33m'
else
  C_RESET=""
  C_BOLD=""
  C_DIM=""
  C_CYAN=""
  C_GREEN=""
  C_YELLOW=""
fi

if [ ! -f "$KEY" ]; then
  printf '%s[start]%s Generating ed25519 SSH key for Colab at %s ...\n' "$C_CYAN" "$C_RESET" "$KEY"
  mkdir -p "$(dirname "$KEY")"
  ssh-keygen -t ed25519 -N "" -C "colab-cli" -f "$KEY"
fi

if [ "$(uname -s)" = "Darwin" ] && command -v caffeinate >/dev/null 2>&1; then
  caffeinate -i -w $$ >/dev/null 2>&1 &
fi

printf '\n'
printf '%s╭──────────────────────────────────────────────────────────────────────╮%s\n' "$C_CYAN" "$C_RESET"
printf '%s│%s  %sQwen3-Coder-Next-FP8 (Official) · Colab G4 Launcher%s               %s│%s\n' \
  "$C_CYAN" "$C_RESET" "$C_BOLD" "$C_RESET" "$C_CYAN" "$C_RESET"
printf '%s╰──────────────────────────────────────────────────────────────────────╯%s\n' "$C_CYAN" "$C_RESET"
printf '  %s%-12s%s %s%s%s\n' "$C_DIM" "Session" "$C_RESET" "$C_BOLD" "$SESSION" "$C_RESET"
printf '  %s%-12s%s %s\n' "$C_DIM" "GPU" "$C_RESET" "Colab G4 (RTX PRO 6000 Blackwell 96 GB, ~10.05 CU/hr)"
printf '  %s%-12s%s %s (%s)\n' "$C_DIM" "Weights" "$C_RESET" "$HF_REPO" "${HF_REV:0:12}"
printf '  %s%-12s%s %s\n' "$C_DIM" "Server" "$C_RESET" "vLLM v${VLLM_VERSION} (100% VRAM, native /v1/messages)"
printf '  %s%-12s%s %s\n' "$C_DIM" "Context" "$C_RESET" "$CTX"
printf '  %s%-12s%s %sm\n' "$C_DIM" "Idle Stop" "$C_RESET" "$IDLE_MINUTES"
printf '  %s%-12s%s %s\n' "$C_DIM" "Local Port" "$C_RESET" "$LOCAL_PORT"

sleep_with_countdown() {
  local secs="$1"
  local attempt="$2"
  local frames='⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏'
  local idx=0
  local rem="$secs"

  if [ "$LOCAL_IS_TTY" -eq 1 ]; then
    while [ "$rem" -gt 0 ]; do
      local f="${frames:$((idx % 10)):1}"
      printf '\r  %s%s%s G4 busy (503). Next check (#%s) in %02ds... %s(Ctrl+C to stop)%s\033[K' \
        "$C_YELLOW" "$f" "$C_RESET" "$attempt" "$rem" "$C_DIM" "$C_RESET"
      sleep 1
      rem=$((rem - 1))
      idx=$((idx + 1))
    done
    printf '\r\033[K'
  else
    printf '  G4 busy (503). Waiting %ss before retry #%s...\n' "$secs" "$attempt"
    sleep "$secs"
  fi
}

create_g4_session() {
  local attempt=1
  local base_delays=(30 45 60 90 120)
  local max_cap="${COLAB_WAIT_CAP:-120}"
  local custom_base="${COLAB_RETRY_BASE:-}"
  local max_attempts="${COLAB_MAX_ATTEMPTS:-0}"

  printf '\n  %s▸%s Creating new Colab G4 session %s%s%s (~10.05 CU/hr)...\n' \
    "$C_YELLOW" "$C_RESET" "$C_BOLD" "$SESSION" "$C_RESET"

  while true; do
    local out rc=0
    out="$(COLAB_CLI_ASSIGN_RETRIES=0 "$COLAB_BIN" new -s "$SESSION" --gpu G4 2>&1)" || rc=$?

    if [ "$rc" -eq 0 ] && ! grep -qiE "Error:|Traceback|Service Unavailable|Allocation refused|Backend rejected" <<<"$out"; then
      printf '  %s✓%s Colab G4 session %s%s%s allocated (attempt #%s)\n' \
        "$C_GREEN" "$C_RESET" "$C_BOLD" "$SESSION" "$C_RESET" "$attempt"
      return 0
    fi

    local clean_err
    clean_err="$(printf '%s\n' "$out" | sed -E '/^[╭│╰]/d' | tr '\n' ' ' | tr -s ' ')"

    if grep -qiE "Allocation refused|precondition failed|Backend rejected|TooManyAssignmentsError|Too Many Requests|Unauthorized|Forbidden|not entitled|no quota|insufficient|invalid_grant|token.*expired|HTTP[^0-9]*(401|403|429)" <<<"$clean_err"; then
      printf '\n  %s✗%s Colab rejected allocation (hard stop, not retrying):\n' "$C_YELLOW" "$C_RESET" >&2
      printf '%s\n' "$out" >&2
      return 1
    fi

    if [ "$WAIT_FOR_GPU" = "1" ] && grep -qiE "Service[[:space:]]*Unavailable|503|502|504|ReadTimeout|timed out|Temporary|capacity|Resource[[:space:]]*Exhausted" <<<"$clean_err"; then
      if [ "$max_attempts" -gt 0 ] && [ "$attempt" -ge "$max_attempts" ]; then
        printf '\n  %s✗%s Reached COLAB_MAX_ATTEMPTS=%s without available G4.\n' "$C_YELLOW" "$C_RESET" "$max_attempts" >&2
        return 1
      fi

      local delay
      if [ -n "$custom_base" ]; then
        delay="$custom_base"
      else
        local idx=$((attempt - 1))
        if [ "$idx" -ge "${#base_delays[@]}" ]; then
          idx=$((${#base_delays[@]} - 1))
        fi
        delay="${base_delays[$idx]}"
        if [ "$delay" -ge 30 ]; then
          local jitter=$(( (RANDOM % 9) - 4 ))
          delay=$((delay + jitter))
        fi
      fi
      if [ "$delay" -gt "$max_cap" ]; then
        delay="$max_cap"
      fi
      [ "$delay" -lt 1 ] && delay=1

      attempt=$((attempt + 1))
      sleep_with_countdown "$delay" "$attempt"
      continue
    fi

    printf '\n  %s✗%s Failed to create Colab G4 session:\n' "$C_YELLOW" "$C_RESET" >&2
    printf '%s\n' "$out" >&2
    return 1
  done
}

# Auth preflight: run one colab command interactively (output NOT captured), so a first-run
# OAuth prompt ("Enter the authorization code") can read from the terminal. Later calls capture
# output and would otherwise send the prompt an empty code.
printf '\n  %s▸%s Checking Colab sign-in (the first run asks you to authorize in a browser)...\n' "$C_YELLOW" "$C_RESET"
if ! "$COLAB_BIN" sessions; then
  echo "[start] Error: 'colab sessions' failed. Sign in by running '$COLAB_BIN sessions' in this terminal, then retry." >&2
  exit 1
fi

session_rc=0
session_check="$("$COLAB_BIN" status -s "$SESSION" 2>&1)" || session_rc=$?
if [ "$session_rc" -ne 0 ] || grep -qiE "not found|no active sessions|does not exist" <<<"$session_check"; then
  create_g4_session
fi

printf '\n'
if status_out="$("$COLAB_BIN" status -s "$SESSION" 2>&1)"; then
  while IFS= read -r line; do
    [ -n "$line" ] && printf '  %s%s%s\n' "$C_DIM" "$line" "$C_RESET"
  done <<< "$status_out"
fi
if usage_out="$("$COLAB_BIN" usage 2>&1)"; then
  while IFS= read -r line; do
    [ -n "$line" ] && printf '  %s%s%s\n' "$C_DIM" "$line" "$C_RESET"
  done <<< "$usage_out"
fi

REMOTE_SCRIPT_FILE="$(mktemp)"
trap 'rm -f "$REMOTE_SCRIPT_FILE"' EXIT

cat > "$REMOTE_SCRIPT_FILE" <<'REMOTE_EOF'
set -euo pipefail
HF_REPO="$1"
HF_REV="$2"
MODEL_DIR="$3"
VLLM_VERSION="$4"
CTX="$5"
IDLE_MINUTES="$6"
IS_TTY="${7:-0}"
[ -n "${NO_COLOR:-}" ] && IS_TTY=0

if [ "$IS_TTY" -eq 1 ]; then
  C_RESET=$'\033[0m'
  C_BOLD=$'\033[1m'
  C_DIM=$'\033[2m'
  C_CYAN=$'\033[36m'
  C_GREEN=$'\033[32m'
  C_YELLOW=$'\033[33m'
  C_RED=$'\033[31m'
else
  C_RESET=""
  C_BOLD=""
  C_DIM=""
  C_CYAN=""
  C_GREEN=""
  C_YELLOW=""
  C_RED=""
fi

cleanup_line() {
  [ "$IS_TTY" -eq 1 ] && printf '\r\033[K' || true
}
trap 'cleanup_line; exit 130' INT TERM

fmt_duration() {
  local s="${1:-0}"
  printf '%02d:%02d' $((s / 60)) $((s % 60))
}

step_header() {
  printf '\n%s[%s/4]%s %s%s%s\n' "$C_CYAN$C_BOLD" "$1" "$C_RESET" "$C_BOLD" "$2" "$C_RESET"
}

step_ok() {
  printf '  %s✓%s %s\n' "$C_GREEN" "$C_RESET" "$1"
}

fail_with_log() {
  local msg="$1"
  local logfile="$2"
  local lines="${3:-50}"
  cleanup_line
  printf '  %s✗ %s%s\n' "$C_RED" "$msg" "$C_RESET" >&2
  if [ -f "$logfile" ]; then
    printf 'Last %s lines of %s:\n' "$lines" "$logfile" >&2
    tail -n "$lines" "$logfile" >&2 || true
  fi
  exit 42
}

LAST_DURATION=0
run_with_spinner() {
  local label="$1"
  local logfile="$2"
  shift 2
  local t0=$SECONDS
  "$@" > "$logfile" 2>&1 &
  local pid=$!
  local frames=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏')
  local idx=0
  if [ "$IS_TTY" -eq 1 ]; then
    while kill -0 "$pid" 2>/dev/null; do
      local elapsed=$((SECONDS - t0))
      printf '\r\033[K  %s%s%s %s %s%s%s' \
        "$C_CYAN" "${frames[$idx]}" "$C_RESET" \
        "$label" \
        "$C_DIM" "$(fmt_duration "$elapsed")" "$C_RESET"
      idx=$(( (idx + 1) % ${#frames[@]} ))
      sleep 0.15
    done
    printf '\r\033[K'
  else
    printf '  %s\n' "$label"
  fi
  local rc=0
  wait "$pid" || rc=$?
  LAST_DURATION=$((SECONDS - t0))
  return "$rc"
}

export PATH="/usr/local/cuda/bin:/usr/local/bin:/usr/bin:/bin:$PATH"

step_header 1 "Checking & installing pinned vLLM (v${VLLM_VERSION})"
install_vllm() {
  pip -q install -U "vllm==${VLLM_VERSION}" "huggingface_hub>=0.26"
}
if python3 -c "import vllm; assert vllm.__version__ == '${VLLM_VERSION}'" 2>/dev/null; then
  step_ok "Cached (vLLM ${VLLM_VERSION})"
else
  run_with_spinner "Installing vllm==${VLLM_VERSION}..." /content/vllm-install.log install_vllm || \
    fail_with_log "Failed to install vllm==${VLLM_VERSION}." /content/vllm-install.log 50
  step_ok "vLLM ${VLLM_VERSION} ready in $(fmt_duration "$LAST_DURATION")"
fi

step_header 2 "Downloading ${HF_REPO} @ ${HF_REV:0:12}"
mkdir -p "/content/models/${MODEL_DIR}"
if [ -f "/content/models/${MODEL_DIR}/.download_ok_${HF_REV}" ]; then
  step_ok "Cached"
else
  dl_t0=$SECONDS
  env HF_XET_HIGH_PERFORMANCE=1 python3 - "$HF_REPO" "$HF_REV" "/content/models/${MODEL_DIR}" "$IS_TTY" <<'PY'
import inspect, os, sys

repo, rev, dst, is_tty = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4] == "1"
if not is_tty:
    os.environ["HF_HUB_DISABLE_PROGRESS_BARS"] = "1"

from huggingface_hub import snapshot_download

kwargs = {"repo_id": repo, "revision": rev, "local_dir": dst, "max_workers": 8}
if is_tty:
    try:
        from huggingface_hub.utils import tqdm as hf_tqdm

        class LiveTqdm(hf_tqdm):
            def __init__(self, *args, **kw):
                if kw.get("disable") is None:
                    kw["disable"] = False
                super().__init__(*args, **kw)

        if "tqdm_class" in inspect.signature(snapshot_download).parameters:
            kwargs["tqdm_class"] = LiveTqdm
    except Exception:
        pass

snapshot_download(**kwargs)
PY
  touch "/content/models/${MODEL_DIR}/.download_ok_${HF_REV}"
  step_ok "Weights downloaded in $(fmt_duration "$((SECONDS - dl_t0))")"
fi

step_header 3 "Starting vLLM server (100% VRAM, /v1 + /v1/messages) & idle watchdog"
pkill -f "vllm.entrypoints" 2>/dev/null || true
pkill -f "/content/idle_watchdog.py" 2>/dev/null || true
sleep 1

nohup python3 -m vllm.entrypoints.openai.api_server \
  --model "/content/models/${MODEL_DIR}" \
  --served-model-name "${HF_REPO}" \
  --host 127.0.0.1 \
  --port 8090 \
  --max-model-len "${CTX}" \
  --gpu-memory-utilization 0.94 \
  --enable-auto-tool-choice \
  --tool-call-parser qwen3_coder \
  > /content/vllm.log 2>&1 < /dev/null &
VLLM_PID=$!

cat > /content/idle_watchdog.py <<'WATCHDOG_EOF'
import os, re, signal, sys, time, urllib.request

idle_minutes = int(sys.argv[1])
vllm_pid = int(sys.argv[2])
if idle_minutes <= 0:
    sys.exit(0)

last_activity = time.monotonic()
last_tokens = None

while True:
    time.sleep(60)
    try:
        with urllib.request.urlopen("http://127.0.0.1:8090/metrics", timeout=5) as r:
            metrics = r.read().decode("utf-8", errors="replace")
        running = 0.0
        tokens = 0.0
        for m in re.finditer(r'^vllm:num_requests_running\{[^}]*\}\s+([0-9.eE+-]+)', metrics, re.M):
            running += float(m.group(1))
        for m in re.finditer(r'^vllm:generation_tokens_total\{[^}]*\}\s+([0-9.eE+-]+)', metrics, re.M):
            tokens += float(m.group(1))
        if running > 0 or (last_tokens is not None and tokens > last_tokens):
            last_activity = time.monotonic()
        last_tokens = tokens
    except Exception:
        pass

    if time.monotonic() - last_activity >= idle_minutes * 60:
        with open("/content/idle_watchdog.log", "a") as f:
            f.write(f"Idle for {idle_minutes}m; stopping vLLM PID {vllm_pid} and powering off VM.\n")
        try:
            os.kill(vllm_pid, signal.SIGTERM)
        except ProcessLookupError:
            pass
        time.sleep(3)
        os.system("poweroff || shutdown -h now || true")
        sys.exit(0)
WATCHDOG_EOF

nohup python3 /content/idle_watchdog.py "${IDLE_MINUTES}" "${VLLM_PID}" > /content/idle_watchdog.log 2>&1 < /dev/null &

step_header 4 "Waiting for /v1/models 200 OK (weights -> GPU VRAM)"
t0=$SECONDS
frames=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏')
idx=0
while true; do
  if ! kill -0 "$VLLM_PID" 2>/dev/null; then
    fail_with_log "vLLM exited unexpectedly during model load." /content/vllm.log 60
  fi
  if curl -fsS --max-time 2 http://127.0.0.1:8090/v1/models 2>/dev/null | grep -q '"data"'; then
    cleanup_line
    step_ok "vLLM ready on :8090 in $(fmt_duration "$((SECONDS - t0))")"
    break
  fi
  if [ "$IS_TTY" -eq 1 ]; then
    printf '\r\033[K  %s%s%s Loading Qwen3-Coder-Next-FP8 into VRAM... %s%s%s' \
      "$C_CYAN" "${frames[$idx]}" "$C_RESET" "$C_DIM" "$(fmt_duration "$((SECONDS - t0))")" "$C_RESET"
    idx=$(( (idx + 1) % ${#frames[@]} ))
  fi
  sleep 2
done

nvidia-smi --query-gpu=name,memory.used,memory.total --format=csv,noheader
REMOTE_EOF

echo ""
echo "  ▸ Provisioning & starting vLLM on Colab G4 (${SESSION})..."
"$COLAB_BIN" ssh -s "$SESSION" -i "$KEY" -- "bash -s -- '$HF_REPO' '$HF_REV' '$MODEL_DIR' '$VLLM_VERSION' '$CTX' '$IDLE_MINUTES' '$LOCAL_IS_TTY'" < "$REMOTE_SCRIPT_FILE"

METAFILE="/tmp/colab-tunnel-${SESSION}-${LOCAL_PORT}.env"
cat > "$METAFILE" <<EOF
MODEL_CTX="${CTX}"
MODEL_NAME="${MODEL_NAME}"
IDLE_MINUTES="${IDLE_MINUTES}"
EOF

exec "${SCRIPT_DIR}/tunnel.sh" --session "$SESSION" --port "$LOCAL_PORT" "$TUNNEL_MODE"

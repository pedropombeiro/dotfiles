#!/usr/bin/env zsh

emulate -LR zsh
setopt err_exit

scripts=${0:A:h:h}
sandbox=$(mktemp -d "${TMPDIR:-/tmp}/splash-model-test.XXXXXXXX")
trap 'rm -rf -- "$sandbox"' EXIT
fail() { print -ru2 -- "FAIL: $*"; exit 1; }

warnings=()
notes=()
_update_register() { :; }
_update_warn() { warnings+=("$*"); }
_update_note() { notes+=("$*"); }

source "$scripts/updates.d/142-splash-model.zsh##os.Darwin,class.Work"

_splash_model_state_dir="$sandbox/state"
_splash_model_max_age=0

mkdir -p "$sandbox/bin"
cat > "$sandbox/bin/defaults" <<'SCRIPT'
#!/bin/sh
if [ "$1" = read ] && [ "$2" = ai.inco.splash ] && [ "$3" = model ]; then
  printf '%s\n' "$FAKE_PINNED"
  exit 0
fi
exit 1
SCRIPT
cat > "$sandbox/bin/curl" <<'SCRIPT'
#!/bin/sh
for arg in "$@"; do
  last=$arg
done
case "$last" in
  "https://huggingface.co/api/models/${FAKE_PINNED}")
    cat "$FAKE_PINNED_JSON"
    ;;
  "https://huggingface.co/api/models?author=mlx-community&search=Qwen4-35B-A3B"*)
    cat "$FAKE_LIST_JSON"
    ;;
  *)
    exit 22
    ;;
esac
SCRIPT
chmod +x "$sandbox/bin/defaults" "$sandbox/bin/curl"

export FAKE_PINNED='mlx-community/Swift-Qwen4-35B-A3B-oQ4e-mtp'
export FAKE_PINNED_JSON="$sandbox/pinned.json"
export FAKE_LIST_JSON="$sandbox/list.json"

cat > "$FAKE_PINNED_JSON" <<'JSON'
{"id":"mlx-community/Swift-Qwen4-35B-A3B-oQ4e-mtp","sha":"11111111aaaaaaaa","lastModified":"2026-12-13T16:21:16.000Z"}
JSON
cat > "$FAKE_LIST_JSON" <<'JSON'
[
  {"id":"mlx-community/Swift-Qwen4-35B-A3B-oQ4e-mtp","createdAt":"2026-12-11T22:24:21.000Z","tags":["4-bit"]},
  {"id":"mlx-community/Qwen4-35B-A3B-oQ4e-mtp","createdAt":"2026-12-04T02:10:30.000Z","tags":["4-bit"]},
  {"id":"mlx-community/Qwen4-35B-A3B-Unbound-oQ3h-mtp","createdAt":"2026-12-14T19:44:18.000Z","tags":["3-bit"]}
]
JSON

path=("$sandbox/bin" $path)

# 1. First run seeds state silently.
step_splash_model
(( ! ${#warnings} && ! ${#notes} )) || fail "seed run emitted messages: ${warnings[*]} ${notes[*]}"
[[ $(<"${_splash_model_state_dir}/pinned-sha") == '11111111aaaaaaaa' ]] || fail 'seed did not record pinned SHA'
grep -Fxq 'mlx-community/Swift-Qwen4-35B-A3B-oQ4e-mtp' "${_splash_model_state_dir}/seen-quants" || fail 'seed missed Swift pinned quant'
! grep -Fxq 'mlx-community/Qwen4-35B-A3B-Unbound-oQ3h-mtp' "${_splash_model_state_dir}/seen-quants" || fail 'seed included community fine-tune'

# 2. Second run detects pinned re-upload and new Swift/OptiQ/affine/MXFP/LayerFit quants while skipping fine-tunes.
cat > "$FAKE_PINNED_JSON" <<'JSON'
{"id":"mlx-community/Swift-Qwen4-35B-A3B-oQ4e-mtp","sha":"22222222bbbbbbbb","lastModified":"2026-12-25T10:00:00.000Z"}
JSON
cat > "$FAKE_LIST_JSON" <<'JSON'
[
  {"id":"mlx-community/Swift-Qwen4-35B-A3B-oQ4e-mtp","createdAt":"2026-12-11T22:24:21.000Z","tags":["4-bit"]},
  {"id":"mlx-community/Swift-Qwen4-35B-A3B-oQ4h-mtp","createdAt":"2026-12-25T09:00:00.000Z","tags":["4-bit"]},
  {"id":"mlx-community/Qwen4-35B-A3B-OptiQ-4bit","createdAt":"2026-12-23T11:25:03.000Z","tags":["4bit","4-bit"]},
  {"id":"mlx-community/Qwen4-35B-A3B-affine8-mtp","createdAt":"2026-12-04T19:45:35.000Z","tags":["8-bit"]},
  {"id":"mlx-community/Swift-Qwen4-35B-A3B-MXFP4","createdAt":"2026-12-25T09:30:00.000Z","tags":["4-bit"]},
  {"id":"mlx-community/Qwen4-35B-A3B-LayerFit-MLX-4bit","createdAt":"2026-12-25T09:45:00.000Z","tags":["4-bit"]},
  {"id":"mlx-community/Qwen4-35B-A3B-oQ4e-mtp","createdAt":"2026-12-04T02:10:30.000Z","tags":["4-bit"]},
  {"id":"mlx-community/Qwen4-35B-A3B-Heretic-V2-4bit-text","createdAt":"2026-12-13T17:06:08.000Z","tags":["4-bit"]},
  {"id":"mlx-community/Qwen4-35B-A3B-Uncensored-v2-MLX-8bit","createdAt":"2026-12-11T02:50:43.000Z","tags":["8-bit"]},
  {"id":"mlx-community/Huihui-Qwen4-35B-A3B-abliterated-oQ8e-mtp","createdAt":"2026-12-11T05:06:45.000Z","tags":["8-bit"]}
]
JSON

warnings=()
notes=()
step_splash_model

joined=${(F)warnings}
[[ $joined == *'pinned quant re-uploaded: mlx-community/Swift-Qwen4-35B-A3B-oQ4e-mtp (11111111 -> 22222222, 2026-12-25)'* ]] ||
  fail "missing pinned re-upload warning: $joined"
[[ $joined == *'new quant: mlx-community/Swift-Qwen4-35B-A3B-oQ4h-mtp (4-bit, 2026-12-25)'* ]] ||
  fail "missing Swift oQ4h warning: $joined"
[[ $joined == *'new quant: mlx-community/Qwen4-35B-A3B-OptiQ-4bit (4-bit, 2026-12-23)'* ]] ||
  fail "missing OptiQ warning: $joined"
[[ $joined == *'new quant: mlx-community/Qwen4-35B-A3B-affine8-mtp (8-bit, 2026-12-04)'* ]] ||
  fail "missing affine8 warning: $joined"
[[ $joined == *'new quant: mlx-community/Swift-Qwen4-35B-A3B-MXFP4 (4-bit, 2026-12-25)'* ]] ||
  fail "missing Swift MXFP4 warning: $joined"
[[ $joined == *'new quant: mlx-community/Qwen4-35B-A3B-LayerFit-MLX-4bit (4-bit, 2026-12-25)'* ]] ||
  fail "missing LayerFit warning: $joined"
[[ $joined != *'/Qwen4-35B-A3B-oQ4e-mtp'* ]] || fail "already-seen quant reported again: $joined"
[[ $joined != *'Heretic'* && $joined != *'Uncensored'* && $joined != *'Huihui'* ]] ||
  fail "community fine-tune leaked into warnings: $joined"

# 3. Third run with unchanged inputs is quiet.
warnings=()
notes=()
step_splash_model
(( ! ${#warnings} && ! ${#notes} )) || fail "repeat run emitted messages: ${warnings[*]} ${notes[*]}"

print 'PASS: splash model filter and state tracking'

#!/usr/bin/env bash
# 10 分钟集成演练：从空目录创建 MoonBit 消费项目，从 mooncakes 安装已发布的
# soehi/quiescent，完成一次 SAT、一次 UNSAT，把 solve_with_drup 生成的 DRUP
# 证书交给仓库内的独立检查器 scripts/check_drup.py 验证，并断言总耗时 < 600 秒。
#
# 用法：
#   bash scripts/quickstart.sh
#
# 环境变量：
#   QUIESCENT_VERSION       要安装的 quiescent 版本（默认 0.9.0-rc1；发布前可传 0.5.0）
#   QUIESCENT_CONSUMER_DIR  固定 BASE 目录；每次运行只在其中新增一个唯一的
#                           project-<时间戳>-<pid>-<随机数>，保留历史项目
#   QUIESCENT_MOON_HOME     非空时导出为 MOON_HOME（MoonBit registry/cache 根）
#   TMPDIR                  默认 mktemp BASE 的父目录
#   QUIESCENT_KEEP_CONSUMER 为 1 时保留默认临时 BASE（便于排查）
#   PYTHON                  运行 check_drup.py 的解释器（默认 python）
#
# 失败时打印失败命令及其 stdout+stderr，并以该命令的退出码结束。
set -euo pipefail

trap 'status=$?; echo "quickstart failed (exit $status) at: $BASH_COMMAND" >&2' ERR

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHECK_DRUP="$SCRIPT_DIR/check_drup.py"
VERSION="${QUIESCENT_VERSION:-0.9.0-rc1}"
PYTHON="${PYTHON:-python}"

if [[ ! -f "$CHECK_DRUP" ]]; then
  echo "quickstart: missing independent checker: $CHECK_DRUP" >&2
  exit 1
fi
if ! command -v "$PYTHON" >/dev/null 2>&1; then
  echo "quickstart: Python interpreter not found: $PYTHON" >&2
  exit 1
fi
if ! command -v moon >/dev/null 2>&1; then
  echo "quickstart: MoonBit CLI 'moon' not found in PATH" >&2
  exit 1
fi

# MoonBit 工具链是原生程序；在 Windows Git Bash 下把 POSIX 的 MOON_HOME
# 转成原生路径后再导出。
if [[ -n "${QUIESCENT_MOON_HOME:-}" ]]; then
  mkdir -p "$QUIESCENT_MOON_HOME" 2>/dev/null || true
  if command -v cygpath >/dev/null 2>&1 && [[ "$QUIESCENT_MOON_HOME" == /* ]]; then
    export MOON_HOME="$(cygpath -w "$QUIESCENT_MOON_HOME")"
  else
    export MOON_HOME="$QUIESCENT_MOON_HOME"
  fi
fi

# BASE 策略：默认使用 TMPDIR 下的临时目录并在结束时清理；指定
# QUIESCENT_CONSUMER_DIR 时只新增唯一 project，不删除既有内容。
if [[ -n "${QUIESCENT_CONSUMER_DIR:-}" ]]; then
  BASE="$QUIESCENT_CONSUMER_DIR"
  CREATED_TEMP=0
else
  BASE="$(mktemp -d "${TMPDIR:-/tmp}/quiescent-quickstart.XXXXXX")"
  CREATED_TEMP=1
fi
mkdir -p "$BASE"

RUN_ID="$(date +%s)-$$-${RANDOM:-0}"
WORKDIR="$BASE/project-$RUN_ID"

# 命令日志放在独立的临时目录，避免污染固定 BASE 或默认 BASE。
LOG_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/quiescent-quickstart-log.XXXXXX")"
KEEP="${QUIESCENT_KEEP_CONSUMER:-0}"

cleanup() {
  local status=$?
  if [[ "$KEEP" != "1" && "$CREATED_TEMP" == "1" ]]; then
    rm -rf "$BASE"
  fi
  rm -rf "$LOG_ROOT"
  return "$status"
}
trap cleanup EXIT

# 运行一步并把 stdout+stderr 落盘；失败时回显完整命令与输出后退出。
run_step() {
  local label="$1"
  shift
  local log="$LOG_ROOT/$label.log"
  local status=0
  "$@" >"$log" 2>&1 || status=$?
  if (( status != 0 )); then
    {
      echo "quickstart: command failed (exit $status): $*"
      echo "----- $label: stdout+stderr -----"
      cat "$log"
      echo "----- end $label -----"
    } >&2
    exit "$status"
  fi
  return 0
}

fail_with_log() {
  local message="$1"
  local label="$2"
  {
    echo "quickstart: $message"
    echo "----- $label: stdout+stderr -----"
    cat "$LOG_ROOT/$label.log"
    echo "----- end $label -----"
  } >&2
  exit 1
}

start=$SECONDS
echo "quickstart: version=$VERSION base=$BASE"
echo "quickstart: project=$WORKDIR"

# moon new 需要原生路径；其余步骤先 cd 进项目再用相对路径。
if command -v cygpath >/dev/null 2>&1; then
  WORKDIR_FOR_MOON="$(cygpath -w "$WORKDIR")"
else
  WORKDIR_FOR_MOON="$WORKDIR"
fi

run_step moon_new moon new "$WORKDIR_FOR_MOON" --user local --name consumer
cd "$WORKDIR"

run_step moon_add moon add "soehi/quiescent@${VERSION}"
# 某些 moon 版本在 registry 拒绝时仍可能以 0 退出；以 moon.mod 实际记录为准。
if ! grep -qF "soehi/quiescent@${VERSION}" moon.mod; then
  fail_with_log "moon add did not record soehi/quiescent@${VERSION} in moon.mod" moon_add
fi

# 消费程序：SAT 用 solve_without_proof + satisfies；UNSAT 用 solve_with_drup
# 把 emit 行写入 StringBuilder，并在 PROOF_BEGIN/PROOF_END 之间打印。
cat > cmd/main/moon.pkg <<'EOF'
import {
  "soehi/quiescent/src",
}

pkgtype(kind: "executable")
EOF

cat > cmd/main/main.mbt <<'EOF'
///|
fn main raise {
  // SAT：模型必须在返回前用 satisfies 复核。
  let sat_cnf = "p cnf 2 2\n1 2 0\n-1 2 0\n"
  let sat = @src.parse_dimacs(sat_cnf)
  let (sat_result, _sat_stats) = @src.solve_without_proof(sat)
  match sat_result {
    @src.Sat(model) => {
      if !@src.satisfies(sat, model) {
        raise Failure("SAT model check failed")
      }
      println("SAT verified: \{model.length()} assignments")
    }
    @src.Unsat => raise Failure("expected SAT, got UNSAT")
    @src.Unknown(reason) => raise Failure("unexpected UNKNOWN: \{reason}")
  }

  // UNSAT：流式 DRUP 证书，仅 Unsat 时输出完整证书。
  let unsat_cnf = "p cnf 2 4\n1 2 0\n-1 2 0\n1 -2 0\n-1 -2 0\n"
  let unsat = @src.parse_dimacs(unsat_cnf)
  let proof = StringBuilder()
  let (unsat_result, unsat_stats) = @src.solve_with_drup(
    unsat,
    emit=fn(line) { proof.write_string(line) },
  )
  match unsat_result {
    @src.Unsat => println("UNSAT after \{unsat_stats.conflicts} conflicts")
    @src.Sat(_) => raise Failure("expected UNSAT, got SAT")
    @src.Unknown(reason) => raise Failure("unexpected UNKNOWN: \{reason}")
  }
  println("PROOF_BEGIN")
  println(proof.to_string())
  println("PROOF_END")
}
EOF

# UNSAT CNF 与消费程序内嵌的字符串保持一致，写入消费项目工作目录。
cat > unsat.cnf <<'EOF'
p cnf 2 4
1 2 0
-1 2 0
1 -2 0
-1 -2 0
EOF

run_step moon_build moon build --target native
run_step moon_run moon run cmd/main --target native

# 断言 SAT/UNSAT 输出。
require_line() {
  local needle="$1"
  local label="$2"
  if ! grep -qF -- "$needle" "$LOG_ROOT/moon_run.log"; then
    fail_with_log "missing expected $label output: $needle" moon_run
  fi
}
require_line 'SAT verified:' 'SAT'
require_line 'UNSAT after ' 'UNSAT'

# 提取 marker 之间的证明；去掉行尾 CR 与空白行（println 会在 PROOF_END 前留空行）。
sed 's/\r$//' "$LOG_ROOT/moon_run.log" \
  | awk '/^PROOF_BEGIN$/{flag=1;next}/^PROOF_END$/{flag=0}flag' \
  | sed '/^[[:space:]]*$/d' > proof.drup
if [[ ! -s proof.drup ]]; then
  fail_with_log "extracted DRUP certificate is empty" moon_run
fi
last_line="$(tail -n 1 proof.drup | tr -d '\r')"
if [[ "$last_line" != "0" ]]; then
  fail_with_log "DRUP certificate last line is '$last_line', expected '0'" moon_run
fi

# 独立检查器只读取原始 CNF 与证书，不依赖仓库 _build。
run_step check_drup "$PYTHON" -I -B "$CHECK_DRUP" "$WORKDIR/unsat.cnf" "$WORKDIR/proof.drup"
if ! grep -qF 'VERIFIED' "$LOG_ROOT/check_drup.log"; then
  fail_with_log "independent checker did not report VERIFIED" check_drup
fi

echo '----- consumer output -----'
cat "$LOG_ROOT/moon_run.log"
echo '----- certificate check -----'
cat "$LOG_ROOT/check_drup.log"

elapsed=$((SECONDS - start))
echo "elapsed_s=$elapsed"
if (( elapsed >= 600 )); then
  echo "quickstart: exceeded 10 minutes (elapsed_s=$elapsed)" >&2
  exit 1
fi
echo "quickstart: OK (elapsed_s=$elapsed < 600)"

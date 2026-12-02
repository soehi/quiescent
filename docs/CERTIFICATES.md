# UNSAT 证书与第三方检查器

本文件记录 quiescent 的 UNSAT 证书格式、独立检查器接入方式、生成与验证命令、CI 覆盖范围，以及不产生证书的边界。项目版本保持 `0.4.0`，本文档不改变任何运行时行为。

## 1. 结论

- quiescent 的 `solve --drup` 输出 **DRUP** 证书。DRUP 是 DRAT 的子集：只使用 RUP 新增和子句删除，不使用 RAT 新增。
- 只有 CLI 退出码 `20`（UNSAT）才可能产生有效证书。脚本 `scripts/verify_certificates.py` 只在退出码 `20` 时把证书写入 `.drup` 并交给检查器。
- 退出码 `10`（SAT）不要求证书；退出码 `1`（UNKNOWN，含预算/墙钟耗尽）和退出码 `0` 一律不产生有效证书。
- 任一实例的证书被拒绝、结果与预期不符、或求解器超时/UNKNOWN，脚本以 `1` 退出。
- 外部检查器可执行文件缺失时，脚本以 `2` 退出并打印明确原因。
- CI 在 Linux 上构建固定 commit 的 `drat-trim`，对 `examples/formula.cnf`、PHP(7,6)、PHP(8,7) 和 PHP(8,7)+单元子句变体做第三方验证；internal 检查器同时覆盖同一组实例。

## 2. 证书格式

证书走标准输出，统计信息走标准错误。文本为 ASCII，每行一条记录，以 `0` 结尾：

```text
<lit> <lit> ... 0          # 新增子句（RUP）
d <lit> <lit> ... 0        # 删除子句
0                          # 最终空子句
```

- 新增子句必须是对当前子句集做单元传播后即可判为冗余（RUP）。我们的求解器只输出 DRUP，因此不需要 RAT 检查。
- 删除子句必须存在于当前子句集；删除只影响后续传播，不改变逻辑等价性。
- 最终空子句 `0` 是 UNSAT 的证明终点。空子句之后不允许再出现数据。
- DRUP 是 DRAT 的子集，因此 DRUP 证书可直接交给 `drat-trim`、`dratify` 或仓库内的 RUP 检查器；反过来，含 RAT 步骤的 DRAT 证书不能交给只做 RUP 的 `scripts/check_drup.py`。
- CLI 的 `--drup` 与 `--json`、`--proof` 互斥；`--drup` 与 `--bounded-preprocess` 同时使用会被拒绝（退出 `2`）。

## 3. 生成与验证

### 3.1 构建

```bash
moon build --target native --release
```

默认 CLI 路径按仓库规则解析为 `_build/native/release/build/cmd/main/main.exe`（Windows）或无扩展名的 `main`（Linux/macOS）。可用 `--cli PATH` 覆盖。

### 3.2 统一入口

```bash
python -I -B scripts/verify_certificates.py \
  --checker internal \
  --instance examples/bench/php_7_6.cnf
```

参数：

| 参数 | 含义 |
| --- | --- |
| `--checker internal\|dratify\|drat-trim` | 检查器，默认 `internal` |
| `--instance CNF` | 可重复；与 `--matrix` 可叠加 |
| `--matrix JSON` | 批量实例与预期结果 |
| `--cli PATH` | 覆盖 native release CLI |
| `--budget N` | 传给 `solve --budget`，默认 `100000` |
| `--timeout SECONDS` | 每个实例的求解墙钟上限；同时传给 `--timeout-ms` 并作为子进程兜底超时 |
| `--workdir DIR` | 证书、求解器输出、检查器日志与 `summary.json` 的目录 |
| `--keep` | 保留 `--workdir` 中的产物；否则临时目录在结束时删除 |

脚本退出码：`0` 全部通过；`1` 证书失败、结果不符、UNKNOWN/超时；`2` 参数错误、CLI 缺失、外部检查器缺失。

### 3.3 matrix 格式

```json
{
  "instances": [
    {"path": "examples/bench/php_7_6.cnf"},
    {
      "path": "examples/bench/industrial/php/php_8_7.cnf",
      "name": "php_8_7_unit",
      "unit_clause": true,
      "budget": 1000000,
      "timeout": 120
    },
    {
      "path": "examples/formula_sat.cnf",
      "expected": "sat"
    }
  ]
}
```

- `path`：CNF 路径，相对当前工作目录。
- `expected`：`unsat`（默认）、`sat` 或 `any`。`sat`/`any` 接受退出码 `10` 且不生成证书；UNKNOWN 始终失败。
- `name`：报告与产物文件名使用。
- `unit_clause`：脚本在 `--workdir` 内生成临时变体，不新增仓库实例。生成规则是变量数 `+1`、子句数 `+1`，并追加单元子句 `{新变量} 0`。
- `certificate`：跳过求解，直接校验已有证书。用于回归和负向测试，此时不允许 `expected=sat` 或 `unit_clause=true`。
- `budget`、`timeout`：覆盖命令行默认值。

### 3.4 三种检查器

**internal（默认）**

```bash
python -I -B scripts/verify_certificates.py \
  --checker internal \
  --instance examples/bench/php_7_6.cnf
```

脚本直接复用 `scripts/check_drup.py` 的 `check()`，逐行验证 RUP、删除存在性、行尾 `0`、最终空子句和空子句后无数据。

**drat-trim**

```bash
python -I -B scripts/verify_certificates.py \
  --checker drat-trim \
  --instance examples/bench/php_7_6.cnf
```

要求 `drat-trim` 在 `PATH` 中，调用形式为 `drat-trim CNF PROOF`。只有进程退出 `0` 且输出包含独立的 `s VERIFIED` 行才算通过。

**dratify**

```bash
python -I -B scripts/verify_certificates.py \
  --checker dratify \
  --instance examples/bench/php_7_6.cnf
```

要求 `dratify` 可执行文件在 `PATH` 中，调用形式为 `dratify CNF PROOF`，退出 `0` 表示通过。PyPI 的 `dratify==0.1.11` 是库，不带 console script；如需走这条路径，应提供一个包装脚本，例如：

```python
#!/usr/bin/env python3
import sys
from pathlib import Path
import dratify

formula = dratify.parse_dimacs_file(sys.argv[1])
proof = Path(sys.argv[2]).read_text(encoding="ascii")
result = dratify.check_proof(formula, proof)
if not (result.ok and result.reached_empty):
    print(result)
    raise SystemExit(1)
```

未提供该可执行文件时，脚本按契约以 `2` 退出：

```text
ERROR: checker 'dratify' executable not found on PATH; ...
```

### 3.5 单元子句变体

PHP(8,7) 的单元变体在 `--workdir` 内生成，用于覆盖根层化简、冲突学习和学习库删除同时出现的证书路径：

```bash
python -I -B scripts/verify_certificates.py \
  --checker drat-trim \
  --matrix _build/certificates/drat-trim.json \
  --workdir _build/certificates/artifacts \
  --keep
```

矩阵中的 `unit_clause: true` 会生成类似 `02-php_8_7_unit-unit.cnf` 的临时 CNF。

## 4. 检查器版本与本地验证状态

| 检查器 | 版本/标识 | 状态 |
| --- | --- | --- |
| `scripts/check_drup.py` | 仓库 `0.4.0` 工作树 | 已验证：PHP(7,6)、PHP(8,7)、PHP(8,7)+单元变体、`examples/formula.cnf` 均通过 |
| `drat-trim` | commit `2e3b2dc0ecf938addbd779d42877b6ed69d9a985`（2024-11-25） | 本地已验证（2026-12-02）：以 GCC 15.2.0 从该 commit 的 `drat-trim.c` 构建，PHP(7,6)、PHP(8,7)、PHP(8,7)+单元变体均输出 `s VERIFIED`。Windows/MSYS2 本地构建需 `-Dgetc_unlocked=getc`，Linux CI 使用上游 Makefile。GitHub Actions 尚未实际运行，CI 状态为未验证 |
| `dratify` | PyPI `0.1.11`（Apache-2.0） | 未验证：本地未安装，也没有 `dratify` 可执行文件；已验证“缺失时退出 2 且提示清晰”。仓库既有 `ci.yml` 通过其 Python API 验证 PHP(7,6)，与本脚本的 `--checker dratify` 路径不同 |

`drat-trim` 的 commit 由以下命令取得并写死在工作流：

```bash
git ls-remote https://github.com/marijnheule/drat-trim.git HEAD
# 2e3b2dc0ecf938addbd779d42877b6ed69d9a985	HEAD
```

升级检查器时同时修改 `.github/workflows/certificates.yml` 的 `DRAT_TRIM_COMMIT` 和本表。

## 5. CI 覆盖

工作流：`.github/workflows/certificates.yml`，仅在 `ubuntu-latest` 运行，所有 action 固定 40 位 SHA，并复用 `ci.yml` 的 checkout 与 setup-moonbit：

- `actions/checkout@11bd71901bbe5b1630ceea73d27597364c9af683`（v4.2.2）
- `hustcer/setup-moonbit@618b32d610fecdbe9069cefcc01b7bcdb03ede29`（v1.26）

步骤：

1. `moon build --target native --release`。
2. `git clone` drat-trim，`git checkout --detach "$DRAT_TRIM_COMMIT"`，`make drat-trim`，并确认产物可执行。
3. 运行时生成两个矩阵 JSON（不新增仓库实例文件）。
4. internal 检查器验证四个实例。
5. drat-trim 验证 `examples/formula.cnf`、PHP(7,6)、PHP(8,7) 和 PHP(8,7)+单元变体。
6. 验证 `--checker dratify` 在可执行文件缺失时退出 `2` 且提示包含 `checker 'dratify' executable not found on PATH`。

| 实例 | internal | drat-trim |
| --- | --- | --- |
| `examples/formula.cnf` | 是 | 是 |
| `examples/bench/php_7_6.cnf` | 是 | 是 |
| `examples/bench/industrial/php/php_8_7.cnf` | 是 | 是 |
| PHP(8,7) + 临时单元子句 | 是 | 是 |

CI 使用 `--budget 1000000 --timeout 120`。工作流文件已用 PyYAML 本地解析；GitHub Actions 本身在本节点未实际执行，状态为未验证。

## 6. 不产生证书的边界

- **bounded_preprocess**：`--bounded-preprocess` 启用有界 SSR/BVE，只保持可满足性，不保持逻辑蕴含；CLI 与 `--drup` 同时使用会以 `2` 退出，API 的 `solve_without_proof(bounded_preprocess=true)` 不输出证书。
- **假设求解**：`solve_with_assumptions` / `solve_with_minimal_core` 的结果相对于假设集合，不是原始 CNF 的 UNSAT 证据；`solve_with_drup` 不接受假设参数。
- **增量求解**：`Solver::solve_with_proof` 返回教学轨迹 `Array[ProofStep]`，不是可交给 DRUP/DRAT 检查器的流式证书；增量学习库与增量子句也不在证书格式的覆盖范围内。
- **SAT（退出 10）**：不生成证书。matrix 中 `expected` 为 `sat`/`any` 时脚本接受该结果；默认 `expected=unsat`，因此直接把 SAT 实例传给 `--instance` 会以 `1` 退出，且不会产生 `.drup` 文件。
- **UNKNOWN/超时（退出 1，及非求解路径的退出 0）**：stdout 可能包含部分 DRUP 行，但不会出现最终空子句；脚本不会把这种输出命名为 `.drup`，也不会交给检查器。`--budget 0` 和 `--timeout-ms 0` 在需要冲突搜索的实例（如 PHP(7,6)）上已分别验证为退出 `1` 且无 `.drup` 产物；根层即可判定的公式（如 `examples/formula.cnf`）仍可能返回 `20` 并产生有效证书。不变量始终是：只有退出 `20` 才生成并校验证书，退出 `1`/`0` 不生成。
- **其他错误（退出 2）**：参数或 I/O 错误，不产生证书。
- **证书失败**：截断证书、缺失最终空子句、RUP 失败、删除不存在子句、检查器非零退出，都会使脚本以 `1` 退出。

## 7. 回滚

本节点只新增三个文件，不改运行时、不改版本：

- `scripts/verify_certificates.py`
- `.github/workflows/certificates.yml`
- `docs/CERTIFICATES.md`

回滚即删除这三个文件。CI 中如需停用，可单独移除 `certificates.yml`，不影响既有 `ci.yml`。

# UNSAT 证书与第三方检查器

本文件记录 quiescent 的 UNSAT 证书格式、独立检查器接入方式、生成与验证命令、CI 覆盖范围，以及不产生证书的边界。项目当前版本为 `0.9.0-rc1`（预发布候选），本文档不改变任何运行时行为；第 4 节表格中的 `0.5.0` 字样是当时验证记录的历史标识。

## 1. 结论

- quiescent 的 `solve --drup` 输出 **DRUP** 证书。DRUP 是 DRAT 的子集：只使用 RUP 新增和子句删除，不使用 RAT 新增。
- 只有 CLI 退出码 `20`（UNSAT）才可能产生有效证书。脚本 `scripts/verify_certificates.py` 只在退出码 `20` 时把证书写入 `.drup` 并交给检查器。
- 退出码 `10`（SAT）不要求证书；退出码 `1`（UNKNOWN，含预算/墙钟耗尽）和退出码 `0` 一律不产生有效证书。
- 任一证书被拒绝、求解器退出码与预期不符（含未预期的 UNKNOWN/超时）、出现未预期证书、或检查器接受伪造证书，脚本以 `1` 退出。
- 外部检查器可执行文件缺失时，脚本以 `2` 退出并打印明确原因。
- CI 在 Linux 上构建固定 commit 的 `drat-trim`。internal 与 drat-trim 都直接读取仓库内的 `scripts/cert_matrix.json`，按每个用例的 `checkers` 字段过滤：internal 覆盖全部 9 个用例（4 个正向 + 5 个负向），drat-trim 覆盖 4 个正向用例（`examples/formula.cnf`、PHP(7,6)、PHP(8,7)+单元子句变体、PHP(8,7) `max_learnts=100`）。负向用例包括 `--bounded-preprocess` 拒绝、`--budget 0`/`--timeout-ms 0` UNKNOWN、SAT 无证书、伪造/截断证书拒绝。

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
| `--matrix JSON` | 批量用例、检查器适用性与预期结果；按当前 `--checker` 过滤 |
| `--cli PATH` | 覆盖 native release CLI |
| `--budget N` | 传给 `solve --budget`，默认 `100000` |
| `--timeout SECONDS` | 每个实例的求解墙钟上限；同时传给 `--timeout-ms` 并作为子进程兜底超时 |
| `--workdir DIR` | 证书、求解器输出、检查器日志与 `summary.json` 的目录 |
| `--keep` | 保留 `--workdir` 中的产物；否则临时目录在结束时删除 |

脚本退出码：`0` 全部适用用例通过（含负向用例观察到预期拒绝）；`1` 证书失败、退出码与预期不符、出现未预期证书、或检查器接受伪造证书；`2` 参数错误、CLI 缺失、外部检查器缺失。

### 3.3 matrix 格式

```json
{
  "instances": [
    {
      "name": "formula_baseline",
      "path": "examples/formula.cnf",
      "expected": "unsat",
      "checkers": ["internal", "drat-trim"]
    },
    {
      "name": "php_8_7_max_learnts_100",
      "path": "examples/bench/industrial/php/php_8_7.cnf",
      "max_learnts": 100,
      "require_deletions": true,
      "budget": 1000000,
      "timeout": 120,
      "checkers": ["internal", "drat-trim"]
    },
    {
      "name": "budget_zero_unknown",
      "path": "examples/bench/php_7_6.cnf",
      "budget": 0,
      "expected_exit": 1,
      "checkers": ["internal"]
    },
    {
      "name": "forged_certificate_rejected",
      "path": "examples/bench/php_7_6.cnf",
      "forged": "truncate",
      "checkers": ["internal"]
    }
  ]
}
```

- `path`：CNF 路径，相对当前工作目录。
- `expected`：`unsat`（默认）、`sat` 或 `any`。默认 `unsat` 要求退出码 `20` 并校验证书；`sat` 要求退出码 `10` 且不产生证书；`any` 接受 `10` 或 `20`。
- `expected_exit`：显式指定期望的 CLI 退出码，覆盖由 `expected` 推导出的 `20`/`10`。负向用例用它声明 `1`（UNKNOWN）或 `2`（参数拒绝）。
- `name`：报告与产物文件名使用。
- `unit_clause`：脚本在 `--workdir` 内生成临时变体，不新增仓库实例。生成规则是变量数 `+1`、子句数 `+1`，并追加单元子句 `{新变量} 0`。
- `certificate`：跳过求解，直接校验已有证书。用于回归；此时不允许 `expected=sat`、`unit_clause=true` 或 `expected_exit`。
- `budget`、`timeout`：覆盖命令行默认值；`timeout` 同时传给 `--timeout-ms` 并作为子进程兜底超时。
- `checkers`：该用例适用的检查器列表，取值为 `internal`、`drat-trim`、`dratify`。当前 `--checker` 不在列表中时脚本打印 `[SKIP]`；缺省视为全部三种。正向 PHP 用例同时标记 `internal` 与 `drat-trim`。
- `max_learnts`：传给 `solve --max-learnts`。PHP(8,7) 的 `max_learnts=100` 用例用于证明学习库删除路径仍产出可验证证书。
- `bounded_preprocess`：传入 `--bounded-preprocess`。矩阵中用于断言与 `--drup` 组合被拒绝（配合 `expected_exit: 2`）。
- `extra_args`：字符串列表，追加到求解命令；与上列专用字段等价，可用于传入其他 CLI 选项。
- `forged`：`truncate` 或 `corrupt`。脚本先对 `path` 实例生成有效证书，再在 `--workdir` 内删除最终空子句或把其替换为非空子句，要求 internal 检查器拒绝。该用例只允许 `checkers: ["internal"]`，伪造证书只在临时/证据目录生成，不提交进仓库。
- `require_deletions`：为 `true` 时要求证书至少包含一行 `d ... 0`；否则该用例失败。

负向语义：只有观察到预期的 CLI 拒绝/UNKNOWN（退出码与 `expected_exit` 匹配）**且**没有完整证书时才记为 PASS。退出码不符、负向用例意外产生以空子句结尾的证书、或 internal 检查器接受 `forged` 证书，都会让整次运行以 `1` 退出。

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
  --matrix scripts/cert_matrix.json \
  --workdir _build/certificates/artifacts \
  --keep
```

矩阵中的 `unit_clause: true` 会生成类似 `02-php_8_7_unit-unit.cnf` 的临时 CNF。

### 3.6 搜索期 inprocessing

`--inprocessing --drup` 只改变学习库中可删除的子句集合，不新增证明义务：

- 重复文字去重与重言式删除不产生新的逻辑步骤；删除行对 DRUP 合法，检查器按当前子句集计数。
- 只删除重言式、被根层真值文字满足且未被原因链引用的学习子句；不新增非重言子句，也不改变非重言子句的文字集合（仅移除重复出现的文字），不做 RAT/DRAT-UP。
- 删除行是可选的：即使 DRUP 路径不输出删除行，后续学习子句仍基于缩小后的内部子句集推导，证书保持合法；当前实现按 `reduce_learnts` 的相同口径输出 `d ... 0` 行，便于与内部状态对齐。
- 默认关闭；关闭时不改变任何既有证明行。验证命令与普通 `--drup` 相同，例如 `python -I -B scripts/check_drup.py examples/bench/industrial/php/php_8_7.cnf <proof>`（本仓库实测 8497 additions / 7717 deletions 通过）。

## 4. 检查器版本与本地验证状态

| 检查器 | 版本/标识 | 状态 |
| --- | --- | --- |
| `scripts/check_drup.py` | 仓库 `0.5.0` 工作树 | 已验证：`examples/formula.cnf`、PHP(7,6)、PHP(8,7)、PHP(8,7)+单元变体、PHP(8,7) `max_learnts=100`（14909 additions / 14808 deletions）均通过 |
| `drat-trim` | commit `2e3b2dc0ecf938addbd779d42877b6ed69d9a985`（2024-11-25） | 本地已验证（2026-12-02）：以 GCC 15.2.0 从该 commit 的 `drat-trim.c` 构建，`scripts/cert_matrix.json` 的 4 个正向用例（`examples/formula.cnf`、PHP(7,6)、PHP(8,7)+单元变体、PHP(8,7) `max_learnts=100`）均输出 `s VERIFIED`，证据 `_build/graph-evidence/TRUST-02/drat-trim-matrix.log`。Windows/MSYS2 本地构建需 `-Dgetc_unlocked=getc`，Linux CI 使用上游 Makefile。GitHub Actions 尚未实际运行，CI 状态为未验证 |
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
3. internal 检查器读取 `scripts/cert_matrix.json`，运行全部 9 个用例（4 个正向 + 5 个负向）。
4. drat-trim 读取同一 `scripts/cert_matrix.json`，按 `checkers` 过滤后运行 4 个正向用例。
5. 验证 `--checker dratify` 在可执行文件缺失时退出 `2` 且提示包含 `checker 'dratify' executable not found on PATH`。

| 用例 | internal | drat-trim |
| --- | --- | --- |
| `examples/formula.cnf` | 是 | 是 |
| `examples/bench/php_7_6.cnf` | 是 | 是 |
| PHP(8,7) + 临时单元子句 | 是 | 是 |
| PHP(8,7) `max_learnts=100`（证明确有删除行） | 是 | 是 |
| `--bounded-preprocess` 拒绝（退出 2，无证书） | 是 | 否（仅 internal） |
| `--budget 0` UNKNOWN（退出 1，无证书） | 是 | 否（仅 internal） |
| `--timeout-ms 0` UNKNOWN（退出 1，无证书） | 是 | 否（仅 internal） |
| SAT 实例不产证书 | 是 | 否（仅 internal） |
| 伪造/截断证书被 internal 拒绝 | 是 | 否（仅 internal） |

预算与墙钟由矩阵逐用例提供（正向 PHP 用例为 `budget=1000000`、`timeout=120`），不再由工作流统一传参。工作流 YAML 已用 PyYAML 本地解析；GitHub Actions 本身在本节点未实际执行，状态为未验证。同一矩阵的本地结果是 internal 9/9 PASS、drat-trim 4/4 PASS。

## 6. 不产生证书的边界

- **矩阵字段与负向判定**：`checkers`、`max_learnts`、`bounded_preprocess`、`extra_args`、`expected_exit`、`forged`、`require_deletions` 的语义见 3.3。负向用例只有在实际退出码与 `expected_exit` 匹配且没有完整证书时才 PASS；退出码不符或意外生成完整证书会让整次运行以 `1` 退出。
- **bounded_preprocess**：`--bounded-preprocess` 启用有界 SSR/BVE，只保持可满足性，不保持逻辑蕴含；CLI 与 `--drup` 同时使用会以 `2` 退出，API 的 `solve_without_proof(bounded_preprocess=true)` 不输出证书。矩阵用例 `bounded_preprocess_rejected` 已验证退出 `2` 且无证书。
- **负向覆盖（退出 1/2）**：当前矩阵覆盖 `--bounded-preprocess`（2）、`--budget 0`（1）和 `--timeout-ms 0`（1）；SAT 用例由 `expected=sat`/`expected_exit=10` 单独覆盖。矩阵用例只有在实际退出码匹配且 stdout 不以最终空子句结尾时才 PASS。
- **forged 证书**：`forged` 用例由脚本运行时先取得 PHP(7,6) 的有效证书，再在 `--workdir` 内截断最终空子句（`truncate`）或将其替换为非空子句（`corrupt`），交给 internal 检查器；检查器必须拒绝。伪造文件只存在于临时/证据目录，不提交进仓库；若检查器接受则整次运行以 `1` 退出。
- **假设求解**：`solve_with_assumptions` / `solve_with_minimal_core` 的结果相对于假设集合，不是原始 CNF 的 UNSAT 证据；`solve_with_drup` 不接受假设参数。
- **增量求解**：`Solver::solve_with_proof` 返回教学轨迹 `Array[ProofStep]`，不是可交给 DRUP/DRAT 检查器的流式证书；增量学习库与增量子句也不在证书格式的覆盖范围内。
- **inprocessing**：`inprocessing=true` 只做 proof-safe 学习子句清理，不新增证明义务；删除行可选，默认关闭时不改变证明输出。它不把 SAT/UNKNOWN 输出变成证书，也不改变“仅退出 `20` 才产生完整证书”的边界。
- **SAT（退出 10）**：不生成证书。matrix 中 `expected` 为 `sat`/`any` 时脚本接受该结果；默认 `expected=unsat`，因此直接把 SAT 实例传给 `--instance` 会以 `1` 退出，且不会产生 `.drup` 文件。
- **UNKNOWN/超时（退出 1，及非求解路径的退出 0）**：stdout 可能包含部分 DRUP 行，但不会出现最终空子句；脚本不会把这种输出命名为 `.drup`，也不会交给检查器。`--budget 0` 和 `--timeout-ms 0` 在需要冲突搜索的实例（如 PHP(7,6)）上已分别验证为退出 `1` 且无 `.drup` 产物；根层即可判定的公式（如 `examples/formula.cnf`）仍可能返回 `20` 并产生有效证书。不变量始终是：只有退出 `20` 才生成并校验证书，退出 `1`/`0` 不生成。
- **其他错误（退出 2）**：参数或 I/O 错误，不产生证书。
- **证书失败**：截断证书、缺失最终空子句、RUP 失败、删除不存在子句、检查器非零退出，都会使脚本以 `1` 退出。

## 7. 回滚

本节点涉及四个文件，不改运行时、不改版本：

- `scripts/cert_matrix.json`（新增）
- `scripts/verify_certificates.py`
- `.github/workflows/certificates.yml`
- `docs/CERTIFICATES.md`

回滚即删除 `scripts/cert_matrix.json`，并把另外三个文件还原到上一提交；CI 中如需停用，可单独移除 `certificates.yml`，不影响既有 `ci.yml`。

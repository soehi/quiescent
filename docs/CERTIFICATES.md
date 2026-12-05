# UNSAT 证书与第三方检查器

本文件记录 quiescent 的 UNSAT 证书格式、独立检查器接入方式、生成与验证命令、CI 覆盖范围，以及不产生证书的边界。项目当前版本为 `0.9.1`，本文档不改变任何运行时行为；第 4 节表格中的 `0.5.0` 字样与本文档中的 `0.9.0-rc1` 验证记录均为当时的历史标识。

## 1. 结论

- quiescent 的 `solve --drup` 输出 **DRUP** 证书。DRUP 是 DRAT 的子集：只使用 RUP 新增和子句删除，不使用 RAT 新增。
- 只有 CLI 退出码 `20`（UNSAT）才可能产生有效证书。脚本 `scripts/verify_certificates.py` 只在退出码 `20` 时把证书写入 `.drup` 并交给检查器。
- 退出码 `10`（SAT）不要求证书；退出码 `1`（UNKNOWN，含预算/墙钟耗尽）和退出码 `0` 一律不产生有效证书。
- 任一证书被拒绝、求解器退出码与预期不符（含未预期的 UNKNOWN/超时）、出现未预期证书、或检查器接受伪造证书，脚本以 `1` 退出。
- 外部检查器可执行文件缺失时，脚本以 `2` 退出并打印明确原因。
- CI 在 Linux 上构建固定 commit 的 `drat-trim`。internal 与 drat-trim 都直接读取仓库内的 `scripts/cert_matrix.json`，按每个用例的 `checkers` 字段过滤：internal 覆盖全部 12 个用例（7 个正向 + 5 个负向），drat-trim 覆盖 7 个正向用例（`examples/formula.cnf`、PHP(7,6)、PHP(8,7)+单元子句变体、PHP(8,7) `max_learnts=100`，以及 119 工业报告中的 3 个 UNSAT 实例）。负向用例包括 `--bounded-preprocess` 拒绝、`--budget 0`/`--timeout-ms 0` UNKNOWN、SAT 无证书、伪造/截断证书拒绝。
- 3 个工业实例来自 `scripts/sat_competition_manifest.json`，由 `scripts/fetch_industrial.py` 下载到仓库外缓存；矩阵记录 `gbd_id`、`cache_path`、`sha256`、`bytes`，求解前强制校验，缺失或哈希不符时脚本以 `2` 退出，不跳过、不计通过。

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
| `--cache DIR` | 工业实例缓存目录；默认按 `scripts/fetch_industrial.py` 的 `default_cache()`（Windows 为 `%LOCALAPPDATA%/quiescent-sat-competition`，其他平台为 `~/.cache/quiescent-sat-competition`，可用 `QUIESCENT_INDUSTRIAL_CACHE` 覆盖）。仅对声明了 `cache_path` 的矩阵条目生效 |
| `--cli PATH` | 覆盖 native release CLI |
| `--budget N` | 传给 `solve --budget`，默认 `100000` |
| `--timeout SECONDS` | 每个实例的求解墙钟上限；同时传给 `--timeout-ms` 并作为子进程兜底超时 |
| `--workdir DIR` | 证书、求解器输出、检查器日志与 `summary.json` 的目录 |
| `--keep` | 保留 `--workdir` 中的产物；否则临时目录在结束时删除 |

脚本退出码：`0` 全部适用用例通过（含负向用例观察到预期拒绝）；`1` 证书失败、退出码与预期不符、出现未预期证书、或检查器接受伪造证书；`2` 参数错误、CLI 缺失、外部检查器缺失、缓存文件缺失/字节数或 SHA-256 不符。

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
    },
    {
      "name": "Steiner-9-5-bce",
      "gbd_id": "0928111a3d5d5ce05dffb83cb5982eba",
      "path": "0928111a3d5d5ce05dffb83cb5982eba/Steiner-9-5-bce.cnf",
      "cache_path": "0928111a3d5d5ce05dffb83cb5982eba/Steiner-9-5-bce.cnf",
      "sha256": "0564cd40f58005bdce1d48151f123cc83466c073663b55632904ed492af2b005",
      "bytes": 578,
      "expected": "unsat",
      "budget": 100000,
      "timeout": 300,
      "checkers": ["internal", "drat-trim"]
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
- `gbd_id`、`cache_path`、`sha256`、`bytes`：缓存实例。`cache_path` 相对 `--cache`（默认 `fetch_industrial.default_cache()`）；脚本在启动求解前校验文件存在、字节数与 SHA-256，任一不符就以 `2` 退出。`gbd_id` 必须与 `scripts/sat_competition_manifest.json` 一致。缓存条目必须同时提供 `gbd_id`、`sha256`、`bytes`，且不能与 `certificate`/`unit_clause` 组合。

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

### 3.7 工业 UNSAT 实例（119 报告子集）

`docs/PUBLIC-BENCHMARKS-INDUSTRIAL-119.md` 的 119 个实例中有 3 个 UNSAT 结论。它们全部纳入矩阵：

| 用例名 | gbd_id | 字节数 | SHA-256 |
| --- | --- | ---: | --- |
| `hwmcc10-timeframe-expansion-k45-bc57sensorsp1-tseitin` | `50888c8b378ab340bfd136a1bb04a1c2` | 2945508 | `f70b1ac0fcbb5373ffc4fa5d8e8ed2019fc0c37c7a3eebc10162213c1410a26f` |
| `Steiner-9-5-bce` | `0928111a3d5d5ce05dffb83cb5982eba` | 578 | `0564cd40f58005bdce1d48151f123cc83466c073663b55632904ed492af2b005` |
| `Break_unsat_04_03.xml` | `09d7add3bf3b75c5d1023a92e752989a` | 11926 | `aed7edcd62b4d925b1f84c3cbe025a079ff7713eea1cc8c4fdce78ed519cd3f1` |

缓存前提：CNF 位于仓库外，`url` 与压缩包 SHA-256 见 `scripts/sat_competition_manifest.json`。下载并验证：

```bash
python -I -B scripts/fetch_industrial.py \
  --cache "$HOME/.cache/quiescent-sat-competition" \
  --gbd-id 50888c8b378ab340bfd136a1bb04a1c2 \
  --gbd-id 0928111a3d5d5ce05dffb83cb5982eba \
  --gbd-id 09d7add3bf3b75c5d1023a92e752989a

python -I -B scripts/fetch_industrial.py \
  --cache "$HOME/.cache/quiescent-sat-competition" \
  --verify-only \
  --gbd-id 50888c8b378ab340bfd136a1bb04a1c2 \
  --gbd-id 0928111a3d5d5ce05dffb83cb5982eba \
  --gbd-id 09d7add3bf3b75c5d1023a92e752989a
```

`--gbd-id` 可重复，先按 id 过滤，再应用 `--track`/`--year`/`--limit`；不提供 `--gbd-id` 时行为与旧版完全一致。未知 id 或过滤后为空时以 `2` 退出。`--cache` 在 Windows 默认是 `%LOCALAPPDATA%\quiescent-sat-competition`，其他平台是 `~/.cache/quiescent-sat-competition`，也可用 `QUIESCENT_INDUSTRIAL_CACHE` 覆盖；上面的 `$HOME` 示例适用于 POSIX。

在候选 CLI（`v0.9.0-rc1` / `d533c48`）上复现整张矩阵：

```bash
python -I -B scripts/verify_certificates.py \
  --matrix scripts/cert_matrix.json \
  --checker internal \
  --budget 100000 --timeout 300 \
  --cli _build/graph-evidence/PERF-08/rc1/_build/native/release/build/cmd/main/main.exe

python -I -B scripts/verify_certificates.py \
  --matrix scripts/cert_matrix.json \
  --checker drat-trim \
  --budget 100000 --timeout 300 \
  --cli _build/graph-evidence/PERF-08/rc1/_build/native/release/build/cmd/main/main.exe
```

drat-trim 用固定 commit 构建（Windows/MSYS2 需要 `-Dgetc_unlocked=getc`）：

```bash
git clone https://github.com/marijnheule/drat-trim.git
git -C drat-trim checkout --detach 2e3b2dc0ecf938addbd779d42877b6ed69d9a985
gcc -std=c99 -O2 -Dgetc_unlocked=getc -o drat-trim/drat-trim drat-trim/drat-trim.c
export PATH="$PWD/drat-trim:$PATH"
```

负向校验（必须退出 `2`，而不是跳过或通过）：

```bash
mkdir -p /tmp/empty-qcache
python -I -B scripts/verify_certificates.py \
  --matrix scripts/cert_matrix.json --cache /tmp/empty-qcache \
  --checker internal --budget 100000 --timeout 300 --cli <CLI>
# ERROR: cache verification failed ...: missing ...
# exit 2
```

把缓存中的任一文件改动 1 字节后重复上述命令，应报 `sha256 mismatch` 并退出 `2`；只改字节数则报 `size mismatch`。三种情况都不会启动求解器。

2026-12-03 本地候选 CLI（`quiescent 0.9.0-rc1`，提交 `d533c48`）对 3 个实例的证书统计（internal 路径，`budget=100000`、`timeout=300`）：

| 用例 | 证书字节 | SHA-256 | additions | deletions | 求解+校验耗时 |
| --- | ---: | --- | ---: | ---: | ---: |
| `hwmcc10-timeframe-expansion-k45-bc57sensorsp1-tseitin` | 268253 | `ce0884ac1b8278a4be5b17c18cc9302803872b1217974eb92934d702f37ebe20` | 954 | 221 | 2362.46s |
| `Steiner-9-5-bce` | 302 | `66e9e2481cd59e2b1621fee6baf8a7c5a1ad59b9096c969270bc11d6b4a9dc80` | 33 | 0 | 0.14s |
| `Break_unsat_04_03.xml` | 15215 | `dc2714732721f5ea057e14a1ee0db00e7de115d3ffe32cc3a6be7ba29f95944a` | 436 | 0 | 0.67s |

drat-trim 对同一批证书独立复核为 `s VERIFIED`（hwmcc 校验 0.285s）。纯 Python 的 internal 检查器在 hwmcc 上耗时约 39 分钟，因此 CI 作业超时设为 180 分钟（本地 39 分钟的 4.6 倍余量，覆盖较慢 runner）；这只是检查器性能，不是求解超时（求解在 5 秒配置下已返回 UNSAT）。

2026-12-03 负向实测（候选 CLI + 默认缓存副本）：

- 空缓存目录：退出 `2`，逐条列出 3 个 `missing` 路径（`negative/empty-cache.log`）。
- 翻转 `Steiner-9-5-bce.cnf` 首字节（字节数不变）：退出 `2`，报 `sha256 mismatch ... expected 0564cd... got d8dd90...`（`negative/bad-hash.log`）。
- 给 `Break_unsat_04_03.xml.cnf` 追加 2 字节：退出 `2`，报 `size mismatch ... expected 11926, got 11928`（`negative/bad-size.log`）。

## 4. 检查器版本与本地验证状态

| 检查器 | 版本/标识 | 状态 |
| --- | --- | --- |
| `scripts/check_drup.py` | 仓库 `0.9.0-rc1` 工作树（`0.5.0` 起未改） | 本地已验证（2026-12-03，候选 CLI `d533c48`）：矩阵 12/12 PASS（7 正向 + 5 负向）。正向中包含 hwmcc10 工业实例（954 additions / 221 deletions，单例检查 2362.46s）、Steiner（33 / 0，0.14s）、Break（436 / 0，0.67s）；原有 PHP(7,6) 641/0、PHP(8,7)+单元 8497/7700、PHP(8,7) `max_learnts=100` 14909/14808。证据 `_build/graph-evidence/TRUST-03/internal-acceptance.log`。|
| `drat-trim` | commit `2e3b2dc0ecf938addbd779d42877b6ed69d9a985`（2024-11-25） | 本地已验证（2026-12-03，GCC 15.2.0，Windows/MSYS2，构建参数 `-std=c99 -O2 -Dgetc_unlocked=getc`）：`scripts/cert_matrix.json` 的 7 个正向用例（原有 4 个 PHP/formula 用例 + 3 个工业实例）全部 `s VERIFIED`，退出码 `0`；证据 `_build/graph-evidence/TRUST-03/drat-trim-acceptance.log`。工业实例耗时（含求解与校验）：hwmcc 6.06s、Steiner 0.10s、Break 0.11s。GitHub Actions 尚未实际运行，CI 状态为未验证 |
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
2. `git clone` drat-trim，`git checkout --detach "$DRAT_TRIM_COMMIT"`，`gcc -std=c99 -O2 -Dgetc_unlocked=getc` 构建，并确认产物可执行。
3. `scripts/fetch_industrial.py --cache "$RUNNER_TEMP/qcache" --gbd-id ...` 下载 3 个工业实例（下载后脚本复核字节数与 SHA-256）。
4. internal 检查器读取 `scripts/cert_matrix.json`，运行全部 12 个用例（7 个正向 + 5 个负向）。
5. drat-trim 读取同一 `scripts/cert_matrix.json`，按 `checkers` 过滤后运行 7 个正向用例。
6. 验证 `--checker dratify` 在可执行文件缺失时退出 `2` 且提示包含 `checker 'dratify' executable not found on PATH`。

`industrial` 作业单独执行同样的工业缓存下载、`--verify-only` 哈希复核，以及 internal/drat-trim 两次完整矩阵验证；两个 checker 步骤均无 `continue-on-error`，任一失败即作业失败。两个作业的 `timeout-minutes` 均为 180，因为纯 Python internal 检查器在 hwmcc 单例上本地耗时约 39 分钟；drat-trim 一侧只需数秒。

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
| `hwmcc10-timeframe-expansion-k45-bc57sensorsp1-tseitin`（缓存） | 是 | 是 |
| `Steiner-9-5-bce`（缓存） | 是 | 是 |
| `Break_unsat_04_03.xml`（缓存） | 是 | 是 |

预算与墙钟由矩阵逐用例提供（正向 PHP 用例为 `budget=1000000`、`timeout=120`；3 个工业实例为 `budget=100000`、`timeout=300`）。工作流 YAML 已用 PyYAML 本地解析；GitHub Actions 本身在本节点未实际执行，状态为未验证。本地候选 CLI 上的矩阵结果为 internal 12/12 PASS、drat-trim 7/7 PASS（见 4 节与 `_build/graph-evidence/TRUST-03/`）。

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

本节点涉及五个文件，不改运行时、不改版本：

- `scripts/cert_matrix.json`
- `scripts/verify_certificates.py`
- `scripts/fetch_industrial.py`
- `.github/workflows/certificates.yml`
- `docs/CERTIFICATES.md`

回滚时删除矩阵中的 3 条工业条目、还原 `verify_certificates.py`/`fetch_industrial.py`/工作流/本文档到上一提交即可；工业缓存位于仓库外，不会被 Git 跟踪。CI 中如需停用整个证书工作流，移除 `certificates.yml` 即可，不影响既有 `ci.yml`。

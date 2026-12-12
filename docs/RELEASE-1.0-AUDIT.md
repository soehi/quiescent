# 1.0 发布就绪审计（ADOPT-04）

审计对象：`soehi/quiescent` 当前工作树，提交 `5b1e1ccc79c81d34c308fc378e2972ff1091a32b`（`v0.9.1`），`moon.mod` 版本 `0.9.1`。
审计日期：2026-12-05。
复核刷新：2026-12-12（N19）。N19（非证明路径位并行电路预解：XOR 组检测 + GF(2) RREF + 门解码 + 64 路位并行，1s 墙钟上限、失败回退）采纳后，119 solved 由 33 更新为 **35/119**（31 SAT / 4 UNSAT），PAR-2 **854.79s**，lost=0、timeout=0；`mdp-28-14-sat`（SAT，bench 463ms；5 次复跑 525–563ms）与 `mdp-28-16-sat`（SAT，310ms）已关闭，其余 117 例状态与 33 解基线完全一致；1.0 门槛原文（solved>=27 且 PAR-2<=928.98s，不接受书面豁免）不降低，两项数值条件仍满足。历史刷新：2026-12-08（N12），119 solved 26→33（29 SAT / 4 UNSAT），PAR-2 948.46s→873.99s（采纳跑 873.85s、独立复跑 874.53s），lost=0、timeout=0；2026-12-07（N9）N7 采纳后 26/119、948.46s。
审计性质：**纯文档审计**。不修改源码、不修改公开 API 基线、不发布版本、不改变运行行为。
骨架来源：[ROADMAP.md](ROADMAP.md) 第 0 节的五条判据（嵌入性、可信性、可度量、可运维、可维护）。

本审计区分三类状态，绝不把未实际运行或未在本地复现的项目写成通过：

- **已满足**：给出仓库文件路径 / 可复现命令 / 退出码或原始输出。
- **未满足**：给出差距与判定标准。
- **未验证**：只在文档、CI 记录或另一平台成立，本审计未能本地复现；标注“未验证”。

---

## 0. 复核命令清单（本节即原始证据入口）

以下命令均在仓库根目录 `D:\Code\息壤杯\moonbit\quiescent` 执行，原始输出保存在 `.graph/evidence/ADOPT-04/verify-facts.log`、`cert-internal-local.log`。工具链：`moon 0.1.20261126 (ccd306a 2026-11-26) / moonc v1.0.0-rc1+3c0520448 / moonrun 0.1.20261126`，Python `3.13.15`。

| 编号 | 命令 | 退出码 | 关键输出 |
| --- | --- | --- | --- |
| C1 | `git rev-parse HEAD` | 0 | `5b1e1ccc79c81d34c308fc378e2972ff1091a32b` |
| C2 | `git cat-file -p v0.9.1` | 0 | annotated tag，指向 `5b1e1cc…` |
| C3 | `grep -n '^version' moon.mod` | 0 | `version = "0.9.1"` |
| C4 | `wc -l docs/api-baseline.txt` | 0 | `157` |
| C5 | `grep -c '^pub ' docs/api-baseline.txt` | 0 | `57`（45 个 `pub fn` + 12 个 `pub struct/enum/suberror`） |
| C6 | `python -I -B scripts/check_api.py --check` | 0 | `API baseline OK: 157 lines match …` |
| C7 | `python -I -B scripts/check_docs_coverage.py` | 0 | `API coverage: 57/57 symbols covered (0 missing)`；`sections: 0 duplicate, 0 empty, 0 signature mismatch` |
| C8 | `python -I -B scripts/api_test_coverage.py` | 0 | `57 public symbols, 57 referenced, 0 missing` |
| C9 | `moon test --target native` | 0 | `Total tests: 160, passed: 160, failed: 0.` |
| C10 | `moon test --target wasm-gc --release` | 0 | `Total tests: 158, passed: 158, failed: 0.` |
| C11 | `moon test --target js --release` | 0 | `Total tests: 158, passed: 158, failed: 0.` |
| C12 | `moon test --release --target native`（Windows 默认 stable 工具链） | **127** | `exited with exit code: 0xc0000005`（OPS-05，见判据四）；2026-12-10 补测固定 dev 工具链为 160/160 passed、EXIT=0 |
| C13 | `python -I -B scripts/run_with_limits.py --self-test`（Windows） | 0 | `self-test: PASS (5/5)`（timeout/memory/passthrough/tree-kill/tree-memory） |
| C14 | 证书矩阵条数：读取 `scripts/cert_matrix.json` | 0 | `instances 12`；`internal 12`；`drat-trim 7` |
| C15 | 119 实例数字（2026-12-08 N12 采纳后，历史证据记录）：`python -I -B -c "import json;s=json.load(open('_build/graph-evidence/N12/full.json',encoding='utf-8'))['summary']['by_timeout']['5'];print(s['solved'],s['sat'],s['unsat'],round(s['par2_s'],2),s['timeout'],s['error'])"` | 0 | quiescent `33 29 4 873.99 0 0`（`33/119`，29 SAT / 4 UNSAT，PAR-2 873.99s，timeout=0，lost=0；独立复跑 874.53s）；MiniSat22 `27/119（22.7%）`、`PAR-2 928.98`（历史参照，机器状态依赖） |
| C15b | 119 实例数字（2026-12-12 N19 采纳后）：`python -I -B -c "import json;s=json.load(open('_build/graph-evidence/N19/full.json',encoding='utf-8'))['summary']['by_timeout']['5'];print(s['solved'],s['sat'],s['unsat'],round(s['par2_s'],2),s['timeout'],s['error'])"` | 0 | quiescent `35 31 4 854.79 0 0`（`35/119`，31 SAT / 4 UNSAT，PAR-2 854.79s，timeout=0，lost=0）；新增 `mdp-28-14-sat`（SAT，463.4ms；5 次复核 525–563ms）与 `mdp-28-16-sat`（SAT，310.2ms）；其余 117 例与 33 解基线一致；MiniSat22 `27/119（22.7%）`、`PAR-2 928.98`（历史参照，机器状态依赖） |
| C16 | `python -I -B scripts/verify_certificates.py --checker internal --matrix <7 例轻量子集>` | 0 | `SUMMARY: 7 passed, 0 failed, 0 skipped, checker=internal`（含 `php_7_6_baseline` 641 additions 独立验证） |

> C9–C11 覆盖“158/160 测试口径”：`native debug 160`、`wasm-gc release 158`、`js 158`。差异来源为 `cmd/main/main_test.mbt` 的 CLI 版本同源回归只在 native 目标运行（见 README 第 15 行）。

---

## 1. 嵌入性

判据原文（ROADMAP §0 第 1 条）：增量求解 API（追加子句、多次求解、假设、重置）跨调用保留搜索状态；同一进程内可创建多个互不干扰的实例；公开 API 在 1.x 内向后兼容。

**已满足**

- 增量 API 与跨调用状态：`src/incremental.mbt` 提供 `Solver::add_clause` / `add_literals` / `solve` / `solve_with_proof` / `reset` / `clear_learnts` / `is_known_unsat` / `clause_count` / `solve_calls` / `cumulative_statistics`，跨调用保留根层 trail、watch、学习子句、VSIDS/EMA 与相位（`docs/arch.md:23` 与 `:35` 的公开方法清单）。证据：C6/C7（基线 157 行，check 通过）。
- 公开 API 基线受控：`docs/api-baseline.txt` 157 行 / 57 符号，`scripts/check_api.py --check` 退出码 0（C4/C5/C6）；`docs/API.md` 逐符号覆盖 57/57（C7）。
- SemVer 政策成文：`README.md:77–84` 明确“1.x 不删除公开符号、不修改公开签名、不改变既有语义；新增 API 为 minor，修复/文档/性能为 patch”，并规定 0.x 阶段破坏性变更须记入 CHANGELOG 并同步 API 基线。
- 多实例共存的基本证据：`new_solver()` 与 `Solver::new()` 互不共享模块级可变状态（`src/*.mbt` 无顶层 `let`/`mut` 全局状态）；`src/api_coverage_test.mbt:2` 的 `new_solver matches Solver::new on a small formula` 在同一用例内创建并运行两个独立实例，断言统计一致。

**未满足 / 未验证**

- **多实例隔离缺少针对性回归**：未找到“两个实例交替追加子句 / 求解后彼此统计与结论不受影响”的专门用例；现有测试是“两个实例产生相同结果”，不是“两个实例互不污染”。属“部分满足”，不计为已通过。
- **1.x 向后兼容尚无可验证历史**：1.0 未发布，1.x 兼容承诺目前只是政策文本（`README.md:81`），尚无 1.x 版本跨度可供验证。

**风险**：多实例在生产并发/长驻场景若存在未暴露的进程级共享状态，会表现为统计串扰或结论漂移；属中风险。

**责任动作与优先级**：新增隔离回归用例（两实例交错预算/假设，断言 `stats` 与 `result` 独立），归入可维护性回归集；P2。1.x 兼容在 1.0 首次 minor 迭代时以消费者矩阵验证；P3。

---

## 2. 可信性

判据原文（ROADMAP §0 第 2 条）：SAT 模型可由调用方独立复核；UNSAT 输出标准 DRAT，能被 `drat-trim` 等第三方检查器验证；求解器不要求使用方“信任内部结论”。

**已满足**

- SAT 模型独立复核：`docs/INTEGRATION.md` §2 示例在返回前调用 `satisfies` 复核；`scripts/quickstart.sh` 实测输出 `SAT verified: 2 assignments`（见 `.graph/evidence/REL-08/accept.log`）。
- UNSAT 标准 DRAT 输出 + 独立检查器：`solve_with_drup` 生成 DRUP，`scripts/check_drup.py` 独立验证；`scripts/verify_certificates.py` 支持 `internal` / `dratify` / `drat-trim` 三种检查器。
- **证书矩阵条数已按当前事实复核**：`scripts/cert_matrix.json` 共 **12** 个用例（C14），其中 `internal` 覆盖 12 条、`drat-trim` 覆盖 7 条。
- **`internal` 检查器本地实测通过（部分）**：以 `verify_certificates.py --checker internal` 对 7 个轻量/边界用例（`formula_baseline`、`php_7_6_baseline`、`bounded_preprocess_rejected`、`budget_zero_unknown`、`timeout_zero_unknown`、`sat_no_certificate`、`forged_certificate_rejected`）运行，`SUMMARY: 7 passed, 0 failed, 0 skipped`，EXIT=0（C16，`cert-internal-local.log`）；其中 `php_7_6_baseline` 验证 641 条 addition 的 UNSAT 证明，`forged_certificate_rejected` 正确拒绝缺失空子句的伪造证书。
- CI 侧证书验收链路存在：`.github/workflows/certificates.yml` 含 `internal + drat-trim` 与“工业 UNSAT 矩阵（119 子集）”两个 job，钉住 `drat-trim` 提交并校验实例 SHA-256。

**未满足 / 未验证**

- **`drat-trim` 的 7/7 已于 2026-12-10 本地验证**：在 Windows 上用 gcc 构建的 `drat-trim` 本地复跑证书矩阵，7 份 UNSAT 证书均 `s VERIFIED`，`SUMMARY: 7 passed, 0 failed, 5 skipped`。命令：`PATH=<repo>/_build/graph-evidence/tools/drat-trim:$PATH python -I -B scripts/verify_certificates.py --checker drat-trim --matrix scripts/cert_matrix.json --workdir _build/graph-evidence/ADOPT-06/cert-drat-trim --keep`；日志：`_build/graph-evidence/ADOPT-06/cert-drat-trim.log`。
- **证书矩阵 CI 完成状态未确认（未验证）**：REL-08 采集的 `certificates-watch.log` 快照中，`Certificates · 47511750839` 的两个 job 校验步骤仍为 in-progress（`*`），快照未记录最终结论。矩阵“12 条已复核”成立，但“CI 全绿”未在本地证据中确认。
- **`internal` 12/12 未在本地全部复现（部分未验证）**：`php_8_7_unit` / `php_8_7_max_learnts_100` 的 800KB 级证明与 3 个工业实例（`hwmcc10…`、`Steiner-9-5-bce`、`Break_unsat_04_03.xml`）在本审计窗口内未完成 internal 校验（大证明纯 Python 校验慢；`Steiner`/`Break` 需联网缓存），故 internal 的 12/12 只在文档与 REL-08 记录层面成立，本地仅 7/7 轻量子集通过（C16），其余记为未验证。

**风险**：DRAT 只覆盖 `drat-trim` 可接受的子集（7/12）；LRAT/FRAT 明确不做（ROADMAP §3）。若调用方要求更强的可机检证明，存在证明格式覆盖不足的残余风险；属低—中风险。

**责任动作与优先级**：在 Linux CI（或 WSL）复跑 `verify_certificates.py --checker drat-trim --matrix scripts/cert_matrix.json` 并留存 run id；Windows 本地 drat-trim 7/7 已于 2026-12-10 复跑，剩余 CI 可复现性待留存 run id；P1（发布阻断相关，见第 6 节）。补齐 industrial 子集的 internal/drat-trim 结论；P2。

---

## 3. 可度量

判据原文（ROADMAP §0 第 3 条）：公开工业实例集（SATLIB / SAT Competition，至少 50 个可复现实例）给出冲突数、墙钟时间与峰值内存；与至少一个成熟求解器（MiniSat 2.2 或 CaDiCaL）同机对照；超时与失败如实报告。

**已满足**

- 规模达标：119 个固定 SAT Competition 工业实例（`docs/PUBLIC-BENCHMARKS-INDUSTRIAL-119.md`，清单 SHA-256 固定），≥50 可复现实例。
- 指标齐全：报告含每实例冲突数、传播、决策、墙钟中位（ms）、RSS（KB）、PAR-2（ms），汇总含 SAT/UNSAT/UNKNOWN/超时/总冲突/PAR-2。
- 同机成熟求解器对照：与 MiniSat22（python-sat `1.9.dev25`）同机独立子进程对照，口径与机器在报告第 15–21 行明确。
- 超时/失败如实报告：5s 档 quiescent `UNKNOWN=93`、超时 `0`、错误 `0`（N7 采纳后，C15）；MiniSat22 历史记录为 `UNKNOWN=0`、超时/错误 `92`；不计入成功。
- 关键数字已按当前事实复核（C15b，2026-12-12，N19 采纳后）：quiescent `35/119（29.4%）`（31 SAT / 4 UNSAT）、`PAR-2 854.79s`、`lost=0`、`timeout=0`；`mdp-28-14-sat` 与 `mdp-28-16-sat` 已由 N19 非证明路径位并行电路预解关闭（证据 `_build/graph-evidence/N19/full.json`）。MiniSat22 `27/119（22.7%）`、`PAR-2 928.98s` 保留为历史参照，该数字依赖机器状态。

**未满足 / 未验证**

- **求解能力差距（性能差距）**：**已满足（2026-12-12，N19 采纳后）**。quiescent solved `35/119` 高于 MiniSat22 历史参照 `27/119`；PAR-2 `854.79s` 低于 `928.98s`；lost=0、timeout=0。`mdp-28-14-sat` 与 `mdp-28-16-sat` 已由 N19 位并行电路预解关闭（XOR 检测 + GF(2) RREF + 门解码 + 64 路位并行，1s 上限、失败回退 CDCL；`mdp-28-14-sat` SAT bench 463ms、5 次复跑 525–563ms，`mdp-28-16-sat` SAT 310ms），不再构成能力开放项。MiniSat22 的 27/119 与 928.98s 依赖机器状态。
- **内存对照不完整**：MiniSat22 未采集 RSS（报告第 20 行），因此“峰值内存同机对照”只有 quiescent 单边数据。
- **确定性未在本次报告内验证**：报告第 8 行注明“单次运行未检验确定性”；确定性由 `docs/DETERMINISM.md` + `scripts/check_determinism.py` 单独承担（未在本审计重跑）。

**风险**：工业 solved 率偏低意味着在真实工业 CNF 上大量返回 UNKNOWN，用户需自行调预算或降级；属中—高业务风险（非判据缺口）。

**责任动作与优先级**：工业数值门槛（solved>=27、PAR-2<=928.98s、已解不回退）已于 2026-12-08 由 N12 采纳满足，2026-12-12 由 N19 刷新为 **35/119、854.79s**、lost=0、timeout=0。`mdp-28-14-sat` 与 `mdp-28-16-sat` 已关闭（N19 非证明路径位并行电路预解，`_build/graph-evidence/N19/`），1.0 对外门槛原文保持不变。

**N7 采纳与 operator 门槛校准（2026-12-07）**：N7（学习库分族 + blocker 内联）把 119 solved 由 22 提到 26（22 SAT / 4 UNSAT），PAR-2 由 980.13s 降到 948.46s（独立复跑 943.74s），`lost=0`、`timeout=0`；新增解为 `countbitssrl016`（UNSAT，11,791 冲突）与 `queen8-8-9`（SAT，59,701 冲突），`AProVE09-05/07` 的冲突数与基线完全一致（18,879 / 17,447）并保持已解。operator 于 2026-12-07 把 **N7 节点**的采纳门槛校准为 **solved>=26、lost=0、timeout=0** 且 native/wasm-gc/js 测试、DRUP/check_drup 与确定性检查通过，PAR-2 仅作为报告值；该校准只作用于 N7 节点，不降低上述 1.0 对外门槛。
**N12 采纳与工业数值门槛达成（2026-12-08）**：N12（确定性 probSAT 类局部搜索预解，固定 LCG、2M 翻转、deadline 约束、模型逐子句校验）将 119 solved 由 26 提到 **33**（新增 7 例 320 变量随机 3-SAT），PAR-2 由 948.46s 降到 **873.99s**（采纳跑 873.85s、独立复跑 874.53s），lost=0、timeout=0。该结果使 1.0 对外门槛的两项数值条件（solved>=27、PAR-2<=928.98s）同时满足。`mdp-28-14-sat` 仍未解：5s 口径在 68–79k 冲突处 deadline 截止，60s 口径 100k 预算耗尽，50M 翻转的多种局部搜索变体仍停在 1 条未满足子句；转 N13。预解固定开销约 1.4–2s，queen 最差 3913ms、余量 1087ms。
**N19 采纳与 mdp 关闭（2026-12-12）**：N19（非证明路径位并行电路预解：XOR 组检测 + GF(2) RREF + 门解码 + 64 路位并行，1s 上限、失败回退）将 119 solved 由 33 提到 **35**（31 SAT / 4 UNSAT），PAR-2 **854.79s**，lost=0、timeout=0；新增解为 `mdp-28-14-sat`（SAT，bench 463ms；5 次复跑 525–563ms）与 `mdp-28-16-sat`（SAT，310ms），其余 117 例状态与 33 解基线完全一致。结构与超时条件不满足时静默回退原有局部搜索/CDCL 路径；证据 `_build/graph-evidence/N19/full.json`。1.0 对外门槛原文保持不变。

**PAR-2 的固定 2×timeout 计分下界分析**：119 报告采用 SAT Competition 口径，每个未解实例计 `2×timeout`（5s 预算即 10s）。26 解时未解 93 例已计 930s，单独就超过 928.98s；27 解时未解 92 例计 920s，留给全部已解实例的墙钟和仅 8.98s，而基线 24 解已占 7.152s，新增三解（`countbitssrl016` 约 2.2s、`queen8-8-9` 约 2.5–4s、`mdp-28-14-sat` 至少 4s）必然超出，故原 `solved>=27 且 PAR-2<=928.98s` 的组合在固定 2×timeout 计分下不可达。这是保留 1.0 门槛原文、同时记录 N7 节点校准的依据。

---

## 4. 可运维

判据原文（ROADMAP §0 第 4 条）：native、`wasm-gc`、`js` 三目标 CI；确定性承诺；明确资源边界（冲突预算、墙钟上限、学习库上限）；输入错误与求解失败的分类契约。

**已满足**

- 三目标 CI：`.github/workflows/ci.yml:65–74` 覆盖 `moon test --target native`、`--release --target native`、`--target wasm-gc --release`、`--target js`。REL-08 的 CI run `47511750904`（`ci-watch.log`）在 ubuntu/macos 全绿，含 `Test native in release mode`；`v0.9.1 Release · 47512101465`（`release-watch.log`）`RELEASE_EXIT=0`。
- 确定性承诺：`docs/DETERMINISM.md` §1 明确工具链/目标/模式/输入/预算相同则 result、model、reason、stats、退出码逐字段一致；§2 列明墙钟/内存/浮点为已知例外；脚本 `scripts/check_determinism.py`。
- 资源边界：冲突预算 `budget`（确定性上限）、墙钟 `Deadline`（单调时钟）、学习库硬上限 `hard_max_learnts`（默认 0 = 关闭）、进程级 `scripts/run_with_limits.py` 做超时/内存/tree-kill 硬限制。
- 进程包装器本地实测：`run_with_limits.py --self-test` Windows `PASS (5/5)`（C13），覆盖 timeout/124、memory/137、passthrough、tree-kill（孙进程确死）、tree-memory。
- 错误分类契约：CLI 退出码 `0/10/20/1/2`；`ParseError`（输入问题）/`Failure`（I/O 或环境）/`Unknown`（预算或墙钟）分别归类（`docs/INTEGRATION.md` §3–§4）。

**未满足 / 未验证**

- **Windows 默认 stable 工具链 `moon test --release --target native` 崩溃（平台限制，未满足）**：本审计实测复现 C12，`exit code 0xc0000005`，EXIT=127；REL-08 `test-native-release.log`、`test-native-release-baseline-no-main-test.log` 记录同一崩溃。根因为 `moonc v1.0.0-rc1` core `Array[String].join` 在 native release 下缺陷（OPS-05，`docs/arch.md:99`）。CI 在 Linux/macOS 通过，Windows 默认 stable 工具链本地不通过。
  - 2026-12-10 补测（固定 dev 工具链）：`MOONBIT_INSTALL_DEV=1 /d/tmp/moon-dev/bin/moon.exe test --release --target native` 实测 `160/160 passed`、`EXIT=0`；本地 Windows release native 由固定 dev 工具链验证，测试集从此前审计的 151 增至 160。证据日志：`_build/audit-20261203/ops05-dev-test.log`（此前 151/151 的 dev 工具链复验记录），本次复探结论与命令同步写入 `graph/graph.json` 的 ADOPT-06 节点及 `docs/ROADMAP.md` 的 v0.9.2 状态（2026-12-10 复探 bullet）。本次 160/160 原始日志未单独保存在 `_build/graph-evidence/ADOPT-06/`，命令与结果按实测原样记录。
- **POSIX 进程中断限制未实测（未验证）**：`run_with_limits.py` 的 POSIX 信号/进程组中断分支仅有代码审查，Windows 分支 5/5 实测；Linux/macOS 的 tree-kill 与硬中断未在本审计运行。

**风险**：Windows 是 `moon.mod` 的 `preferred_target = "native"` 且为开发者主力平台，本地 release 模式测试驱动崩溃会掩盖 release-only 缺陷；POSIX 未实测意味着容器/服务器部署的中断语义存在未验证面；两者中—高风险。

**责任动作与优先级**：OPS-05 属编译器外部阻塞，跟踪 `moonc` 正式版修复，解除后 C12 须 `EXIT=0`；P1。在 Linux/macOS CI 增补 `run_with_limits.py --self-test` 与 POSIX 中断用例；P2。

---

## 5. 可维护

判据原文（ROADMAP §0 第 5 条）：架构文档与集成文档覆盖全部公开 API；回归集覆盖每个公开入口与历史缺陷；发布遵循 SemVer 并维护 CHANGELOG。

**已满足**

- 文档覆盖全部公开 API：`scripts/check_docs_coverage.py` 报 `57/57 symbols covered (0 missing)`，`0 duplicate/0 empty/0 signature mismatch`（C7）。
- 回归集覆盖公开入口：`scripts/api_test_coverage.py` 报 `57 public symbols, 57 referenced, 0 missing`（C8）；22 个 `*_test.mbt` 测试文件；native 160 / wasm-gc 158 / js 158 全通过（C9–C11）。
- SemVer 与 CHANGELOG：`CHANGELOG.md` 维护至 `[0.9.1] - 2026-12-05`，并保留 0.9.0 / 0.9.0-rc1 历史条目；`README.md:77–84` SemVer 政策。
- 架构/集成文档：`docs/arch.md`、`docs/INTEGRATION.md`、`docs/API.md`、`docs/DETERMINISM.md` 齐备。
- `docs/api-coverage.md` 覆盖率页已同步（已修复）：以 `python -I -B scripts/api_test_coverage.py --docs docs/api-coverage.md` 重新生成，`Symbols: **57** total, **57** referenced, **0** missing`，`Total 57 / 57 / 0`，测试源 25 文件；此前记录的 55 符号陈旧问题已在提交 `658377b` 修复（diff 仅计数、新增 `Solver::set_hard_max_learnts` / `Solver::set_inprocessing` 两行与引用位置，无符号删除或改名）。

**未满足 / 未验证**

- **ROADMAP 历史行计数口径不一致（登记，不改写）**：`docs/ROADMAP.md:32` 的历史记录写“测试 158 项在 native、wasm-gc release、js 三目标通过”，与当前事实（native 160 / wasm-gc 158 / js 158）不符。因属历史发布记录，本审计不改写，仅登记为文档口径风险。

**风险**：历史计数不一致易引发对测试规模的误读；属低风险但影响可维护性。

**责任动作与优先级**：ROADMAP 在下一版本历史条目修订时统一口径；P3。

---

## 6. 关键数字复核汇总

| 项目 | 期望口径 | 复核方式 | 实测 | 结论 |
| --- | --- | --- | --- | --- |
| 测试 native debug | 160 | C9 `moon test --target native` | 160 passed，EXIT=0 | 已验证 |
| 测试 wasm-gc release | 158 | C10 | 158 passed，EXIT=0 | 已验证 |
| 测试 js | 158 | C11 | 158 passed，EXIT=0 | 已验证 |
| 测试 native release（Windows，默认 stable 工具链） | 通过 | C12 | `0xc0000005`，EXIT=127；固定 dev 工具链补测 `160/160 passed`，EXIT=0 | 默认工具链未满足（OPS-05 外部缺陷）；固定 dev 工具链已验证 |
| API 基线行数 | 157 | C4 `wc -l` | 157 | 已验证 |
| API 符号数 | 57 | C5 `grep -c '^pub '` | 57（45 fn + 12 类型） | 已验证 |
| API 基线一致 | OK | C6 `check_api.py --check` | `API baseline OK: 157 lines match`，EXIT=0 | 已验证 |
| 文档覆盖 | 57/57 | C7 | 57/57，EXIT=0 | 已验证 |
| 测试覆盖 | 57/57 | C8 | 57/57，EXIT=0 | 已验证 |
| 119 实例 solved（quiescent，N19 采纳后） | 35/119 | C15b | `35 31 4 854.79 0 0` | 已验证 |
| 119 实例 PAR-2（quiescent，N19 采纳后） | 854.79s | C15b | `854.79` | 已验证 |
| 119 实例 solved（MiniSat22，历史参照） | 27/119 | C15 | `27/119（22.7%）` | 已验证（依赖机器状态） |
| 119 实例 PAR-2（MiniSat22，历史参照） | 928.98s | C15 | `928.98` | 已验证（依赖机器状态） |
| 证书矩阵条数 | 12 | C14 | 12（internal 12、drat-trim 7） | 已验证 |
| internal 检查器（轻量子集） | 7/7 | C16 | `SUMMARY: 7 passed, 0 failed`，EXIT=0 | 已验证（部分） |
| internal 检查器（重/工业） | 12/12 | 本地窗口内未完成 | php_8_7×2 与 3 工业实例未本地校验 | 未验证 |
| drat-trim 通过 | 7/7 | 2026-12-10 本地复跑 | Windows + gcc 构建的 drat-trim，7/7 `s VERIFIED`，`SUMMARY: 7 passed, 0 failed, 5 skipped` | 已验证（`_build/graph-evidence/ADOPT-06/cert-drat-trim.log`） |
| 证书 CI 全绿 | 三 job 通过 | `certificates-watch.log` | 快照 in-progress | 未验证 |
| 进程包装器自检 | 5/5 | C13 | `PASS (5/5)`，EXIT=0 | 已验证（Windows） |
| 0.9.1 版本 | `0.9.1` | C1/C2/C3 | `moon.mod=0.9.1`；tag `v0.9.1→5b1e1cc` | 已验证 |

**0.9.1 发布事实**（由 REL-08 证据与本地复核交叉确认）：`moon.mod` `version = "0.9.1"`（C3）；annotated tag `v0.9.1` 指向 `5b1e1cc`（C2）；`release-watch.log` 记录 `v0.9.1 Release · 47512101465` `RELEASE_EXIT=0`；`publish.log` 记录打包 `soehi-quiescent-0.9.1.zip` 且 `Server status: 200 OK`；`registry-package-verify.log` 记录注册表缓存 zip `sha256: 761032fb4a885cd15473ba30d3d07e35bd1a61d9d83c461b852c2f16c7a0ddb9`、`moon.mod version line: ['version = "0.9.1"']`、`main const QUIESCENT_VERSION = "0.9.1"`。注册表 `latest = 0.9.1` 由发布任务（REL-08）确认，本审计未独立查询注册表 API，记为“由发布证据支持”。

---

## 7. 1.0 结论：**当前不可宣布 1.0 就绪**

五条判据中，嵌入性、可信性、可度量、可运维、可维护的**可复现数据面基本成立**，但存在以下**阻塞项**，任何一项未解除都不得对外宣布“1.0 就绪”。结论明确为：**否**。

| # | 阻塞项 | 类型 | 当前证据 | 解除条件 |
| --- | --- | --- | --- | --- |
| 1 | MoonBit 1.0 正式版未发布 | 外部工具链 | `moon version --all` 显示 `moonc v1.0.0-rc1+3c0520448`（候选/dev） | `moonc` 正式版发布且 CI 可切到正式版，`moon version --all` 无 `rc`/`dev` |
| 2 | mooncakes `major > 0` 发布策略 | 平台闸门 | `README.md:75`、`CHANGELOG.md:51` 记录 `1.0.0-rc1` 被 403 拒绝 | 平台放行 `major > 0` 或提供受控白名单；发布 `1.0.0` 成功 |
| 3 | Windows native release 测试驱动崩溃（OPS-05） | 编译器缺陷 | C12 默认 stable 工具链实测 `0xc0000005`，EXIT=127；固定 dev 工具链 `MOONBIT_INSTALL_DEV=1 /d/tmp/moon-dev/bin/moon.exe test --release --target native` 实测 `160/160 passed`，EXIT=0 | 默认工具链未满足（`moonc` 修复 `core Array[String].join` 后，`moon test --release --target native` 在 Windows `EXIT=0`）；固定 dev 工具链已验证 |
| 4 | 工业 solved 率低于参照 | 能力差距 | **已满足（2026-12-12，N19 采纳后）**：35/119（31 SAT / 4 UNSAT）、PAR-2 854.79s，均优于门槛（solved>=27、PAR-2<=928.98s），lost=0、timeout=0；`mdp-28-14-sat` 与 `mdp-28-16-sat` 已由 N19 位并行电路预解关闭（`_build/graph-evidence/N19/`），不改变数值门槛的达成 | 已满足；`mdp-28-14-sat` 已关闭；`mdp-28-14-unsat` 仍为 UNKNOWN（回退 CDCL） |
| 5 | 证书矩阵 CI 完成状态未确认 | 证据缺口 | **已解除（2026-12-05）**：Certificates run [47515684983](https://github.com/soehi/quiescent/actions/runs/47515684983) 的 `Linux / internal + drat-trim` 与 `Linux / industrial UNSAT matrix` 均 success | 已满足；保留 run id 作为证据 |
| 6 | POSIX 进程中断限制未实测 | 平台未验证 | 仅 Windows 5/5，POSIX 仅代码审查 | Linux/macOS 跑 `run_with_limits.py --self-test` 与中断用例通过 |

阻塞项 1、2 为**发布通道**条件，3、6 为**平台限制**，4 已于 2026-12-08 由 N12 采纳解除并于 2026-12-12 由 N19 刷新为 35/119、854.79s（数值门槛均满足；`mdp-28-14-sat` 与 `mdp-28-16-sat` 已关闭）；5 已于 2026-12-05 解除。在这些解除前，`0.9.1` 是正确的最新发布版本；1.0 应表述为“功能契约成熟、等待工具链正式版与发布通道，工业数值门槛已满足”。

---

## 8. 未验证项清单（不得视为通过）

- `drat-trim` 7/7 已于 2026-12-10 本地通过（Windows + gcc 构建，日志 `_build/graph-evidence/ADOPT-06/cert-drat-trim.log`；矩阵条数 12 已核实）。
- `internal` 检查器对 `php_8_7`（×2）与 3 个工业实例的校验未在本地完成（大证明/需联网缓存，未验证；本地仅 7/7 轻量子集通过）。
- 证书矩阵 CI（run `47511750839`）最终全绿（快照 in-progress，未验证）。
- POSIX（Linux/macOS）进程中断与 tree-kill（仅 Windows 5/5 实测，POSIX 未验证）。
- 注册表 `latest = 0.9.1` 的独立查询（依赖 REL-08 发布证据，未独立查询 API）。
- 119 报告的确定性重复（报告明示“单次运行未检验确定性”，未在本审计重跑 `check_determinism.py`）。
- 多实例“互不污染”的专门回归（存在实例共存用例，但无隔离断言，未完全验证）。

---

## 9. 证据文件索引

- `.graph/evidence/ADOPT-04/verify-facts.log`：C1–C15 全部命令与原始输出。
- `.graph/evidence/ADOPT-04/cert-internal-local.log`：本地 `internal` 检查器对 7 个轻量/边界证书用例的运行记录（`SUMMARY: 7 passed, 0 failed`）。
- `.graph/evidence/ADOPT-04/accept.log`、`diff.patch`：由规划代理预留的验收与差异记录。
- `.graph/evidence/REL-08/`：`accept.log`、`publish.log`、`registry-package-verify.log`、`release-watch.log`、`ci-watch.log`、`certificates-watch.log`、`test-native-release.log`、`test-native-release-baseline-no-main-test.log` 等发布期证据。
- `_build/audit-20261203/ops05-dev-test.log`：固定 dev 工具链 Windows release native 复验日志（此前 151/151；2026-12-10 复跑测试集增至 160/160）。
- `_build/graph-evidence/ADOPT-06/cert-drat-trim.log`：2026-12-10 Windows + gcc 构建 drat-trim 本地矩阵日志（7/7 `s VERIFIED`，5 skipped）。

# quiescent

[![CI](https://github.com/soehi/quiescent/actions/workflows/ci.yml/badge.svg)](https://github.com/soehi/quiescent/actions/workflows/ci.yml) [![Mooncakes](https://img.shields.io/badge/mooncakes-soehi%2Fquiescent-2563eb)](https://mooncakes.io/docs/soehi/quiescent)

**MoonBit 实现的确定性 CDCL SAT 求解器**，`moonc >= v1.0.0-rc1（CI 安装 latest）`，Apache-2.0，当前版本 `0.9.2`。

- 核心：watched-literal 传播、first-UIP 冲突分析、递归子句最小化、VSIDS 二叉最大堆、LBD 学习库精简、Luby + LBD 窗口重启、结构化学习子句轨迹。
- 输入输出：DIMACS CNF 解析与序列化，带行列/字节偏移诊断。
- 组合编码：CNF builder、9×9 数独、N 皇后。
- 假设求解：`solve_with_assumptions` 返回导致 UNSAT 的假设子集。
- 增量求解：`Solver` 跨调用保留根层 trail、watch、学习子句、VSIDS 活动度与相位，支持追加子句、假设与重置；`max_learnts` 是条数精简目标。1.0 判据与里程碑见 [docs/ROADMAP.md](docs/ROADMAP.md)。
- 预处理：默认 proof-safe 根层单元传播；`--bounded-preprocess` 启用有界 self-subsuming 与变量消去（不生成证书）；`--inprocessing` 开启搜索期 proof-safe 学习子句化简（默认关闭）。
- CLI：`solve`、`sudoku`、`queens`、`encode`；`solve` 支持 `--budget`、`--timeout-ms`、`--max-learnts`、`--hard-max-learnts`、`--inprocessing`、`--bounded-preprocess`、`--proof`、`--drup`、`--json`。
- 当前源码支持流式 DRUP 证书。`solve --drup` 将证书写到标准输出，可用独立检查器对原始 CNF 验证。
- 正确性覆盖两变量公式穷举、20,000 组固定种子公式差分、2,000 组假设核心差分、80 组 18 步增量序列差分，以及 release CLI 与证书验收；native 160 项、wasm-gc release 与 js 各 158 项测试（0.4.0 发布时为 120；当前源码含 EMA、硬上限、inprocessing、证书、错误分类、API 覆盖与 CLI 版本同源回归，其中 CLI 版本回归只在 native 目标运行）。

完整说明见 [README.mbt.md](README.mbt.md)，架构见 [ARCHITECTURE.md](ARCHITECTURE.md)，实测输出见 [docs/GALLERY.md](docs/GALLERY.md)，基准见 [docs/BENCHMARKS.md](docs/BENCHMARKS.md)、[公开实例报告（SATLIB DIMACS）](docs/PUBLIC-BENCHMARKS.md) 与 [公开实例报告（SAT Competition 工业/应用赛道）](docs/PUBLIC-BENCHMARKS-INDUSTRIAL.md)，增量对照见 [docs/INCREMENTAL-BENCHMARK.md](docs/INCREMENTAL-BENCHMARK.md)，演示步骤见 [docs/DEMO.md](docs/DEMO.md)，样例见 [examples/README.md](examples/README.md)。

## 安装

从 mooncakes 安装 0.9.2：

```bash
moon add soehi/quiescent@0.9.2
```

在消费包的 `moon.pkg` 中加入 `import { "soehi/quiescent/src" }`，然后最小用法如下：

```moonbit
fn check(cnf : String) -> Unit raise {
  let clauses = @src.parse_dimacs(cnf)
  let (result, stats) = @src.solve_without_proof(clauses)
  match result {
    @src.Sat(model) =>
      if @src.satisfies(clauses, model) {
        println("SAT: \{model.length()} assignments")
      } else {
        raise Failure("model check failed")
      }
    @src.Unsat => println("UNSAT after \{stats.conflicts} conflicts")
    @src.Unknown(reason) => println("UNKNOWN: \{reason}")
  }
}
```

`check("p cnf 1 1\n1 0\n")` 应打印 SAT 行，`check("p cnf 1 2\n1 0\n-1 0\n")` 应打印 UNSAT 行。干净消费项目的 SAT/UNSAT 演练见 [scripts/quickstart_consumer.sh](scripts/quickstart_consumer.sh)。

```bash
moon run cmd/main -- queens 4
moon run cmd/main -- solve examples/formula.cnf
moon test
```

`--proof` 用于观察学习过程，`--drup` 用于独立验证 UNSAT。证书验收命令见 [演示文档](docs/DEMO.md)。

## 性能边界与非目标

quiescent 是教学与研究工具，**不是商业或工业 SAT 求解器，也不参与工业吞吐竞赛**。以下边界是结论的一部分：

- **单线程、顺序求解**：不利用多核或 GPU，未实现并行搜索。
- **无后台 inprocessing**：预处理只在每次求解入口内做有界化简；搜索期 proof-safe 学习子句化简默认关闭，`--inprocessing` 开启后也只在决策层 0 的周期点同步执行；增量求解仅在同一进程内复用学习库，没有后台预处理或并行工作线程。
- **预算语义**：`budget` 是冲突预算，预算耗尽返回 `Unknown`；`deadline` / `--timeout-ms` 是尽力而为的墙钟上限，检查会节流，不保证硬实时到毫秒。
- **公开实例口径**：任何公开实例结果都必须连同**机器**、MoonBit **工具链**、冲突**预算**与 **PAR-2** 口径一起解读，且链接到下方两份报告；脱离这些字段的单独数字不构成性能结论。
  - SATLIB DIMACS 50 例：[docs/PUBLIC-BENCHMARKS.md](docs/PUBLIC-BENCHMARKS.md)
  - SAT Competition 工业/应用赛道 52 例：[docs/PUBLIC-BENCHMARKS-INDUSTRIAL.md](docs/PUBLIC-BENCHMARKS-INDUSTRIAL.md)
- **不声明未实测指标**：不声明任何未经实测的速度、吞吐、可扩展性或与商业求解器的对比结论。

性能实验应固定 MoonBit 版本、构建目标、release/debug 模式、输入文件与冲突预算，并记录 `Statistics` 和运行环境。

## 已知限制（0.9.2）

- **OPS-05 编译器崩溃**：`moonc v1.0.0-rc1+3c0520448` 的 core `Array[String][:].join` 在 native release 下遇到单元素数组会崩溃，`moon test --release --target native` 的测试驱动以 `0xC0000005` 退出。属编译器/标准库外部阻塞，release CLI 与可执行程序不受影响。
- **PERF-05 / PERF-06 已纳入**本版本（分别为搜索期 proof-safe inprocessing 与学习库硬上限）；**PERF-07 的大实例吞吐优化为 no-change**；0.9.2 合入扁平子句存储、学习库分族与确定性局部搜索预解后，119 固定集 solved 为 33/119（29 SAT / 4 UNSAT）、PAR-2 873.99s、`lost=0`、`timeout=0`；数字与命令见 [1.0 审计](docs/RELEASE-1.0-AUDIT.md)，MiniSat22 的历史参照为 27/119。
- **搜索期 inprocessing 不降低冲突**：`--inprocessing` 只删除永久满足或重言的学习子句，实测不改变 UNKNOWN 判定。
- **1.0.0 未发布**：等待 MoonBit 1.0 正式版与 OPS-05 修复。`1.0.0-rc1` 曾被 mooncakes 的 `major > 0` 平台闸门以 403 拒绝，故 1.0 之前的最后一个版本为 `0.9.2`。

## 版本与 API 兼容政策（SemVer）

公开 API 指 `moon info` 为 `soehi/quiescent/src` 生成的 `src/pkg.generated.mbti` 中的全部 `pub` 符号与完整签名。可提交的冻结快照为 [docs/api-baseline.txt](docs/api-baseline.txt)，由 `scripts/check_api.py` 对照，并作为 CI 门禁。

- **1.x 兼容承诺**：不删除公开符号，不修改公开签名，不改变既有语义。结论、模型可复核性、统计语义与错误分类属于公开契约。
- **弃用**：公开符号标记弃用后至少保留一个 minor 周期，并在文档与 [CHANGELOG.md](CHANGELOG.md) 中给出替代入口；只有新的 major 版本才允许移除。
- **版本号**：新增 API 为 minor，向后兼容的修复、文档与性能改进为 patch；破坏性变更只能出现在新的 major（0.x 阶段为新的 minor）。
- **0.x 阶段**：允许破坏性变更，但每次破坏性变更必须写入 [CHANGELOG.md](CHANGELOG.md) 对应版本条目，并同步更新 API 基线。当前版本 `0.9.2`。
- **CI 门禁**：CI 执行 `moon info && python -I -B scripts/check_api.py --check`；当前公开面与基线出现新增、删除或签名变化时构建失败。

本地校验与维护命令：

```bash
python -I -B scripts/check_api.py --check           # 默认行为，对照基线
python -I -B scripts/check_api.py --update          # 有意变更后接受当前公开面
python -I -B scripts/check_api.py --baseline PATH   # 对照指定基线文件
python -I -B scripts/check_api.py --skip-generate   # 复用已有 mbti，不执行 moon info
```

有意变更公开 API 时，先改源码，再运行 `--update`，审阅 `docs/api-baseline.txt` 的 diff，并在 CHANGELOG 中记录；基线变更与源码变更放在同一个提交。

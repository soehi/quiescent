# quiescent

[![CI](https://github.com/soehi/quiescent/actions/workflows/ci.yml/badge.svg)](https://github.com/soehi/quiescent/actions/workflows/ci.yml) [![Mooncakes](https://img.shields.io/badge/mooncakes-soehi%2Fquiescent-2563eb)](https://mooncakes.io/docs/soehi/quiescent)

**MoonBit 实现的确定性 CDCL SAT 求解器**，`moonc >= v1.0.0-rc1（CI 安装 latest）`，Apache-2.0，当前版本 `0.4.0`。

- 核心：watched-literal 传播、first-UIP 冲突分析、递归子句最小化、VSIDS 二叉最大堆、LBD 学习库精简、Luby + LBD 窗口重启、结构化学习子句轨迹。
- 输入输出：DIMACS CNF 解析与序列化，带行列/字节偏移诊断。
- 组合编码：CNF builder、9×9 数独、N 皇后。
- 假设求解：`solve_with_assumptions` 返回导致 UNSAT 的假设子集。
- 增量求解：`Solver` 跨调用保留根层 trail、watch、学习子句、VSIDS 活动度与相位，支持追加子句、假设与重置；`max_learnts` 是条数精简目标。1.0 判据与里程碑见 [docs/ROADMAP.md](docs/ROADMAP.md)。
- 预处理：默认 proof-safe 根层单元传播；`--bounded-preprocess` 启用有界 self-subsuming 与变量消去（不生成证书）。
- CLI：`solve`、`sudoku`、`queens`、`encode`；`solve` 支持 `--budget`、`--timeout-ms`、`--max-learnts`、`--bounded-preprocess`、`--proof`、`--drup`、`--json`。
- 当前源码支持流式 DRUP 证书。`solve --drup` 将证书写到标准输出，可用独立检查器对原始 CNF 验证。
- 正确性覆盖两变量公式穷举、20,000 组固定种子公式差分、2,000 组假设核心差分、80 组 18 步增量序列差分，以及 release CLI 与证书验收；三目标共 120 项测试。

完整说明见 [README.mbt.md](README.mbt.md)，架构见 [ARCHITECTURE.md](ARCHITECTURE.md)，实测输出见 [docs/GALLERY.md](docs/GALLERY.md)，基准见 [docs/BENCHMARKS.md](docs/BENCHMARKS.md) 与 [公开实例报告](docs/PUBLIC-BENCHMARKS.md)，增量对照见 [docs/INCREMENTAL-BENCHMARK.md](docs/INCREMENTAL-BENCHMARK.md)，演示步骤见 [docs/DEMO.md](docs/DEMO.md)，样例见 [examples/README.md](examples/README.md)。

```bash
moon run cmd/main -- queens 4
moon run cmd/main -- solve examples/formula.cnf
moon test
```

`--proof` 用于观察学习过程，`--drup` 用于独立验证 UNSAT。证书验收命令见 [演示文档](docs/DEMO.md)。

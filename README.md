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

## 安装

从 mooncakes 安装 0.4.0：

```bash
moon add soehi/quiescent@0.4.0
```

在消费包的 `moon.pkg` 中加入 `import { "soehi/quiescent/src" }`，然后最小用法如下：

```moonbit
fn check(cnf : String) -> Unit raise {
  let clauses = @src.parse_dimacs(cnf)
  let (result, stats) = @src.solve_without_proof(clauses)
  match result {
    @src.Sat(model) => println("SAT: \{model.length()} assignments")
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

## 版本与 API 兼容政策（SemVer）

公开 API 指 `moon info` 为 `soehi/quiescent/src` 生成的 `src/pkg.generated.mbti` 中的全部 `pub` 符号与完整签名。可提交的冻结快照为 [docs/api-baseline.txt](docs/api-baseline.txt)，由 `scripts/check_api.py` 对照，并作为 CI 门禁。

- **1.x 兼容承诺**：不删除公开符号，不修改公开签名，不改变既有语义。结论、模型可复核性、统计语义与错误分类属于公开契约。
- **弃用**：公开符号标记弃用后至少保留一个 minor 周期，并在文档与 [CHANGELOG.md](CHANGELOG.md) 中给出替代入口；只有新的 major 版本才允许移除。
- **版本号**：新增 API 为 minor，向后兼容的修复、文档与性能改进为 patch；破坏性变更只能出现在新的 major（0.x 阶段为新的 minor）。
- **0.x 阶段**：允许破坏性变更，但每次破坏性变更必须写入 [CHANGELOG.md](CHANGELOG.md) 对应版本条目，并同步更新 API 基线。当前版本 `0.4.0`。
- **CI 门禁**：CI 执行 `moon info && python -I -B scripts/check_api.py --check`；当前公开面与基线出现新增、删除或签名变化时构建失败。

本地校验与维护命令：

```bash
python -I -B scripts/check_api.py --check           # 默认行为，对照基线
python -I -B scripts/check_api.py --update          # 有意变更后接受当前公开面
python -I -B scripts/check_api.py --baseline PATH   # 对照指定基线文件
python -I -B scripts/check_api.py --skip-generate   # 复用已有 mbti，不执行 moon info
```

有意变更公开 API 时，先改源码，再运行 `--update`，审阅 `docs/api-baseline.txt` 的 diff，并在 CHANGELOG 中记录；基线变更与源码变更放在同一个提交。

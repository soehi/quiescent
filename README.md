# quiescent

[![CI](https://github.com/soehi/quiescent/actions/workflows/ci.yml/badge.svg)](https://github.com/soehi/quiescent/actions/workflows/ci.yml) [![Mooncakes](https://img.shields.io/badge/mooncakes-soehi%2Fquiescent-2563eb)](https://mooncakes.io/docs/soehi/quiescent)

**MoonBit 实现的确定性 CDCL SAT 求解器**，`moonc >= v1.0.0-rc1（CI 安装 latest）`，Apache-2.0。

- 核心：watched-literal 传播、first-UIP 冲突分析、VSIDS、Luby restart、结构化学习子句轨迹。
- 输入输出：DIMACS CNF 解析与序列化，带行列/字节偏移诊断。
- 组合编码：CNF builder、9×9 数独、N 皇后。
- CLI：`solve`、`sudoku`、`queens`、`encode`。
- 质量：跨平台 CI，穷举 2 变量公式子集与 20,000 个确定性随机公式对暴力枚举。

完整说明见 [README.mbt.md](README.mbt.md)，实测输出见 [docs/GALLERY.md](docs/GALLERY.md)，演示步骤见 [docs/DEMO.md](docs/DEMO.md)，样例见 [examples/README.md](examples/README.md)。

```bash
moon run cmd/main -- queens 4
moon run cmd/main -- solve examples/formula.cnf
moon test
```

`ProofStep` 是教学用结构化轨迹，不是 DRUP/DRAT 证书。顺序求解器不替代工业 SAT 求解器，不声明未实测性能。

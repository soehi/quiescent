# 示例输入

本目录保存可复现演示所用的最小输入。所有文件都是文本，可直接查看和修改。

| 文件 | 内容 | 用途 |
| --- | --- | --- |
| `solved.sudoku` | 已解答数独 | 验证数独解析、编码、求解与模型输出 |
| `queens.txt` | N 皇后参数 `8` | 验证 N 皇后编码与 CLI 参数读取 |
| `formula.cnf` | 不可满足的两变量 DIMACS CNF | 验证解析、UNSAT、统计与 proof trace |
| `formula_sat.cnf` | 可满足的两变量 DIMACS CNF | 验证 SAT 模型与退出码 |
| `unsat.sudoku` | 含冲突给定的数独 | 验证不可满足编码 |
| `bench/random_3sat_100_426_seed12345.cnf` | 固定种子随机 3-SAT（100 变量、426 子句） | 确定性基准 |
| `bench/php_7_6.cnf` | 鸽巢原理 PHP(7,6) | UNSAT 与学习库删除基准 |

`bench/` 下的文件由固定种子脚本生成，生成方式与实测统计见 [docs/BENCHMARKS.md](../docs/BENCHMARKS.md)。

## 运行

在仓库根目录执行：

```bash
moon run cmd/main -- solve --budget 100000 --proof examples/formula.cnf
moon run cmd/main -- sudoku examples/solved.sudoku
moon run cmd/main -- queens 8
moon run cmd/main -- solve --budget 100000 examples/bench/random_3sat_100_426_seed12345.cnf
moon run cmd/main -- solve --budget 100000 examples/bench/php_7_6.cnf
moon run cmd/main -- encode sudoku examples/solved.sudoku > sudoku.cnf
```

`moon run` 会透传 CLI 的 SAT=10 / UNSAT=20 退出码。完整可复现步骤见 [docs/DEMO.md](../docs/DEMO.md)。

## DIMACS 格式

`formula.cnf` 使用标准 DIMACS 约定：

- `c` 开头为注释；
- `p cnf <variables> <clauses>` 声明变量数与子句数；
- 每行一个子句，以 `0` 结束；
- 正整数表示正文字，负整数表示负文字。

示例公式为 `x1 ∧ (x1 ∨ x2) ∧ (¬x1 ∨ x2) ∧ (¬x2)`，不可满足。具体求解统计以实际运行输出为准。

## 确定性说明

固定 MoonBit 版本、输入和预算后重复运行，应得到相同结果、统计与学习子句轨迹。示例用于教学和调试，不是性能基准，也不用于证明工业级可扩展性。

# 可复现成果

以下输出记录自 quiescent 0.4.0。当前版本间的对照结果见 [BENCHMARKS.md](BENCHMARKS.md)。

以下命令在 `moon 0.1.20261126`、`moonc v1.0.0-rc1+3c0520448`、Windows 11、`--target native`（debug）下实际运行。`c stats` 行在同一工具链上重复运行一致；`c memory peak_rss_kb=` 来自操作系统，随机器与进程基线变化，不属于确定性统计。统计字段含义见 [BENCHMARKS.md](BENCHMARKS.md)：`learnt` 是累计学习子句数，`deleted` 是学习库累计删除数，`peak_learnt` 是学习库瞬时峰值。

## 8 皇后

```text
$ moon run cmd/main -- queens 8
Q . . . . . . .
. . . . . Q . .
. . . . . . . Q
. . Q . . . . .
. . . . . . Q .
. . . Q . . . .
. Q . . . . . .
. . . . Q . . .
c stats decisions=28 propagations=48 conflicts=18 restarts=0 learnt=18 deleted=0 peak_learnt=18 preprocessed_clauses=0 preprocessed_literals=0 eliminated_variables=0
c memory peak_rss_kb=7468
```

退出码 10（SAT）。模型由测试独立校验：每行恰有一个皇后、每列与两条对角线无冲突。

## 10 皇后

```text
$ moon run cmd/main -- queens 10
Q . . . . . . . . .
. . Q . . . . . . .
. . . . . . . . Q .
. . . . . . Q . . .
. . . . . . . . . Q
. . . Q . . . . . .
. Q . . . . . . . .
. . . . Q . . . . .
. . . . . . . Q . .
. . . . . Q . . . .
c stats decisions=20 propagations=32 conflicts=10 restarts=0 learnt=10 deleted=0 peak_learnt=10 preprocessed_clauses=0 preprocessed_literals=0 eliminated_variables=0
c memory peak_rss_kb=7544
```

退出码 10（SAT）。

## 12 皇后

```text
$ moon run cmd/main -- queens 12
Q . . . . . . . . . . .
. . Q . . . . . . . . .
. . . . Q . . . . . . .
. . . . . . . Q . . . .
. . . . . . . . . Q . .
. . . . . . . . . . . Q
. . . . . Q . . . . . .
. . . . . . . . . . Q .
. Q . . . . . . . . . .
. . . . . . Q . . . . .
. . . . . . . . Q . . .
. . . Q . . . . . . . .
c stats decisions=28 propagations=48 conflicts=18 restarts=0 learnt=18 deleted=0 peak_learnt=18 preprocessed_clauses=0 preprocessed_literals=0 eliminated_variables=0
c memory peak_rss_kb=7604
```

退出码 10（SAT）。

## 数独

```text
$ moon run cmd/main -- sudoku examples/solved.sudoku
5 3 4 6 7 8 9 1 2
6 7 2 1 9 5 3 4 8
1 9 8 3 4 2 5 6 7
8 5 9 7 6 1 4 2 3
4 2 6 8 5 3 7 9 1
7 1 3 9 2 4 8 5 6
9 6 1 5 3 7 2 8 4
2 8 7 4 1 9 6 3 5
3 4 5 2 8 6 1 7 9
c stats decisions=0 propagations=2 conflicts=0 restarts=0 learnt=0 deleted=0 peak_learnt=0 preprocessed_clauses=12069 preprocessed_literals=26325 eliminated_variables=0
c memory peak_rss_kb=7848
```

退出码 10（SAT）。该实例由预处理、单位传播与已给数字直接确定。

## UNSAT 公式

`examples/formula.cnf`：`(x1) ∧ (x1∨x2) ∧ (¬x1∨x2) ∧ (¬x2)`。

```text
$ moon run cmd/main -- solve examples/formula.cnf
UNSAT
c stats decisions=0 propagations=0 conflicts=1 restarts=0 learnt=0 deleted=0 peak_learnt=0 preprocessed_clauses=4 preprocessed_literals=6 eliminated_variables=0 max_learnts=20000
c memory peak_rss_kb=7412
```

退出码 20（UNSAT）。预处理在根层完成化简，传播计数为 0。

## SAT 公式

`examples/formula_sat.cnf`：`(x1∨x2) ∧ (¬x1∨x2) ∧ (¬x2∨¬x1)`。

```text
$ moon run cmd/main -- solve examples/formula_sat.cnf
SAT
v -1 2 0
c stats decisions=1 propagations=4 conflicts=1 restarts=0 learnt=1 deleted=0 peak_learnt=1 preprocessed_clauses=0 preprocessed_literals=0 eliminated_variables=0 max_learnts=20000
c memory peak_rss_kb=7456
```

退出码 10（SAT）。模型 `x1=false, x2=true` 满足全部子句。

## 固定种子随机 3-SAT（100 变量 / 426 子句）

输入文件 `examples/bench/random_3sat_100_426_seed12345.cnf`，生成方式见 [BENCHMARKS.md](BENCHMARKS.md)。

```text
$ moon run cmd/main -- solve examples/bench/random_3sat_100_426_seed12345.cnf --quiet
v -1 -2 -3 -4 5 6 -7 8 9 10 11 -12 13 14 15 -16 -17 -18 19 -20 -21 22 -23 -24 25 26 27 -28 29 -30 31 -32 -33 34 -35 36 -37 -38 39 40 41 42 43 44 -45 -46 -47 48 49 -50 51 -52 -53 54 -55 -56 57 -58 59 -60 61 -62 63 64 -65 66 67 -68 69 -70 71 72 -73 74 -75 76 77 -78 79 80 -81 -82 -83 -84 85 -86 87 88 89 90 91 92 -93 -94 95 -96 -97 -98 -99 -100 0
c stats decisions=290 propagations=513 conflicts=221 restarts=2 learnt=221 deleted=0 peak_learnt=221 preprocessed_clauses=0 preprocessed_literals=0 eliminated_variables=0
c memory peak_rss_kb=7496
```

退出码 10（SAT）。模型由求解器输出，测试中另有随机公式差分校验。

## PHP(7,6)：UNSAT 实例

鸽巢原理 `PHP(7,6)`（7 只鸽子、6 个洞）是 UNSAT 实例。0.4.0 在该实例上的冲突数为 641；本次运行没有可删除的高 LBD 学习子句，因此 `deleted=0`。学习库精简与删除路径由 PHP(8,7) 回归测试及其他 UNSAT 实例覆盖，基准数据见 [BENCHMARKS.md](BENCHMARKS.md)。

```text
$ moon run cmd/main -- solve examples/bench/php_7_6.cnf --quiet
c stats decisions=783 propagations=1425 conflicts=641 restarts=4 learnt=640 deleted=0 peak_learnt=640 preprocessed_clauses=0 preprocessed_literals=0 eliminated_variables=0
c memory peak_rss_kb=7476
```

退出码 20（UNSAT）。`learnt - deleted = 640` 是求解结束时仍存活的累计学习子句数（不含原始子句）。

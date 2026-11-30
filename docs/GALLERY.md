# 可复现成果

以下命令在 `moonc v1.0.0-rc1+3c0520448`、Windows 11、`--target native --release` 下实际运行，输出固定。

## 8 皇后

```text
$ moon run --target native cmd/main -- queens 8
. . . Q . . . .
Q . . . . . . .
. . . . Q . . .
. . . . . . . Q
. . . . . Q . .
. . Q . . . . .
. . . . . . Q .
. Q . . . . . .
c stats decisions=106 propagations=208 conflicts=100 restarts=1 learnt=100
```

退出码 10（SAT）。

## 数独

```text
$ moon run --target native cmd/main -- sudoku examples/solved.sudoku
5 3 4 6 7 8 9 1 2
6 7 2 1 9 5 3 4 8
1 9 8 3 4 2 5 6 7
8 5 9 7 6 1 4 2 3
4 2 6 8 5 3 7 9 1
7 1 3 9 2 4 8 5 6
9 6 1 5 3 7 2 8 4
2 8 7 4 1 9 6 3 5
3 4 5 2 8 6 1 7 9
c stats decisions=0 propagations=2 conflicts=0 restarts=0 learnt=0
```

退出码 10（SAT）。

## DIMACS UNSAT 与退出码

```text
$ moon run --target native cmd/main -- solve examples/formula.cnf
UNSAT
c stats decisions=0 propagations=1 conflicts=1 restarts=0 learnt=0
$ echo $?
20
```

## 验证矩阵

- `moon check --deny-warn`：0 error / 0 warning。
- `moon test --target native`：39/39。
- `moon test --target wasm-gc --release`：39/39。
- 穷举 2 变量全部非空子句集合；20,000 个固定种子随机公式对暴力枚举。

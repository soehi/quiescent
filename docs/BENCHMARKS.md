# 实测基准

本文只记录 quiescent 自身的实测数据，用于版本间前后对比；**不与商业/工业 SAT 求解器比较，不声明工业级性能**。

## 1. 固定环境

| 项目 | 值 |
| --- | --- |
| 操作系统 | Windows 11 Home China 10.0.26100 |
| CPU | Intel(R) Core(TM) i7-14650HX |
| 内存 | 16 GB |
| MoonBit | moon 0.1.20261126（ccd306a） |
| 编译器 | moonc v1.0.0-rc1+3c0520448（2026-11-26） |
| 目标 | native |
| 构建模式 | **debug**（`moon build`；`moon run cmd/main` 默认） |
| 项目版本 | 0.2.0 |
| 时钟 | Python 3.13 `time.perf_counter()`，进程墙钟，含约 10–20 ms 进程启动 |

### 关于 release

`moon build --target native --release` 在本环境构建成功，但生成的 `main.exe` 启动即段错误（`0xC0000005`）。该现象在 0.1.3 的 HEAD 基线副本上同样复现，属于当前 Windows + moonc 原生运行时的问题，与本版本算法改动无关。因此本文耗时一律使用 **native debug**。`moon test --target wasm-gc --release` 正常通过。

## 2. 方法

- 使用 `moon build` 生成 debug 二进制：`_build/native/debug/build/cmd/main/main.exe`。
- 每个用例运行 5 次，记录进程墙钟的中位数；统计数字在 5 次运行中完全一致（确定性）。
- 耗时包含进程启动与输入解析，小实例主要受启动开销影响，不应据此推断求解器吞吐。
- `propagations` 是传播轮次调用数，不是蕴含文字数。
- `learnt` 是累计学习子句数，`deleted` 是学习库累计删除数，存活学习子句为 `learnt - deleted`。

## 3. 结果

| 用例 | 命令参数 | 结果 | decisions | propagations | conflicts | restarts | learnt | deleted | 中位耗时 (ms) |
| --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 8 皇后 | `queens 8` | SAT | 25 | 40 | 13 | 0 | 13 | 0 | 19.25 |
| 10 皇后 | `queens 10` | SAT | 48 | 78 | 28 | 0 | 28 | 0 | 20.73 |
| 12 皇后 | `queens 12` | SAT | 45 | 75 | 28 | 0 | 28 | 0 | 22.65 |
| 数独 `examples/solved.sudoku` | `sudoku examples/solved.sudoku` | SAT | 0 | 2 | 0 | 0 | 0 | 0 | 37.51 |
| 随机 3-SAT 100v/426c seed=12345 | `solve examples/bench/random_3sat_100_426_seed12345.cnf` | SAT | 325 | 535 | 208 | 2 | 208 | 0 | 28.68 |
| PHP(7,6) | `solve examples/bench/php_7_6.cnf` | UNSAT | 2572 | 4610 | 2037 | 11 | 2036 | 1355 | 110.91 |

完整命令（在仓库根目录）：

```bash
moon build
_build/native/debug/build/cmd/main/main.exe queens 8
_build/native/debug/build/cmd/main/main.exe queens 10
_build/native/debug/build/cmd/main/main.exe queens 12
_build/native/debug/build/cmd/main/main.exe sudoku examples/solved.sudoku
_build/native/debug/build/cmd/main/main.exe solve examples/bench/random_3sat_100_426_seed12345.cnf
_build/native/debug/build/cmd/main/main.exe solve examples/bench/php_7_6.cnf
```

CLI 退出码：SAT = 10，UNSAT = 20，Unknown = 1。

## 4. 版本内前后对比

以下均为同一环境、同一输入的实测记录，仅用于说明本版本改动的效果。

| 阶段 | 8 皇后统计 | 随机 3-SAT 100v/426c seed=12345 |
| --- | --- | --- |
| 0.1.3 HEAD 基线 | decisions=106 propagations=208 conflicts=100 restarts=1 learnt=100 | 冲突分析内部错误（“缺少蕴含原因”），无法给出结果 |
| 仅 VSIDS 堆化（边界修复前） | 与基线逐项相同 | 同上 |
| 0.2.0 最终 | decisions=25 propagations=40 conflicts=13 restarts=0 learnt=13 | decisions=325 propagations=535 conflicts=208 restarts=2，SAT |

说明：

- VSIDS 堆化保持“活动度大者优先、相等时编号小者优先”的原有总序，堆化当步未改变 8 皇后、数独、UNSAT 样例的模型与统计。
- 8 皇后从 106/100 降到 25/13 来自 `boundaries` 回溯截断修复，不是堆化带来的启发式变化；新模型由测试独立验证满足 8 皇后全部约束。
- 随机 3-SAT 在基线上会触发冲突分析内部错误；最终版本可稳定返回 SAT，模型由随机差分测试与子句校验覆盖。

## 5. 固定种子随机 3-SAT 生成方式

`examples/bench/random_3sat_100_426_seed12345.cnf` 由以下 Python 3 脚本生成（`random.Random(12345)`，与系统时间无关）：

```python
import random
rng = random.Random(12345)
n, m = 100, 426
lines = [f"p cnf {n} {m}"]
for _ in range(m):
    vs = rng.sample(range(1, n + 1), 3)
    lits = [v if rng.random() < 0.5 else -v for v in vs]
    lines.append(" ".join(map(str, lits)) + " 0")
with open("random_3sat_100_426_seed12345.cnf", "w", newline="\n") as f:
    f.write("\n".join(lines) + "\n")
```

子句与文字排列均确定；文件已随仓库提交，可直接复现统计。

## 6. PHP(7,6) 生成方式

鸽巢原理实例：7 只鸽子、6 个洞，UNSAT。变量 `x(p,h) = p*6 + h + 1`。

```python
def php(n):
    pigeons, holes = n + 1, n
    def var(p, h): return p * holes + h + 1
    clauses = []
    for p in range(pigeons):
        clauses.append([var(p, h) for h in range(holes)])
    for h in range(holes):
        for p in range(pigeons):
            for q in range(p + 1, pigeons):
                clauses.append([-var(p, h), -var(q, h)])
    return holes * pigeons, clauses

nv, cs = php(6)
with open("php_7_6.cnf", "w", newline="\n") as f:
    f.write(f"p cnf {nv} {len(cs)}\n")
    for c in cs:
        f.write(" ".join(map(str, c)) + " 0\n")
```

该实例用于触发学习库精简：`deleted=1355 > 0`，同时结果仍为 UNSAT，并由回归测试固定。

## 7. 限制

- 未做大规模基准（数千变量以上）、未测内存峰值。
- 未与 MiniSat、CaDiCaL、Kissat 等求解器做速度对比。
- debug 构建的绝对耗时不代表发布性能；版本间比较仅在相同构建模式下有效。
- 跨平台浮点活动度可能有极小差异，统计与模型不承诺跨平台逐位一致。

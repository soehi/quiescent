# SAT Competition 工业基准（119 个固定实例）

本文件由 `scripts/run_119_report.py` 调用 `scripts/bench_public.py` 生成。
实例集合：sat-competition-industrial-119。

## 0.9.2 复测后更新（2026-12-12）

- 候选：quiescent 0.9.2；N19 非证明路径位并行电路预解（XOR 检测 + GF(2) RREF + 门解码 + 64 路位并行，1s 上限、失败回退）合入。
- 运行时间：2026-12-12T10:54:42+08:00（`_build/graph-evidence/N19/full.json` 的 `environment.date`）。
- 命令：`python -I -B scripts/bench_public.py --manifest _build/graph-evidence/PERF-09/full.json --budget 100000 --timeout 5 --repetitions 1 --skip-minisat --json _build/graph-evidence/N19/full.json`
- 结果：solved 35/119（31 SAT / 4 UNSAT）、UNKNOWN=84、PAR-2 854.79 秒、lost=0、timeout=0、error=0、deterministic=35/35。
- 两个新增实例：`mdp-28-14-sat` SAT（463.4ms；5 次复核 525–563ms）、`mdp-28-16-sat` SAT（310.2ms）；其余 117 例状态与 33 解基线完全一致。
- 口径说明：`deterministic` 字段为单次运行口径（repetitions=1）；重复一致性由 `scripts/check_determinism.py` 对 `formula_sat.cnf`、`php_7_6.cnf`、`mdp-28-14-sat.cnf` 各 3 次验证一致（`_build/graph-evidence/N19/determinism.log`）。
- MiniSat22 的 27/119、928.98 秒来自 2026-12-02 更快的机器状态，仅作历史参照。
- 数据来源：`_build/graph-evidence/N19/full.json`；以下旧章节原样保留用于对照。

## 0.9.2 复测（运行 2026-12-08，文档 2026-12-09）

- 候选：quiescent 0.9.2；tag `v0.9.2`；release 提交 `37280f0`。
- CLI `--version`：`quiescent 0.9.2`；CLI SHA-256：`6902ed05a91c2ded855ce20a2652eedd82d530d7d95dbb1ca38a215f98873f6e`。
- 运行时间：2026-12-08T11:59:00+08:00（`_build/graph-evidence/N12/full.json` 的 `environment.date`）；本文档更新于 2026-12-09。
- 命令：`python -I -B scripts/bench_public.py --manifest _build/graph-evidence/PERF-09/full.json --budget 100000 --timeout 5 --repetitions 1 --skip-minisat --json _build/graph-evidence/N12/full.json`
- 结果：solved 33/119（29 SAT / 4 UNSAT）、PAR-2 873.99 秒、lost=0、timeout=0、deterministic=33/33；其余 86 例为 UNKNOWN。
- 口径说明：`deterministic` 字段为单次运行口径（repetitions=1），不代表重复运行一致性；N12 阶段已用 `scripts/check_determinism.py` 对 queen、countbitssrl016、AProVE09-05 各 3 次验证一致。
- MiniSat22 的 27/119、928.98 秒来自 2026-12-02 更快的机器状态，仅作历史参照，不与本次 0.9.2 数字直接比较。
- 数据来源：`_build/graph-evidence/N12/full.json`。

## v0.9.0-rc1 历史段（2026-12-02）

- 候选标签与提交：`v0.9.0-rc1` / `d533c482f56a9e06c7c4c7eb33394290847da2d5`
- CLI `--version`：`quiescent 0.9.0-rc1`；CLI SHA-256：`8adfc179068b7acaf75602b572d382cc41fcf2e30d3d127f0714472d92bbe7d5`
- 固定清单 SHA-256：`c57b82522a442e9fe1299c5f0c497d80ab23b9cfb76c41d97f36b72e6d0e68d2`
- 运行目录保留 `manifest.json`（绝对路径清单）、`raw-results.json` 与 `run-evidence.json`。
- MiniSat22：available（python-sat `1.9.dev25`）
- 单次运行未检验确定性。

- 日期：2026-12-02T22:30:07+08:00
- 机器：Windows 11 AMD64（Windows-11-10.0.26100-SP0）
- 工具链：`moon 0.1.20261126 (ccd306a 2026-11-26) / moonc v1.0.0-rc1+3c0520448 (2026-11-26) / moonrun 0.1.20261126 (ccd306a 2026-11-26)`
- Python：`3.13.15`；CLI：`_build/native/release/build/cmd/main/main.exe`
- 冲突预算：100000；timeout 档：5 秒；重复次数：1
- 命令：`python -I -B scripts/run_119_report.py --source _build/graph-evidence/PERF-08/rc1 --budget 100000 --repetitions 1 --timeout 5.0`
- quiescent 传入 `--budget` 和 `--timeout-ms`。墙钟从父进程启动 CLI 前计至子进程完成，包含 DIMACS 解析和 JSON 输出。RSS 取 CLI 输出的进程峰值。进程 watchdog 为档位加 5 秒，触发时墙钟按名义档位记录。
- MiniSat22 使用同机独立 Python 子进程，未设置冲突预算。Python 按 token 解析 DIMACS，解析单独计时，并容许跨行子句和缺末尾 `0` 的子句。`solve_limited` 以同档位定时中断，求解墙钟含启动定时器的开销，排除解析和 solver 初始化。进程 watchdog 为档位加 10 秒，进程超时或错误时记录的墙钟可为父进程经过时间。MiniSat22 未采集 RSS。
- 每档 SAT/UNSAT 计入墙钟，任一重复为 UNKNOWN、超时或错误时计 `2 × timeout`。MiniSat22 unavailable 行不计 PAR-2。缺失的实测字段用 `—` 或 `-` 表示，总冲突只累加已报告值。MiniSat22 worker 在读取统计失败时对已判定行沿用工具的零值回退。

## 覆盖与判定比例

| timeout 档 | 清单覆盖 | quiescent solved | MiniSat22 solved | MiniSat22 UNKNOWN | MiniSat22 超时 | MiniSat22 错误 | MiniSat22 unavailable | 双方均判定且一致 |
| --- | --- | --- | --- | ---: | ---: | ---: | ---: | ---: |
| 5s | 119/119 | 22/119（18.5%） | 27/119（22.7%） | 0 | 87 | 5 | 0 | 22/22 |

## 汇总

| timeout 档 | 实例 | SAT | UNSAT | UNKNOWN | 超时 | 错误 | 总冲突 | PAR-2 总和 (秒) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 5s | 119 | 19 | 3 | 96 | 1 | 0 | 4327948 | 980.13 |

顶层 `summary` 的计数、PAR-2 与总冲突取最大 timeout 档（5 秒）；各档明细保留在 `summary.by_timeout` 中。

### MiniSat22 对照

| timeout 档 | SAT | UNSAT | UNKNOWN | 超时/错误 | 总冲突 | PAR-2 总和 (秒) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 5s | 23 | 4 | 0 | 92 | 421901 | 928.98 |

## 赛道：application_2009

实例数：30；年份：2009。
本赛道汇总（timeout=5 秒）：SAT=2，UNSAT=0，UNKNOWN=27，超时=1，错误=0，总冲突=392745，PAR-2=283.57 秒。

| 实例 | 年份 | 期望 | timeout | 状态 | 退出码 | 冲突 | 传播 | 决策 | 墙钟中位 ms | RSS KB | PAR-2 ms | MiniSat22 | MiniSat22 冲突 | MiniSat22 墙钟 ms | MiniSat22 解析 ms |
| --- | --- | --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | ---: | ---: | ---: |
| 9dlx_vliw_at_b_iq1.used-as.sat04-717.cnf | 2009 | unknown | 5s | unknown | 1 | 4533 | 397750 | 393216 | 5092.7 | 8812 | 10000 | timeout | — | 5002.0 | 150.0 |
| 9dlx_vliw_at_b_iq2.used-as.sat04-343.cnf | 2009 | unknown | 5s | unknown | 1 | 1365 | 161110 | 159744 | 5164.1 | 9584 | 10000 | timeout | — | 5000.8 | 366.7 |
| 9dlx_vliw_at_b_iq3.used-as.sat04-344.cnf | 2009 | unknown | 5s | unknown | 1 | 542 | 98847 | 98304 | 5276.7 | 10112 | 10000 | timeout | — | 5000.0 | 636.3 |
| 9dlx_vliw_at_b_iq4.used-as.sat04-345.cnf | 2009 | unknown | 5s | unknown | 1 | 302 | 57647 | 57344 | 5406.0 | 10724 | 10000 | timeout | — | 5001.4 | 1090.3 |
| 9dlx_vliw_at_b_iq5.used-as.sat04-346.cnf | 2009 | unknown | 5s | unknown | 1 | 80 | 16465 | 16384 | 6051.6 | 12280 | 10000 | timeout | — | 5001.5 | 2440.3 |
| AProVE09-01.cnf | 2009 | unknown | 5s | sat | 10 | 160 | 53859 | 53697 | 2340.0 | 16752 | 2340 | sat | 732 | 45.7 | 199.0 |
| AProVE09-03.cnf | 2009 | unknown | 5s | sat | 10 | 534 | 13961 | 13425 | 1231.6 | 14056 | 1232 | sat | 598 | 83.2 | 104.1 |
| AProVE09-05.cnf | 2009 | unknown | 5s | unknown | 1 | 7937 | 25422 | 17484 | 5069.2 | 8516 | 10000 | sat | 6341 | 190.9 | 24.5 |
| AProVE09-06.cnf | 2009 | unknown | 5s | unknown | 1 | 3841 | 17143 | 13301 | 5456.6 | 8880 | 10000 | timeout | — | 5000.3 | 145.5 |
| AProVE09-07.cnf | 2009 | unknown | 5s | unknown | 1 | 7169 | 18088 | 10918 | 5037.1 | 8684 | 10000 | sat | 16771 | 1677.2 | 16.3 |
| countbitsarray02_32.cnf | 2009 | unknown | 5s | unknown | 1 | 44033 | 149323 | 105289 | 5044.2 | 8524 | 10000 | timeout | — | 5001.2 | 7.1 |
| countbitsarray08_32.cnf | 2009 | unknown | 5s | unknown | 1 | 22529 | 242065 | 219535 | 5053.7 | 8760 | 10000 | timeout | — | 5000.3 | 25.6 |
| countbitsarray32_32.cnf | 2009 | unknown | 5s | unknown | 1 | 6271 | 149632 | 143360 | 5189.1 | 8612 | 10000 | timeout | — | 5001.7 | 101.1 |
| countbitsrotate016.cnf | 2009 | unknown | 5s | unknown | 1 | 9985 | 20582 | 10596 | 5026.8 | 8644 | 10000 | timeout | — | 5000.9 | 4.1 |
| countbitsrotate032.cnf | 2009 | unknown | 5s | unknown | 1 | 2049 | 4410 | 2360 | 5600.6 | 8732 | 10000 | timeout | — | 5001.0 | 12.4 |
| countbitsrotate128.cnf | 2009 | unknown | 5s | timeout | - | - | - | - | 5000.0 | - | 10000 | timeout | — | 5001.9 | 219.9 |
| countbitssrl016.cnf | 2009 | unknown | 5s | unknown | 1 | 16385 | 47710 | 31324 | 5028.4 | 8516 | 10000 | unsat | 35699 | 2058.2 | 7.6 |
| countbitssrl032.cnf | 2009 | unknown | 5s | unknown | 1 | 6401 | 23935 | 17533 | 5089.9 | 9152 | 10000 | timeout | — | 5000.3 | 25.7 |
| countbitssrl128.cnf | 2009 | unknown | 5s | unknown | 1 | 58 | 4155 | 4096 | 6032.2 | 9792 | 10000 | timeout | — | 5001.0 | 528.7 |
| countbitswegner064.cnf | 2009 | unknown | 5s | unknown | 1 | 7937 | 59387 | 51449 | 5080.9 | 8336 | 10000 | timeout | — | 5001.3 | 33.3 |
| eq.atree.braun.10.unsat.cnf | 2009 | unsat | 5s | unknown | 1 | 35841 | 89525 | 53683 | 5058.7 | 8436 | 10000 | timeout | — | 5000.9 | 3.7 |
| eq.atree.braun.11.unsat.cnf | 2009 | unsat | 5s | unknown | 1 | 32769 | 85782 | 53012 | 5050.3 | 8244 | 10000 | timeout | — | 5000.0 | 3.6 |
| eq.atree.braun.12.unsat.cnf | 2009 | unsat | 5s | unknown | 1 | 33281 | 86863 | 53581 | 5035.9 | 8444 | 10000 | timeout | — | 5001.5 | 4.5 |
| eq.atree.braun.13.unsat.cnf | 2009 | unsat | 5s | unknown | 1 | 32001 | 88420 | 56418 | 5061.9 | 8384 | 10000 | error | — | 2579.8 | — |
| eq.atree.braun.8.unsat.cnf | 2009 | unsat | 5s | unknown | 1 | 41217 | 94169 | 52951 | 5031.9 | 8228 | 10000 | timeout | — | 5001.2 | 2.5 |
| goldb-heqc-alu4mul.cnf | 2009 | unknown | 5s | unknown | 1 | 10497 | 40744 | 30246 | 5178.1 | 8380 | 10000 | timeout | — | 4999.3 | 20.9 |
| goldb-heqc-dalumul.cnf | 2009 | unknown | 5s | unknown | 1 | 7169 | 136466 | 129296 | 5064.1 | 8808 | 10000 | timeout | — | 5000.4 | 36.1 |
| goldb-heqc-frg1mul.cnf | 2009 | unknown | 5s | unknown | 1 | 21505 | 112692 | 91186 | 5032.8 | 8196 | 10000 | timeout | — | 5002.5 | 12.8 |
| goldb-heqc-i10mul.cnf | 2009 | unknown | 5s | unknown | 1 | 8961 | 290150 | 281188 | 5062.0 | 8240 | 10000 | timeout | — | 5001.1 | 44.4 |
| goldb-heqc-term1mul.cnf | 2009 | unknown | 5s | unknown | 1 | 27393 | 114282 | 86888 | 5032.6 | 8312 | 10000 | timeout | — | 5000.0 | 12.9 |

## 赛道：application_2011

实例数：7；年份：2011。
本赛道汇总（timeout=5 秒）：SAT=0，UNSAT=1，UNKNOWN=6，超时=0，错误=0，总冲突=28563，PAR-2=64.56 秒。

| 实例 | 年份 | 期望 | timeout | 状态 | 退出码 | 冲突 | 传播 | 决策 | 墙钟中位 ms | RSS KB | PAR-2 ms | MiniSat22 | MiniSat22 冲突 | MiniSat22 墙钟 ms | MiniSat22 解析 ms |
| --- | --- | --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | ---: | ---: | ---: |
| IBM_FV_20002_13_rule_1_SAT_dat.k100.cnf | 2011 | sat | 5s | unknown | 1 | 2049 | 15052 | 13002 | 5384.6 | 8936 | 10000 | timeout | — | 5000.9 | 109.5 |
| IBM_FV_20002_13_rule_1_SAT_dat.k20.cnf | 2011 | sat | 5s | unknown | 1 | 6145 | 35625 | 29479 | 5212.8 | 8764 | 10000 | timeout | — | 5002.2 | 69.4 |
| IBM_FV_20002_13_rule_1_SAT_dat.k45.cnf | 2011 | sat | 5s | unknown | 1 | 5633 | 33870 | 28236 | 5225.9 | 8672 | 10000 | timeout | — | 5001.8 | 76.7 |
| IBM_FV_20002_13_rule_1_SAT_dat.k80.cnf | 2011 | sat | 5s | unknown | 1 | 4865 | 30445 | 25579 | 5115.1 | 8648 | 10000 | timeout | — | 5000.9 | 82.6 |
| hwmcc10-timeframe-expansion-k45-bc57sensorsp1-tseitin.cnf | 2011 | unknown | 5s | unsat | 20 | 954 | 8555 | 7600 | 4562.5 | 8660 | 4563 | unsat | 1066 | 136.8 | 82.1 |
| hwmcc10-timeframe-expansion-k45-bobsm5378d2-tseitin.cnf | 2011 | unknown | 5s | unknown | 1 | 2004 | 67541 | 65536 | 5161.5 | 8612 | 10000 | timeout | — | 5000.3 | 114.0 |
| hwmcc10-timeframe-expansion-k45-bobsmhdlc2-tseitin.cnf | 2011 | unknown | 5s | unknown | 1 | 6913 | 43158 | 36244 | 5236.6 | 8476 | 10000 | timeout | — | 5001.4 | 59.7 |

## 赛道：industrial_2005

实例数：15；年份：2005。
本赛道汇总（timeout=5 秒）：SAT=15，UNSAT=0，UNKNOWN=0，超时=0，错误=0，总冲突=2010，PAR-2=0.48 秒。

| 实例 | 年份 | 期望 | timeout | 状态 | 退出码 | 冲突 | 传播 | 决策 | 墙钟中位 ms | RSS KB | PAR-2 ms | MiniSat22 | MiniSat22 冲突 | MiniSat22 墙钟 ms | MiniSat22 解析 ms |
| --- | --- | --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | ---: | ---: | ---: |
| depots1_v01a.renamed-as.sat05-3946.cnf | 2005 | unknown | 5s | sat | 10 | 1 | 5 | 2 | 16.0 | 7872 | 16 | sat | 0 | 0.7 | 0.2 |
| depots1_v01i.renamed-as.sat05-3947.cnf | 2005 | unknown | 5s | sat | 10 | 2 | 10 | 6 | 14.1 | 7896 | 14 | sat | 2 | 0.6 | 0.6 |
| depots2_v01a.renamed-as.sat05-3948.cnf | 2005 | unknown | 5s | sat | 10 | 4 | 39 | 33 | 20.7 | 8208 | 21 | sat | 4 | 0.5 | 3.2 |
| driverlog1_v01a.renamed-as.sat05-3959.cnf | 2005 | unknown | 5s | sat | 10 | 0 | 17 | 15 | 16.2 | 7892 | 16 | sat | 0 | 1.1 | 0.5 |
| driverlog1_v01i.renamed-as.sat05-3960.cnf | 2005 | unknown | 5s | sat | 10 | 0 | 10 | 8 | 15.2 | 7856 | 15 | sat | 0 | 0.5 | 0.4 |
| driverlog2_v01a.renamed-as.sat05-3961.cnf | 2005 | unknown | 5s | sat | 10 | 92 | 564 | 470 | 37.9 | 8160 | 38 | sat | 57 | 1.1 | 6.7 |
| ferry10_v01a.renamed-as.sat05-3993.cnf | 2005 | unknown | 5s | sat | 10 | 990 | 5432 | 4440 | 138.7 | 8604 | 139 | sat | 0 | 1.0 | 13.9 |
| ferry5_v01i.renamed-as.sat05-3995.cnf | 2005 | unknown | 5s | sat | 10 | 728 | 3275 | 2545 | 46.5 | 8204 | 47 | sat | 1364 | 6.7 | 4.8 |
| ferry6_v01a.renamed-as.sat05-3998.cnf | 2005 | unknown | 5s | sat | 10 | 109 | 589 | 478 | 25.8 | 7972 | 26 | sat | 0 | 0.6 | 4.3 |
| rovers1_v01a.renamed-as.sat05-3975.cnf | 2005 | unknown | 5s | sat | 10 | 22 | 89 | 65 | 21.0 | 8152 | 21 | sat | 3 | 0.7 | 3.5 |
| rovers1_v01i.renamed-as.sat05-3976.cnf | 2005 | unknown | 5s | sat | 10 | 11 | 69 | 56 | 23.1 | 8040 | 23 | sat | 23 | 0.7 | 4.0 |
| rovers2_v01a.renamed-as.sat05-3977.cnf | 2005 | unknown | 5s | sat | 10 | 31 | 128 | 95 | 28.5 | 8168 | 29 | sat | 29 | 0.7 | 3.4 |
| satellite1_v01a.renamed-as.sat05-3985.cnf | 2005 | unknown | 5s | sat | 10 | 1 | 13 | 10 | 19.0 | 8036 | 19 | sat | 2 | 0.6 | 2.9 |
| satellite1_v01i.renamed-as.sat05-3986.cnf | 2005 | unknown | 5s | sat | 10 | 8 | 55 | 45 | 23.5 | 8180 | 23 | sat | 9 | 0.5 | 4.9 |
| satellite2_v01a.renamed-as.sat05-3987.cnf | 2005 | unknown | 5s | sat | 10 | 11 | 79 | 66 | 33.3 | 8256 | 33 | sat | 15 | 0.6 | 6.8 |

## 赛道：main_2018

实例数：10；年份：2018。
本赛道汇总（timeout=5 秒）：SAT=0，UNSAT=0，UNKNOWN=10，超时=0，错误=0，总冲突=949575，PAR-2=100.00 秒。

| 实例 | 年份 | 期望 | timeout | 状态 | 退出码 | 冲突 | 传播 | 决策 | 墙钟中位 ms | RSS KB | PAR-2 ms | MiniSat22 | MiniSat22 冲突 | MiniSat22 墙钟 ms | MiniSat22 解析 ms |
| --- | --- | --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | ---: | ---: | ---: |
| 20180321_140826713_p_cnf_320_1120.cnf | 2018 | unknown | 5s | unknown | 1 | 94977 | 217580 | 122602 | 5051.7 | 8800 | 10000 | timeout | — | 5000.9 | 0.8 |
| 20180321_140833987_p_cnf_320_1120.cnf | 2018 | unknown | 5s | unknown | 1 | 95233 | 217861 | 122627 | 5039.3 | 8552 | 10000 | timeout | — | 5001.1 | 0.8 |
| 20180322_164241842_p_cnf_320_1120.cnf | 2018 | unknown | 5s | unknown | 1 | 93441 | 214366 | 120924 | 5043.9 | 8692 | 10000 | timeout | — | 5001.4 | 0.8 |
| 20180322_164245263_p_cnf_320_1120.cnf | 2018 | unknown | 5s | unknown | 1 | 88065 | 202159 | 114093 | 5033.6 | 8544 | 10000 | timeout | — | 5001.3 | 1.1 |
| a_rphp035_05.cnf | 2018 | unknown | 5s | unknown | 1 | 100001 | 1753360 | 1653358 | 3818.8 | 8252 | 10000 | timeout | — | 5001.0 | 4.2 |
| a_rphp045_05.cnf | 2018 | unknown | 5s | unknown | 1 | 86206 | 2740415 | 2654208 | 5036.9 | 8420 | 10000 | timeout | — | 5001.3 | 5.8 |
| gto_p50c291.cnf | 2018 | unknown | 5s | unknown | 1 | 100001 | 354077 | 254075 | 4898.7 | 8728 | 10000 | timeout | — | 5000.4 | 3.8 |
| gto_p50c312.cnf | 2018 | unknown | 5s | unknown | 1 | 91649 | 312592 | 220942 | 5020.7 | 8944 | 10000 | timeout | — | 5000.7 | 5.7 |
| mchess_17.cnf | 2018 | unknown | 5s | unknown | 1 | 100001 | 324740 | 224738 | 3014.9 | 8240 | 10000 | timeout | — | 5000.5 | 1.0 |
| queen8-8-9.cnf | 2018 | unknown | 5s | unknown | 1 | 100001 | 536545 | 436543 | 2445.6 | 8152 | 10000 | sat | 37105 | 131.7 | 7.3 |

## 赛道：main_2019

实例数：10；年份：2019。
本赛道汇总（timeout=5 秒）：SAT=0，UNSAT=0，UNKNOWN=10，超时=0，错误=0，总冲突=471860，PAR-2=100.00 秒。

| 实例 | 年份 | 期望 | timeout | 状态 | 退出码 | 冲突 | 传播 | 决策 | 墙钟中位 ms | RSS KB | PAR-2 ms | MiniSat22 | MiniSat22 冲突 | MiniSat22 墙钟 ms | MiniSat22 解析 ms |
| --- | --- | --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | ---: | ---: | ---: |
| aes_24_4_keyfind_2-sc2013.cnf | 2019 | unknown | 5s | unknown | 1 | 70027 | 164236 | 94208 | 5025.8 | 8308 | 10000 | timeout | — | 5000.5 | 6.3 |
| aes_32_3_keyfind_1-sc2011.cnf | 2019 | unknown | 5s | unknown | 1 | 45057 | 99900 | 54842 | 5028.9 | 8208 | 10000 | timeout | — | 5000.3 | 3.5 |
| cruxmiter28seed8.cnf | 2019 | unknown | 5s | unknown | 1 | 62977 | 147113 | 84135 | 5038.5 | 8064 | 10000 | timeout | — | 5000.9 | 0.8 |
| cruxmiter29seed9.cnf | 2019 | unknown | 5s | unknown | 1 | 62721 | 147433 | 84711 | 5019.6 | 8532 | 10000 | timeout | — | 5000.5 | 0.9 |
| eqbpdtlf12bparrc12.cnf | 2019 | unknown | 5s | unknown | 1 | 14593 | 35411 | 20817 | 5107.4 | 8620 | 10000 | timeout | — | 5001.0 | 5.9 |
| eqbpwtrc10spctbk10.cnf | 2019 | unknown | 5s | unknown | 1 | 18689 | 44022 | 25332 | 5064.7 | 8332 | 10000 | timeout | — | 5000.2 | 4.4 |
| eqsparrc12bpdtlf12.cnf | 2019 | unknown | 5s | unknown | 1 | 13569 | 33889 | 20319 | 5022.1 | 8308 | 10000 | timeout | — | 5000.2 | 5.7 |
| mod2c-3cage-unsat-10-2.sat05-2567.reshuffled-07-sc2007.cnf | 2019 | unknown | 5s | unknown | 1 | 100001 | 258088 | 158086 | 3218.8 | 8564 | 10000 | timeout | — | 5001.1 | 0.6 |
| par32-1-c.shuffled-as.sat03-1531-sc2002.cnf | 2019 | unknown | 5s | unknown | 1 | 25345 | 60058 | 34712 | 5023.2 | 8264 | 10000 | timeout | — | 5001.2 | 4.5 |
| size_4_4_4_i4096_r8.cnf | 2019 | unknown | 5s | unknown | 1 | 58881 | 148413 | 89531 | 5017.4 | 8580 | 10000 | timeout | — | 5000.7 | 4.3 |

## 赛道：main_2020

实例数：9；年份：2020。
本赛道汇总（timeout=5 秒）：SAT=0，UNSAT=1，UNKNOWN=8，超时=0，错误=0，总冲突=653609，PAR-2=80.03 秒。

| 实例 | 年份 | 期望 | timeout | 状态 | 退出码 | 冲突 | 传播 | 决策 | 墙钟中位 ms | RSS KB | PAR-2 ms | MiniSat22 | MiniSat22 冲突 | MiniSat22 墙钟 ms | MiniSat22 解析 ms |
| --- | --- | --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | ---: | ---: | ---: |
| 170055892.cnf | 2020 | unknown | 5s | unknown | 1 | 94465 | 216333 | 121867 | 5048.7 | 8608 | 10000 | timeout | — | 5000.1 | 0.8 |
| 170058143.cnf | 2020 | unknown | 5s | unknown | 1 | 92417 | 211951 | 119533 | 5036.0 | 8524 | 10000 | timeout | — | 5000.2 | 0.8 |
| 170059081.cnf | 2020 | unknown | 5s | unknown | 1 | 92417 | 211758 | 119340 | 5043.1 | 8548 | 10000 | timeout | — | 5000.9 | 0.8 |
| 170104584.cnf | 2020 | unknown | 5s | unknown | 1 | 94721 | 217012 | 122290 | 5037.5 | 8464 | 10000 | timeout | — | 5001.0 | 0.9 |
| 170223547.cnf | 2020 | unknown | 5s | unknown | 1 | 87553 | 201481 | 113927 | 5047.5 | 8572 | 10000 | timeout | — | 4999.8 | 0.8 |
| Steiner-9-5-bce.cnf | 2020 | unknown | 5s | unsat | 20 | 33 | 71 | 37 | 27.0 | 7860 | 27 | unsat | 30 | 0.7 | 0.2 |
| sgen4-unsat-89-1.cnf | 2020 | unknown | 5s | unknown | 1 | 93697 | 224355 | 130657 | 5051.7 | 8352 | 10000 | timeout | — | 5002.1 | 0.4 |
| size_4_5_5_i037_w31_r9.cnf | 2020 | unknown | 5s | unknown | 1 | 49409 | 135593 | 86183 | 5035.4 | 8264 | 10000 | timeout | — | 5000.2 | 6.1 |
| size_5_5_5_i041_r12.cnf | 2020 | unknown | 5s | unknown | 1 | 48897 | 173273 | 124375 | 5043.2 | 8556 | 10000 | timeout | — | 5001.7 | 7.8 |

## 赛道：main_2021

实例数：10；年份：2021。
本赛道汇总（timeout=5 秒）：SAT=0，UNSAT=0，UNKNOWN=10，超时=0，错误=0，总冲突=495338，PAR-2=100.00 秒。

| 实例 | 年份 | 期望 | timeout | 状态 | 退出码 | 冲突 | 传播 | 决策 | 墙钟中位 ms | RSS KB | PAR-2 ms | MiniSat22 | MiniSat22 冲突 | MiniSat22 墙钟 ms | MiniSat22 解析 ms |
| --- | --- | --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | ---: | ---: | ---: |
| Nb6T07.cnf | 2021 | unknown | 5s | unknown | 1 | 27649 | 70634 | 42984 | 5047.7 | 8404 | 10000 | timeout | — | 5003.0 | 16.6 |
| bv-term-small-rw_1294.smt2.cnf | 2021 | unknown | 5s | unknown | 1 | 12801 | 53540 | 40738 | 5044.0 | 9016 | 10000 | timeout | — | 5000.7 | 12.4 |
| bv-term-small-rw_1492.smt2.cnf | 2021 | unknown | 5s | unknown | 1 | 17665 | 66347 | 48681 | 5074.9 | 8804 | 10000 | error | — | 3146.5 | — |
| edit_distance007_85.cnf | 2021 | unknown | 5s | unknown | 1 | 20737 | 63719 | 42981 | 5074.0 | 8076 | 10000 | timeout | — | 5001.4 | 11.8 |
| randomG-Mix-n18-d05.cnf | 2021 | unknown | 5s | unknown | 1 | 100001 | 315749 | 215747 | 2647.1 | 8276 | 10000 | timeout | — | 5000.9 | 0.6 |
| randomG-n17-d05.cnf | 2021 | unknown | 5s | unknown | 1 | 100001 | 357699 | 257697 | 2007.4 | 8216 | 10000 | timeout | — | 5000.4 | 0.6 |
| rphp4_065_shuffled.cnf | 2021 | unknown | 5s | unknown | 1 | 60065 | 4364962 | 4304896 | 5054.5 | 8300 | 10000 | timeout | — | 5000.7 | 6.0 |
| sp4-33-bin-stri-flat-noid.cnf | 2021 | unknown | 5s | unknown | 1 | 54273 | 233534 | 179260 | 5032.6 | 8568 | 10000 | timeout | — | 5000.6 | 4.1 |
| squ_ali_s10x10_c39_abio_SAT.cnf | 2021 | unknown | 5s | unknown | 1 | 49153 | 147088 | 97934 | 5074.0 | 8484 | 10000 | error | — | 981.4 | — |
| squ_any_s09x07_c27_abix_UNS.cnf | 2021 | unknown | 5s | unknown | 1 | 52993 | 129932 | 76938 | 5067.9 | 8440 | 10000 | timeout | — | 5000.3 | 4.0 |

## 赛道：main_2022

实例数：8；年份：2022。
本赛道汇总（timeout=5 秒）：SAT=0，UNSAT=0，UNKNOWN=8，超时=0，错误=0，总冲突=246952，PAR-2=80.00 秒。

| 实例 | 年份 | 期望 | timeout | 状态 | 退出码 | 冲突 | 传播 | 决策 | 墙钟中位 ms | RSS KB | PAR-2 ms | MiniSat22 | MiniSat22 冲突 | MiniSat22 墙钟 ms | MiniSat22 解析 ms |
| --- | --- | --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | ---: | ---: | ---: |
| SCPC-500-15.cnf | 2022 | unknown | 5s | unknown | 1 | 15873 | 48252 | 32378 | 5087.6 | 8456 | 10000 | timeout | — | 5000.8 | 12.8 |
| aes_32_2_keyfind_1.cnf | 2022 | unknown | 5s | unknown | 1 | 73217 | 176061 | 102843 | 5035.9 | 8372 | 10000 | timeout | — | 4999.9 | 6.9 |
| hantzsche_wendt_unit_83.cnf | 2022 | unknown | 5s | unknown | 1 | 4097 | 10544 | 6446 | 5233.5 | 8476 | 10000 | timeout | — | 4999.8 | 23.9 |
| hantzsche_wendt_unit_92.cnf | 2022 | unknown | 5s | unknown | 1 | 4097 | 11062 | 6964 | 5333.1 | 8640 | 10000 | timeout | — | 5000.7 | 30.2 |
| hantzsche_wendt_unit_93.cnf | 2022 | unknown | 5s | unknown | 1 | 4865 | 12293 | 7427 | 5503.2 | 8884 | 10000 | timeout | — | 5001.5 | 34.9 |
| mdp-28-16-sat.cnf | 2022 | unknown | 5s | unknown | 1 | 37889 | 78698 | 40808 | 5023.2 | 8364 | 10000 | timeout | — | 5000.5 | 4.4 |
| ortholatin-7.cnf | 2022 | unknown | 5s | unknown | 1 | 6913 | 89502 | 82588 | 5065.2 | 7500 | 10000 | timeout | — | 5000.8 | 59.6 |
| urquhart3_25bis.shuffled.cnf | 2022 | unknown | 5s | unknown | 1 | 100001 | 258472 | 158470 | 2103.0 | 8276 | 10000 | timeout | — | 5000.9 | 0.3 |

## 赛道：main_2023

实例数：10；年份：2023。
本赛道汇总（timeout=5 秒）：SAT=2，UNSAT=0，UNKNOWN=8，超时=0，错误=0，总冲突=633240，PAR-2=81.45 秒。

| 实例 | 年份 | 期望 | timeout | 状态 | 退出码 | 冲突 | 传播 | 决策 | 墙钟中位 ms | RSS KB | PAR-2 ms | MiniSat22 | MiniSat22 冲突 | MiniSat22 墙钟 ms | MiniSat22 解析 ms |
| --- | --- | --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | ---: | ---: | ---: |
| 18_1.cnf | 2023 | unknown | 5s | unknown | 1 | 7937 | 18574 | 10636 | 5097.1 | 8776 | 10000 | timeout | — | 5000.7 | 7.9 |
| 20_2.cnf | 2023 | unknown | 5s | unknown | 1 | 8449 | 19357 | 10907 | 5096.0 | 8540 | 10000 | error | — | 3167.0 | — |
| 3col120_5_2.shuffled.cnf | 2023 | unknown | 5s | sat | 10 | 16848 | 44133 | 27283 | 1386.7 | 8224 | 1387 | sat | 60896 | 296.5 | 0.8 |
| Urquhart-s3-b3.shuffled-as.sat03-1556.cnf | 2023 | unknown | 5s | unknown | 1 | 100001 | 237635 | 137633 | 3998.6 | 8340 | 10000 | timeout | — | 5001.1 | 0.7 |
| cliquecoloring_n12_k9_c8.cnf | 2023 | unknown | 5s | unknown | 1 | 100001 | 275178 | 175176 | 4579.6 | 8568 | 10000 | timeout | — | 5001.2 | 5.3 |
| mchess16-mixed-35percent-blocked.cnf | 2023 | unknown | 5s | unknown | 1 | 100001 | 288300 | 188298 | 4725.7 | 8176 | 10000 | error | — | 150.0 | — |
| php15-mixed-15percent-blocked.cnf | 2023 | unknown | 5s | unknown | 1 | 100001 | 405269 | 305267 | 4249.5 | 8520 | 10000 | timeout | — | 5000.6 | 3.1 |
| posixpath__joinrealpath_13.cnf | 2023 | unknown | 5s | unknown | 1 | 100001 | 327354 | 227352 | 2930.7 | 8492 | 10000 | timeout | — | 5001.6 | 3.5 |
| rphp_p20_r20.cnf | 2023 | unknown | 5s | unknown | 1 | 100001 | 387768 | 287766 | 3035.9 | 8392 | 10000 | timeout | — | 5000.7 | 5.6 |
| satsgi-n23himBHm26-p0-q248.cnf | 2023 | unknown | 5s | sat | 10 | 0 | 25 | 23 | 59.3 | 8212 | 59 | sat | 0 | 0.9 | 8.2 |

## 赛道：main_2024

实例数：10；年份：2024。
本赛道汇总（timeout=5 秒）：SAT=0，UNSAT=1，UNKNOWN=9，超时=0，错误=0，总冲突=454056，PAR-2=90.04 秒。

| 实例 | 年份 | 期望 | timeout | 状态 | 退出码 | 冲突 | 传播 | 决策 | 墙钟中位 ms | RSS KB | PAR-2 ms | MiniSat22 | MiniSat22 冲突 | MiniSat22 墙钟 ms | MiniSat22 解析 ms |
| --- | --- | --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | ---: | ---: | ---: |
| Break_unsat_04_03.xml.cnf | 2024 | unknown | 5s | unsat | 20 | 436 | 976 | 539 | 42.4 | 8052 | 42 | unsat | 515 | 3.2 | 0.8 |
| marg5x5.shuffled-as.sat03-1455.cnf | 2024 | unknown | 5s | unknown | 1 | 100001 | 272346 | 172344 | 2079.0 | 8516 | 10000 | timeout | — | 5001.3 | 0.7 |
| mdp-28-14-sat.cnf | 2024 | unknown | 5s | unknown | 1 | 38145 | 79373 | 41227 | 5092.5 | 8292 | 10000 | sat | 260640 | 4342.1 | 4.0 |
| mdp-28-14-unsat.cnf | 2024 | unknown | 5s | unknown | 1 | 40705 | 84443 | 43737 | 5041.9 | 8176 | 10000 | timeout | — | 5001.1 | 5.0 |
| two-trees-511v.sanitized.cnf | 2024 | unknown | 5s | unknown | 1 | 48129 | 103190 | 55060 | 5035.8 | 8516 | 10000 | timeout | — | 5001.6 | 1.4 |
| x9-09024.sat.sanitized.cnf | 2024 | unknown | 5s | unknown | 1 | 50945 | 123024 | 72078 | 5030.6 | 8504 | 10000 | timeout | — | 5001.6 | 3.8 |
| x9-10027.sat.sanitized.cnf | 2024 | unknown | 5s | unknown | 1 | 46593 | 114861 | 68267 | 5022.6 | 8264 | 10000 | timeout | — | 5000.5 | 3.7 |
| x9-10051.sat.sanitized.cnf | 2024 | unknown | 5s | unknown | 1 | 42497 | 104643 | 62145 | 5024.5 | 8584 | 10000 | timeout | — | 5000.8 | 3.5 |
| x9-11077.sat.sanitized.cnf | 2024 | unknown | 5s | unknown | 1 | 45057 | 112930 | 67872 | 5053.3 | 8260 | 10000 | timeout | — | 5001.7 | 3.7 |
| x9-12092.sat.sanitized.cnf | 2024 | unknown | 5s | unknown | 1 | 41548 | 107085 | 65536 | 5036.6 | 8284 | 10000 | timeout | — | 5000.9 | 4.6 |

未决（UNKNOWN）与超时实例如实保留，不剔除；每个实例在每个 timeout 档都有一行。

## 报告格式

- `schema_version`：固定字符串 `"1"`，字段语义变化时递增。
- `machine`：`platform`/`system`/`release`/`machine`/`processor`/`python`。
- `toolchain`：`moon version --all` 原文、拆分组件、Python 版本与 CLI 路径。
- `config`：manifest、显式实例、过滤条件、预算、timeout 档、重复次数、CLI 与完整命令。
- `instances[]`：`name`、`path`、`track`、`year`、`sha256`、`size`、`expected`，以及每个 timeout 档的 `results[]`（`exit_code`、`status`、`wall_ms`、`conflicts`、`propagations`、`decisions`、`peak_rss_kb`、`stats`、`par2_ms`、`deterministic`、`samples`）。
- `summary`：各 timeout 档的 SAT/UNSAT/UNKNOWN/timeout/error 计数、总冲突、PAR-2、以及按赛道（`by_track`）的同一组计数。
- manifest 缺少 `track` 时回退到 `kind`（再回退 `family`）；缺少 `year` 时记为 `unknown`。

## 复现

```powershell
git worktree add --detach _build/graph-evidence/PERF-08/rc1 v0.9.0-rc1
Push-Location _build/graph-evidence/PERF-08/rc1
moon build --target native --release
Pop-Location
python -I -B scripts/fetch_industrial.py --verify-only
python -I -B scripts/run_119_report.py --source _build/graph-evidence/PERF-08/rc1 --budget 100000 --repetitions 1 --timeout 5.0
```

需要 `python-sat`（`pip install python-sat`）才能运行 MiniSat22 对照；未安装时表格标记为 `不可用`，JSON 中为 `unavailable`。

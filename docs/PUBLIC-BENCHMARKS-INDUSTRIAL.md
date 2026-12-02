# SAT Competition 工业/应用赛道基准

本文件由 `scripts/bench_public.py` 生成。
实例集合：SAT Competition industrial/application tracks 2005-2011, via benchmark-database.de；逐实例来源与 SHA-256 记录在缓存目录的 `manifest.json` 中。
52 个 SAT Competition 2005-2011 工业/应用赛道实例，按 benchmark-database.de 的实例 id 与 SHA-256 固定；文件体积合计约 192 MB，冲突预算 100000、墙钟上限 5 秒，超时如实计入 PAR-2。

> 说明：下方 52 实例结果是升级前的既有记录，本轮只追加报告 schema、运行命令与 2 实例冒烟记录，历史数字与结论未重跑、未改写。

- 日期：2026-12-02T09:21:08+08:00
- 机器：Windows 11 AMD64
- MoonBit：`moon 0.1.20261126 (ccd306a 2026-11-26) ~\.moon\bin\moon.exe; moonc v1.0.0-rc1+3c0520448 (2026-11-26) ~\.moon\bin\moonc.exe; moonrun 0.1.20261126 (ccd306a 2026-11-26) ~\.moon\bin\moonrun.exe`
- 冲突预算：100000；墙钟上限：5.0 秒；重复次数：3
- quiescent 的墙钟与 RSS 包含进程启动、DIMACS 解析与 JSON 输出；MiniSat22 的墙钟只包含 `solve_limited`，解析单独记录。两者不是内核速度比。

## 汇总

| 求解器 | SAT | UNSAT | UNKNOWN | 超时/错误 | 总冲突 | PAR-2 总和 (秒) | 已判定统计一致 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| quiescent | 17 | 1 | 33 | 1 | 486686 | 346.40 | 54/54 |
| MiniSat22 | 19 | 2 | 0 | 31 | 62715 | 314.20 | 63/63 |

已判定实例的结论一致：18/18（只比较两边都给出 SAT/UNSAT 的实例）。

## 单实例结果

| 实例 | 家族 | 预期 | quiescent | 冲突 | 墙钟 ms | 峰值学习子句 | RSS KB | MiniSat22 | 冲突 | 墙钟 ms | PAR-2 ms | 一致 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| depots1_v01a.renamed-as.sat05-3946.cnf | planning | unknown | sat | 1 | 13.4 | 1 | 7408 | sat | 0 | 0.5 | 10 | 是 |
| depots1_v01i.renamed-as.sat05-3947.cnf | planning | unknown | sat | 2 | 11.8 | 2 | 7436 | sat | 2 | 0.4 | 10 | 是 |
| depots2_v01a.renamed-as.sat05-3948.cnf | planning | unknown | sat | 4 | 16.2 | 4 | 7756 | sat | 4 | 0.5 | 15 | 是 |
| driverlog1_v01a.renamed-as.sat05-3959.cnf | planning | unknown | sat | 0 | 10.4 | 0 | 7428 | sat | 0 | 0.4 | 10 | 是 |
| driverlog1_v01i.renamed-as.sat05-3960.cnf | planning | unknown | sat | 0 | 10.7 | 0 | 7420 | sat | 0 | 0.4 | 10 | 是 |
| driverlog2_v01a.renamed-as.sat05-3961.cnf | planning | unknown | sat | 92 | 28.6 | 92 | 7688 | sat | 57 | 0.8 | 29 | 是 |
| ferry10_v01a.renamed-as.sat05-3993.cnf | planning | unknown | sat | 990 | 104.1 | 871 | 7996 | sat | 0 | 0.7 | 104 | 是 |
| ferry5_v01i.renamed-as.sat05-3995.cnf | planning | unknown | sat | 728 | 41.4 | 656 | 7724 | sat | 1364 | 6.5 | 41 | 是 |
| ferry6_v01a.renamed-as.sat05-3998.cnf | planning | unknown | sat | 109 | 27.0 | 109 | 7508 | sat | 0 | 0.5 | 22 | 是 |
| rovers1_v01a.renamed-as.sat05-3975.cnf | planning | unknown | sat | 22 | 16.8 | 22 | 7688 | sat | 3 | 0.5 | 16 | 是 |
| rovers1_v01i.renamed-as.sat05-3976.cnf | planning | unknown | sat | 11 | 18.5 | 11 | 7580 | sat | 23 | 0.7 | 18 | 是 |
| rovers2_v01a.renamed-as.sat05-3977.cnf | planning | unknown | sat | 31 | 17.3 | 31 | 7600 | sat | 29 | 0.6 | 16 | 是 |
| satellite1_v01a.renamed-as.sat05-3985.cnf | planning | unknown | sat | 1 | 13.9 | 1 | 7564 | sat | 2 | 0.4 | 13 | 是 |
| satellite1_v01i.renamed-as.sat05-3986.cnf | planning | unknown | sat | 8 | 20.2 | 8 | 7696 | sat | 9 | 0.7 | 19 | 是 |
| satellite2_v01a.renamed-as.sat05-3987.cnf | planning | unknown | sat | 11 | 27.2 | 11 | 7720 | sat | 15 | 0.8 | 26 | 是 |
| 9dlx_vliw_at_b_iq1.used-as.sat04-717.cnf | processor_verification | unknown | unknown | 5387 | 5062.4 | 864 | 8636 | timeout | None | 5000.0 | 10000 | — |
| 9dlx_vliw_at_b_iq2.used-as.sat04-343.cnf | processor_verification | unknown | unknown | 1564 | 5131.4 | 624 | 8876 | timeout | None | 5000.0 | 10000 | — |
| 9dlx_vliw_at_b_iq3.used-as.sat04-344.cnf | processor_verification | unknown | unknown | 556 | 5188.6 | 556 | 9644 | timeout | None | 5000.0 | 10000 | — |
| 9dlx_vliw_at_b_iq4.used-as.sat04-345.cnf | processor_verification | unknown | unknown | 302 | 5528.7 | 302 | 10192 | timeout | None | 5000.0 | 10000 | — |
| 9dlx_vliw_at_b_iq5.used-as.sat04-346.cnf | processor_verification | unknown | unknown | 0 | 5546.6 | 0 | 10868 | timeout | None | 5000.0 | 10000 | — |
| countbitsarray02_32.cnf | hardware_equivalence | unknown | unknown | 50945 | 5033.3 | 8536 | 7984 | timeout | None | 5000.0 | 10000 | — |
| countbitsarray08_32.cnf | hardware_equivalence | unknown | unknown | 29140 | 5055.9 | 13292 | 7944 | timeout | None | 5000.0 | 10000 | — |
| countbitsarray32_32.cnf | hardware_equivalence | unknown | unknown | 6843 | 5120.9 | 5843 | 8060 | timeout | None | 5000.0 | 10000 | — |
| countbitsrotate016.cnf | hardware_equivalence | unknown | unknown | 10753 | 5039.8 | 1634 | 7948 | timeout | None | 5000.0 | 10000 | — |
| countbitsrotate032.cnf | hardware_equivalence | unknown | unknown | 2049 | 5186.5 | 549 | 8232 | timeout | None | 5000.0 | 10000 | — |
| countbitsrotate128.cnf | hardware_equivalence | unknown | timeout | None | 5000.0 | None | None | timeout | None | 5000.0 | 10000 | — |
| countbitssrl016.cnf | hardware_equivalence | unknown | unknown | 16641 | 5082.6 | 1913 | 8108 | unsat | 35699 | 2115.0 | 10000 | — |
| countbitssrl032.cnf | hardware_equivalence | unknown | unknown | 8961 | 5085.9 | 2550 | 8932 | timeout | None | 5000.0 | 10000 | — |
| countbitssrl128.cnf | hardware_equivalence | unknown | unknown | 58 | 5877.6 | 58 | 9244 | timeout | None | 5000.0 | 10000 | — |
| countbitswegner064.cnf | hardware_equivalence | unknown | unknown | 9473 | 5161.6 | 5823 | 7808 | timeout | None | 5000.0 | 10000 | — |
| eq.atree.braun.10.unsat.cnf | hardware_equivalence | unsat | unknown | 39937 | 5025.0 | 4721 | 7964 | error | None | 5000.0 | 10000 | — |
| eq.atree.braun.11.unsat.cnf | hardware_equivalence | unsat | unknown | 36002 | 5021.2 | 6471 | 7804 | timeout | None | 5000.0 | 10000 | — |
| eq.atree.braun.12.unsat.cnf | hardware_equivalence | unsat | unknown | 34049 | 5046.1 | 5643 | 7860 | timeout | None | 5000.0 | 10000 | — |
| eq.atree.braun.13.unsat.cnf | hardware_equivalence | unsat | unknown | 35073 | 5017.9 | 5423 | 8024 | error | None | 5000.0 | 10000 | — |
| eq.atree.braun.8.unsat.cnf | hardware_equivalence | unsat | unknown | 39681 | 5046.4 | 5661 | 7840 | timeout | None | 5000.0 | 10000 | — |
| goldb-heqc-alu4mul.cnf | hardware_equivalence | unknown | unknown | 12545 | 5028.8 | 3018 | 7836 | timeout | None | 5000.0 | 10000 | — |
| goldb-heqc-dalumul.cnf | hardware_equivalence | unknown | unknown | 10219 | 5149.6 | 4945 | 8240 | timeout | None | 5000.0 | 10000 | — |
| goldb-heqc-frg1mul.cnf | hardware_equivalence | unknown | unknown | 24833 | 5056.1 | 6387 | 7760 | timeout | None | 5000.0 | 10000 | — |
| goldb-heqc-i10mul.cnf | hardware_equivalence | unknown | unknown | 13357 | 5039.4 | 6819 | 7708 | timeout | None | 5000.0 | 10000 | — |
| goldb-heqc-term1mul.cnf | hardware_equivalence | unknown | unknown | 31489 | 5037.9 | 7717 | 7916 | timeout | None | 5000.0 | 10000 | — |
| AProVE09-01.cnf | software_termination | unknown | sat | 160 | 1542.2 | 160 | 15904 | sat | 732 | 46.1 | 1566 | 是 |
| AProVE09-03.cnf | software_termination | unknown | sat | 534 | 874.8 | 534 | 13440 | sat | 598 | 66.0 | 915 | 是 |
| AProVE09-05.cnf | software_termination | unknown | unknown | 9985 | 5075.1 | 3449 | 7860 | sat | 6341 | 226.0 | 10000 | — |
| AProVE09-06.cnf | software_termination | unknown | unknown | 4097 | 5401.4 | 2067 | 8296 | timeout | None | 5000.0 | 10000 | — |
| AProVE09-07.cnf | software_termination | unknown | unknown | 8705 | 5135.6 | 1732 | 8068 | sat | 16771 | 1582.5 | 10000 | — |
| IBM_FV_20002_13_rule_1_SAT_dat.k100.cnf | bounded_model_checking | sat | unknown | 5819 | 5115.8 | 2250 | 8132 | timeout | None | 5000.0 | 10000 | — |
| IBM_FV_20002_13_rule_1_SAT_dat.k20.cnf | bounded_model_checking | sat | unknown | 9729 | 5150.6 | 3105 | 8040 | timeout | None | 5000.0 | 10000 | — |
| IBM_FV_20002_13_rule_1_SAT_dat.k45.cnf | bounded_model_checking | sat | unknown | 8193 | 5424.0 | 2768 | 8140 | timeout | None | 5000.0 | 10000 | — |
| IBM_FV_20002_13_rule_1_SAT_dat.k80.cnf | bounded_model_checking | sat | unknown | 6401 | 5088.6 | 2308 | 8416 | timeout | None | 5000.0 | 10000 | — |
| hwmcc10-timeframe-expansion-k45-bc57sensorsp1-tseitin.cnf | bounded_model_checking | unknown | unsat | 954 | 3561.3 | 732 | 8016 | unsat | 1066 | 149.1 | 3561 | 是 |
| hwmcc10-timeframe-expansion-k45-bobsm5378d2-tseitin.cnf | bounded_model_checking | unknown | unknown | 2305 | 5250.8 | 1615 | 8056 | timeout | None | 5000.0 | 10000 | — |
| hwmcc10-timeframe-expansion-k45-bobsmhdlc2-tseitin.cnf | bounded_model_checking | unknown | unknown | 7937 | 5139.4 | 4273 | 7932 | timeout | None | 5000.0 | 10000 | — |

结论范围：只覆盖上述实例、预算与本机工具链；未决与超时如实保留，不做剔除。

## 报告 schema 与字段

`--json` 输出的 `schema_version` 固定为字符串 `"1"`。顶层字段：

| 字段 | 内容 |
| --- | --- |
| `schema_version` | 报告结构版本，当前为 `"1"` |
| `machine` | `platform`、`system`、`release`、`machine`、`processor`、`python` |
| `toolchain` | `moon version --all` 原文、拆分后的 `components`、Python 版本与 CLI 路径 |
| `config` | manifest、显式实例、`track`/`year`/`limit` 过滤条件、预算、timeout 档、重复次数、CLI 与完整命令 |
| `instances[]` | 每个实例的 `name`、`path`、`track`、`year`、`sha256`、`size`、`expected` 与 `results[]` |
| `summary` | 各 timeout 档的 SAT/UNSAT/UNKNOWN/timeout/error 计数、总冲突、PAR-2，以及 `by_track` 分赛道计数 |

每个 `results[]` 条目对应一个 timeout 档，包含 `timeout_s`、`exit_code`、`status`、`wall_ms`、`wall_ms_median`、`conflicts`、`propagations`、`decisions`、`peak_rss_kb`、完整 `stats`、`par2_ms`、`deterministic` 与逐次 `samples`。UNKNOWN 与 timeout 不会被剔除，`status` 分别记为 `unknown` 与 `timeout`。

PAR-2 聚合口径：单实例在某个 timeout 档内，若该档 `repetitions` 次运行全部判定（SAT/UNSAT），取各次墙钟的中位数；任一重复未判定（UNKNOWN、超时或错误）时，取 `2 × timeout`。`summary` 汇总各实例的 PAR-2；顶层 `summary` 的计数、PAR-2 与总冲突取最大 timeout 档，各档明细保留在 `summary.by_timeout`。`runs` 与 `deterministic` 的分子分母均为“已判定实例数 × repetitions”（只统计 SAT/UNSAT 实例的运行，`deterministic` 分子再要求该实例统计一致）。

manifest 缺少赛道字段时，`track` 依次回退到 `kind`、`family`，再回退 `"unknown"`；缺少年份时 `year` 记为 `"unknown"`。本地 `examples/bench/industrial/manifest.json` 因此得到 `track=coloring|php|random3sat|tseitin`、`year=unknown`，不会因缺少字段丢实例。

## 分赛道与自检命令

```powershell
# 仓库内小公式自检：formula.cnf 必须 UNSAT(20)，formula_sat.cnf 必须 SAT(10)
python -I -B scripts/bench_public.py --self-test --budget 1000 --timeout 5 `
  --json _build/self-test.json --markdown _build/self-test.md

# 显式实例（可重复 --instance）；--cli 省略时自动定位 native release CLI
python -I -B scripts/bench_public.py --instance examples/formula.cnf `
  --instance examples/formula_sat.cnf --budget 1000 --timeout 5 `
  --json _build/bench-smoke.json --markdown _build/bench-smoke.md

# 本地工业集：按 track/year 过滤，多个 --timeout 形成档位
python -I -B scripts/bench_public.py --manifest examples/bench/industrial/manifest.json `
  --track coloring --year unknown --limit 2 --budget 100000 `
  --timeout 5 --timeout 60 --json _build/industrial-limit2.json `
  --markdown _build/industrial-limit2.md

# 公开工业集完整复现（保留原预算与 5 秒上限）
python -I -B scripts/bench_public.py --manifest $env:LOCALAPPDATA/quiescent-satlib/manifest.json `
  --budget 100000 --timeout 5 --repetitions 3 `
  --json _build/public/industrial-results.json --markdown _build/public/industrial.md
```

## 2 实例冒烟记录

下列冒烟只覆盖 2 个本地工业实例，不代表 52 实例全集，也未重跑上方历史表。冒烟日期 2026-12-02T14:40:16+08:00；机器与工具链：Windows 11 AMD64（Intel64 Family 6 Model 183 Stepping 1）；`moon 0.1.20261126 (ccd306a 2026-11-26)`、`moonc v1.0.0-rc1+3c0520448`；Python 3.13.15；native release CLI。命令为：

```powershell
python -I -B scripts/bench_public.py --manifest examples/bench/industrial/manifest.json `
  --limit 2 --timeout 5 --json _build/graph-evidence/PERF-02/industrial-limit2.json `
  --markdown _build/graph-evidence/PERF-02/industrial-limit2.md
```

预算 100000，timeout 档 5 秒，重复 3 次，`track=coloring`、`year=unknown`（由 `kind` 与缺失年份回退得到），退出码 0。逐次统计一致；墙钟为包含进程启动、解析与 JSON 输出的中位数。

| 实例 | track | year | SHA-256 | 字节 | 结果 | 退出码 | 冲突 | 传播 | 决策 | 墙钟中位 ms | 峰值 RSS KB | PAR-2 ms | 统计一致 |
| --- | --- | --- | --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| coloring_sat_n60_k3_s1 | coloring | unknown | `c22d554be1fe1e45ae490f0c2f9c08be2170e74fd941a46834efacec406c67e5` | 21732 | SAT | 10 | 0 | 4 | 2 | 13.82 | 7652 | 13.82 | 是 |
| coloring_sat_n60_k3_s2 | coloring | unknown | `b883c84b3ff2c08513d61a9df349804764ae0c6b2749e01d2ce033fa60baa0de` | 22152 | SAT | 10 | 2 | 9 | 5 | 14.94 | 7512 | 14.94 | 是 |

汇总：SAT=2，UNSAT=0，UNKNOWN=0，timeout=0，error=0，总冲突=2，PAR-2 总和 0.03 秒。Markdown 按 `track=coloring` 分组，两行结果均保留。JSON 与 Markdown 证据位于 `_build/graph-evidence/PERF-02/industrial-limit2.json` 与同目录 `.md`。

`--self-test` 另行验证仓库内 2 个公式，退出码 0，关键输出：

```text
SELF-TEST instance=formula timeout=5s status=unsat exit=20 conflicts=1 deterministic=True
SELF-TEST instance=formula_sat timeout=5s status=sat exit=10 conflicts=1 deterministic=True
SELF-TEST PASS instances=2 tiers=1
```

## 复现

本次运行时 `benchmark-database.de` 的实例接口请求超时，因此使用此前按同一清单下载并逐文件校验 SHA-256 的本地缓存；校验命令与下载脚本如下。缓存中的 52 个文件哈希全部与清单一致。


```powershell
python scripts/fetch_public.py --cache $env:LOCALAPPDATA/quiescent-satlib
moon build cmd/main --release
python scripts/bench_public.py --manifest $env:LOCALAPPDATA/quiescent-satlib/manifest.json `
  --cli _build/native/release/build/cmd/main/main.exe --budget 100000 --timeout 60 --repetitions 3 `
  --json _build/public/results.json --markdown docs/PUBLIC-BENCHMARKS.md
```

需要 `python-sat`（`pip install python-sat`）才能运行 MiniSat22 对照；未安装时表格标记为 `unavailable`。

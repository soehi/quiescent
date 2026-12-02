# 公开 DIMACS 基准（SATLIB 分发）

本文件由 `scripts/bench_public.py` 生成。
实例集合：SATLIB DIMACS benchmark collection (UBC)；逐实例来源与 SHA-256 记录在缓存目录的 `manifest.json` 中。
50 个 SATLIB DIMACS 实例（DUBOIS、JNH、PARITY、SSA、BF、AIM、II 七个家族）。SSA/BF 来自电路故障诊断，其余为结构化或随机编码；这不等于 SAT Competition 工业赛道全集。

- 日期：2026-12-02T09:22:57+08:00
- 机器：Windows 11 AMD64
- MoonBit：`moon 0.1.20261126 (ccd306a 2026-11-26) ~\.moon\bin\moon.exe; moonc v1.0.0-rc1+3c0520448 (2026-11-26) ~\.moon\bin\moonc.exe; moonrun 0.1.20261126 (ccd306a 2026-11-26) ~\.moon\bin\moonrun.exe`
- 冲突预算：100000；墙钟上限：60.0 秒；重复次数：3
- quiescent 的墙钟与 RSS 包含进程启动、DIMACS 解析与 JSON 输出；MiniSat22 的墙钟只包含 `solve_limited`，解析单独记录。两者不是内核速度比。

## 汇总

| 求解器 | SAT | UNSAT | UNKNOWN | 超时/错误 | 总冲突 | PAR-2 总和 (秒) | 已判定统计一致 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| quiescent | 19 | 31 | 0 | 0 | 46819 | 3.15 | 150/150 |
| MiniSat22 | 19 | 31 | 0 | 0 | 27844 | 0.24 | 150/150 |

已判定实例的结论一致：50/50（只比较两边都给出 SAT/UNSAT 的实例）。

## 单实例结果

| 实例 | 家族 | 预期 | quiescent | 冲突 | 墙钟 ms | 峰值学习子句 | RSS KB | MiniSat22 | 冲突 | 墙钟 ms | PAR-2 ms | 一致 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| dubois20.cnf | dubois | unsat | unsat | 129 | 11.1 | 128 | 7396 | unsat | 153 | 0.6 | 10 | 是 |
| dubois21.cnf | dubois | unsat | unsat | 148 | 15.7 | 147 | 7400 | unsat | 267 | 0.7 | 11 | 是 |
| dubois22.cnf | dubois | unsat | unsat | 160 | 11.3 | 159 | 7404 | unsat | 212 | 0.7 | 10 | 是 |
| dubois23.cnf | dubois | unsat | unsat | 180 | 10.9 | 179 | 7400 | unsat | 189 | 0.7 | 10 | 是 |
| dubois24.cnf | dubois | unsat | unsat | 196 | 11.4 | 195 | 7372 | unsat | 242 | 0.8 | 11 | 是 |
| dubois25.cnf | dubois | unsat | unsat | 199 | 11.2 | 198 | 7392 | unsat | 198 | 0.6 | 11 | 是 |
| jnh1.cnf | jnh | mixed | sat | 21 | 13.7 | 21 | 7468 | sat | 22 | 0.5 | 12 | 是 |
| jnh2.cnf | jnh | mixed | unsat | 6 | 12.7 | 5 | 7432 | unsat | 5 | 0.6 | 12 | 是 |
| jnh3.cnf | jnh | mixed | unsat | 73 | 14.0 | 72 | 7444 | unsat | 66 | 0.6 | 13 | 是 |
| jnh4.cnf | jnh | mixed | unsat | 22 | 13.4 | 21 | 7444 | unsat | 13 | 0.5 | 12 | 是 |
| jnh5.cnf | jnh | mixed | unsat | 22 | 13.4 | 21 | 7436 | unsat | 27 | 0.5 | 12 | 是 |
| jnh6.cnf | jnh | mixed | unsat | 53 | 13.2 | 52 | 7428 | unsat | 51 | 0.6 | 12 | 是 |
| jnh7.cnf | jnh | mixed | sat | 4 | 12.4 | 4 | 7448 | sat | 12 | 0.5 | 12 | 是 |
| jnh8.cnf | jnh | mixed | unsat | 20 | 12.8 | 19 | 7428 | unsat | 24 | 0.5 | 11 | 是 |
| jnh9.cnf | jnh | mixed | unsat | 12 | 12.6 | 11 | 7444 | unsat | 21 | 0.6 | 12 | 是 |
| jnh10.cnf | jnh | mixed | unsat | 17 | 12.2 | 16 | 7428 | unsat | 39 | 0.5 | 11 | 是 |
| jnh11.cnf | jnh | mixed | unsat | 30 | 12.5 | 29 | 7436 | unsat | 51 | 0.6 | 11 | 是 |
| jnh12.cnf | jnh | mixed | sat | 6 | 13.4 | 6 | 7468 | sat | 5 | 0.5 | 11 | 是 |
| jnh13.cnf | jnh | mixed | unsat | 11 | 12.6 | 10 | 7448 | unsat | 26 | 0.5 | 11 | 是 |
| jnh14.cnf | jnh | mixed | unsat | 19 | 12.7 | 18 | 7436 | unsat | 16 | 0.5 | 12 | 是 |
| jnh15.cnf | jnh | mixed | unsat | 40 | 13.7 | 39 | 7436 | unsat | 29 | 0.5 | 12 | 是 |
| jnh16.cnf | jnh | mixed | unsat | 294 | 18.9 | 293 | 7512 | unsat | 336 | 1.6 | 19 | 是 |
| jnh17.cnf | jnh | mixed | sat | 21 | 13.0 | 21 | 7456 | sat | 3 | 0.5 | 13 | 是 |
| jnh18.cnf | jnh | mixed | unsat | 83 | 14.3 | 82 | 7440 | unsat | 43 | 0.6 | 14 | 是 |
| jnh19.cnf | jnh | mixed | unsat | 29 | 13.2 | 28 | 7520 | unsat | 24 | 0.5 | 12 | 是 |
| jnh20.cnf | jnh | mixed | unsat | 28 | 12.8 | 27 | 7428 | unsat | 20 | 0.5 | 12 | 是 |
| par16-1.cnf | parity | sat | sat | 6933 | 477.5 | 966 | 7588 | sat | 3755 | 37.9 | 478 | 是 |
| par16-2.cnf | parity | sat | sat | 1466 | 122.3 | 541 | 7916 | sat | 3262 | 34.2 | 122 | 是 |
| par16-3.cnf | parity | sat | sat | 3369 | 230.8 | 962 | 7776 | sat | 1387 | 12.6 | 228 | 是 |
| par16-4.cnf | parity | sat | sat | 6143 | 437.6 | 1014 | 7580 | sat | 1668 | 16.7 | 438 | 是 |
| par16-5.cnf | parity | sat | sat | 3489 | 252.7 | 866 | 7588 | sat | 5006 | 48.3 | 253 | 是 |
| par16-1-c.cnf | parity | sat | sat | 6006 | 267.9 | 891 | 7640 | sat | 2165 | 17.0 | 282 | 是 |
| par16-2-c.cnf | parity | sat | sat | 7801 | 386.8 | 1788 | 7696 | sat | 1784 | 11.2 | 376 | 是 |
| par16-3-c.cnf | parity | sat | sat | 2011 | 97.6 | 625 | 7644 | sat | 1161 | 8.2 | 96 | 是 |
| par16-4-c.cnf | parity | sat | sat | 741 | 44.1 | 500 | 7644 | sat | 60 | 0.8 | 44 | 是 |
| par16-5-c.cnf | parity | sat | sat | 5841 | 276.9 | 907 | 7692 | sat | 4495 | 26.4 | 272 | 是 |
| ssa0432-003.cnf | ssa | unknown | unsat | 38 | 13.5 | 37 | 7568 | unsat | 51 | 0.6 | 12 | 是 |
| ssa2670-130.cnf | ssa | unknown | unsat | 108 | 20.1 | 107 | 7692 | unsat | 109 | 1.1 | 20 | 是 |
| ssa2670-141.cnf | ssa | unknown | unsat | 248 | 23.1 | 247 | 7504 | unsat | 189 | 1.6 | 22 | 是 |
| ssa7552-038.cnf | ssa | unknown | sat | 4 | 17.5 | 4 | 7880 | sat | 19 | 0.6 | 17 | 是 |
| bf0432-007.cnf | bf | unknown | unsat | 455 | 38.8 | 454 | 7552 | unsat | 343 | 3.4 | 38 | 是 |
| bf1355-075.cnf | bf | unknown | unsat | 18 | 22.8 | 17 | 7492 | unsat | 24 | 0.7 | 22 | 是 |
| bf2670-001.cnf | bf | unknown | unsat | 23 | 17.8 | 22 | 7688 | unsat | 25 | 0.7 | 16 | 是 |
| aim-100-1_6-yes1-1.cnf | aim | sat | sat | 16 | 10.5 | 16 | 7424 | sat | 70 | 0.6 | 10 | 是 |
| aim-100-1_6-yes1-2.cnf | aim | sat | sat | 26 | 10.7 | 26 | 7404 | sat | 28 | 0.5 | 10 | 是 |
| aim-100-1_6-yes1-3.cnf | aim | sat | sat | 40 | 10.4 | 40 | 7416 | sat | 42 | 0.5 | 10 | 是 |
| aim-100-1_6-no-1.cnf | aim | unsat | unsat | 29 | 10.3 | 28 | 7376 | unsat | 25 | 0.4 | 9 | 是 |
| aim-100-1_6-no-2.cnf | aim | unsat | unsat | 30 | 11.1 | 29 | 7380 | unsat | 35 | 0.5 | 10 | 是 |
| aim-100-1_6-no-3.cnf | aim | unsat | unsat | 26 | 10.7 | 25 | 7372 | unsat | 42 | 0.5 | 10 | 是 |
| ii16a1.cnf | ii | unknown | sat | 135 | 42.3 | 135 | 7820 | sat | 5 | 0.7 | 42 | 是 |

结论范围：只覆盖上述实例、预算与本机工具链；未决与超时如实保留，不做剔除。

## 复现

```powershell
python scripts/fetch_public.py --cache $env:LOCALAPPDATA/quiescent-satlib
moon build cmd/main --release
python scripts/bench_public.py --manifest $env:LOCALAPPDATA/quiescent-satlib/manifest.json `
  --cli _build/native/release/build/cmd/main/main.exe --budget 100000 --timeout 60 --repetitions 3 `
  --json _build/public/results.json --markdown docs/PUBLIC-BENCHMARKS.md
```

需要 `python-sat`（`pip install python-sat`）才能运行 MiniSat22 对照；未安装时表格标记为 `unavailable`。

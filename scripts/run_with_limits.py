#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""run_with_limits.py -- 进程树级硬资源边界包装器。

与求解器协作式的 ``--timeout-ms`` 不同，本脚本从外部强制约束整棵进程树：

* Windows：Job Object。``ProcessMemoryLimit`` 实施内存硬上限，
  ``JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE`` 保证包装器退出或作业句柄关闭时
  清理整棵树；墙钟到期用 ``TerminateJobObject``。
* POSIX：``setsid`` + 超时后 ``killpg(SIGKILL)``；正常退出后也会
  ``killpg`` 清理进程组中残留的后代。内存硬上限在 Linux 用 ``RLIMIT_AS``；
  Darwin/XNU 不执行 ``RLIMIT_AS``，改用 ``ps -o rss=`` 轮询的 RSS 看门狗，
  进程常驻集越限即 ``killpg``（与 Linux 等价的内存硬上限语义）。

退出码契约：

* ``124``  墙钟到期，整棵树被强制终止；
* ``137``  内存限制触发（Windows 依据作业退出码/峰值内存，POSIX 依据
  ``rusage``/``VmPeak`` 与退出码；macOS 另取 RSS 看门狗实测峰值）；
* 其他    子进程自己的退出码原样透传；
* ``2``    包装器参数、环境或启动错误。

``--json`` 在 stdout 输出单个 JSON 对象（status/exit_code/wall_ms/
peak_rss_kb/limits/command）；子进程的 stdout/stderr 转接到 stderr，
保证 stdout 只有一个 JSON 对象。
"""

from __future__ import annotations

import json
import os
import signal
import subprocess
import sys
import tempfile
import time

IS_WINDOWS = os.name == "nt"
IS_DARWIN = sys.platform == "darwin"

USAGE = """\
usage: run_with_limits.py [--timeout-ms N] [--max-rss-kb N] [--json]
                          [--self-test] -- COMMAND [ARG ...]

  --timeout-ms N   墙钟上限（毫秒）；0 关闭
  --max-rss-kb N   内存硬上限（KiB）；0 关闭
  --json           在 stdout 输出单个 JSON 结果对象，子进程输出转 stderr
  --self-test      运行内置真实子进程自检
  -- COMMAND ...   被包装的命令（必须位于 -- 之后）

exit codes: 124 wall-clock limit, 137 memory limit, child exit code
otherwise, 2 wrapper argument/environment error.
"""


class UsageError(Exception):
    pass


class WrapperError(Exception):
    pass


# ---------------------------------------------------------------------------
# 公共结果结构
# ---------------------------------------------------------------------------


def _result(status, exit_code, wall_ms, peak_rss_kb, timeout_ms, max_rss_kb, command):
    return {
        "status": status,
        "exit_code": exit_code,
        "wall_ms": wall_ms,
        "peak_rss_kb": peak_rss_kb,
        "limits": {
            "timeout_ms": timeout_ms,
            "max_rss_kb": max_rss_kb,
        },
        "command": list(command),
    }


# ---------------------------------------------------------------------------
# Windows: Job Object
# ---------------------------------------------------------------------------

if IS_WINDOWS:
    import ctypes
    from ctypes import wintypes

    _HANDLE = wintypes.HANDLE
    _DWORD = wintypes.DWORD
    _BOOL = wintypes.BOOL
    _SIZE_T = ctypes.c_size_t
    _ULONG_PTR = ctypes.c_size_t
    _LARGE_INTEGER = ctypes.c_longlong

    _JOB_OBJECT_LIMIT_PROCESS_MEMORY = 0x00000100
    _JOB_OBJECT_LIMIT_JOB_MEMORY = 0x00000200
    _JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE = 0x00002000
    _JobObjectBasicAccountingInformation = 1
    _JobObjectExtendedLimitInformation = 9

    # Windows 上可能表示“提交/内存上限”的 NTSTATUS。
    _MEMORY_EXIT_CODES = {
        0xC0000017,  # STATUS_NO_MEMORY
        0xC000012D,  # STATUS_COMMITMENT_LIMIT
        0xC0000044,  # STATUS_QUOTA_EXCEEDED
    }

    class _IO_COUNTERS(ctypes.Structure):
        _fields_ = [
            ("ReadOperationCount", ctypes.c_uint64),
            ("WriteOperationCount", ctypes.c_uint64),
            ("OtherOperationCount", ctypes.c_uint64),
            ("ReadTransferCount", ctypes.c_uint64),
            ("WriteTransferCount", ctypes.c_uint64),
            ("OtherTransferCount", ctypes.c_uint64),
        ]

    class _JOBOBJECT_BASIC_LIMIT_INFORMATION(ctypes.Structure):
        _fields_ = [
            ("PerProcessUserTimeLimit", _LARGE_INTEGER),
            ("PerJobUserTimeLimit", _LARGE_INTEGER),
            ("LimitFlags", _DWORD),
            ("MinimumWorkingSetSize", _SIZE_T),
            ("MaximumWorkingSetSize", _SIZE_T),
            ("ActiveProcessLimit", _DWORD),
            ("Affinity", _ULONG_PTR),
            ("PriorityClass", _DWORD),
            ("SchedulingClass", _DWORD),
        ]

    class _JOBOBJECT_EXTENDED_LIMIT_INFORMATION(ctypes.Structure):
        _fields_ = [
            ("BasicLimitInformation", _JOBOBJECT_BASIC_LIMIT_INFORMATION),
            ("IoInfo", _IO_COUNTERS),
            ("ProcessMemoryLimit", _SIZE_T),
            ("JobMemoryLimit", _SIZE_T),
            ("PeakProcessMemoryUsed", _SIZE_T),
            ("PeakJobMemoryUsed", _SIZE_T),
        ]

    class _JOBOBJECT_BASIC_ACCOUNTING_INFORMATION(ctypes.Structure):
        _fields_ = [
            ("TotalUserTime", _LARGE_INTEGER),
            ("TotalKernelTime", _LARGE_INTEGER),
            ("ThisPeriodTotalUserTime", _LARGE_INTEGER),
            ("ThisPeriodTotalKernelTime", _LARGE_INTEGER),
            ("TotalPageFaultCount", _DWORD),
            ("TotalProcesses", _DWORD),
            ("ActiveProcesses", _DWORD),
            ("TotalTerminatedProcesses", _DWORD),
        ]

    _KERNEL32 = None

    def _kernel32():
        global _KERNEL32
        if _KERNEL32 is not None:
            return _KERNEL32
        k32 = ctypes.WinDLL("kernel32", use_last_error=True)
        k32.CreateJobObjectW.argtypes = [ctypes.c_void_p, ctypes.c_wchar_p]
        k32.CreateJobObjectW.restype = _HANDLE
        k32.SetInformationJobObject.argtypes = [
            _HANDLE,
            ctypes.c_int,
            ctypes.c_void_p,
            _DWORD,
        ]
        k32.SetInformationJobObject.restype = _BOOL
        k32.QueryInformationJobObject.argtypes = [
            _HANDLE,
            ctypes.c_int,
            ctypes.c_void_p,
            _DWORD,
            ctypes.POINTER(_DWORD),
        ]
        k32.QueryInformationJobObject.restype = _BOOL
        k32.AssignProcessToJobObject.argtypes = [_HANDLE, _HANDLE]
        k32.AssignProcessToJobObject.restype = _BOOL
        k32.TerminateJobObject.argtypes = [_HANDLE, _DWORD]
        k32.TerminateJobObject.restype = _BOOL
        k32.CloseHandle.argtypes = [_HANDLE]
        k32.CloseHandle.restype = _BOOL
        k32.OpenProcess.argtypes = [_DWORD, _BOOL, _DWORD]
        k32.OpenProcess.restype = _HANDLE
        k32.GetExitCodeProcess.argtypes = [_HANDLE, ctypes.POINTER(_DWORD)]
        k32.GetExitCodeProcess.restype = _BOOL
        _KERNEL32 = k32
        return k32

    def _win_error(prefix):
        return WrapperError(
            "%s: %s" % (prefix, ctypes.WinError(ctypes.get_last_error()))
        )

    def _windows_spawn_command(command):
        """Windows CreateProcess 不解析不带 .\\ 前缀的相对路径。

        ``subprocess.Popen(['dir/exe', ...])`` 在 cwd 正确时仍会报
        WinError 2；显式加 ``.\\`` 前缀后正常。JSON 中的 command 保留
        调用方原始写法。
        """
        if not command:
            return command
        exe = command[0]
        if (
            (os.sep in exe or "/" in exe)
            and not os.path.isabs(exe)
            and not (
                exe.startswith("./")
                or exe.startswith(".\\")
                or exe.startswith("../")
                or exe.startswith("..\\")
            )
        ):
            exe = "." + os.sep + exe
        exe = exe.replace("/", os.sep)
        normalized = list(command)
        normalized[0] = exe
        return normalized

    class _WindowsJob:
        def __init__(self, max_rss_kb):
            k32 = _kernel32()
            self._k32 = k32
            handle = k32.CreateJobObjectW(None, None)
            if not handle:
                raise _win_error("CreateJobObjectW failed")
            self.handle = handle
            info = _JOBOBJECT_EXTENDED_LIMIT_INFORMATION()
            info.BasicLimitInformation.LimitFlags = (
                _JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
            )
            if max_rss_kb > 0:
                # ProcessMemoryLimit 限制单个进程，JobMemoryLimit 限制整个作业
                # 的提交内存聚合；两者都设，才能让 --max-rss-kb 真正覆盖整棵树，
                # 并与分类读取的 PeakJobMemoryUsed 口径一致。
                info.BasicLimitInformation.LimitFlags |= (
                    _JOB_OBJECT_LIMIT_PROCESS_MEMORY
                    | _JOB_OBJECT_LIMIT_JOB_MEMORY
                )
                info.ProcessMemoryLimit = max_rss_kb * 1024
                info.JobMemoryLimit = max_rss_kb * 1024
            if not k32.SetInformationJobObject(
                self.handle,
                _JobObjectExtendedLimitInformation,
                ctypes.byref(info),
                ctypes.sizeof(info),
            ):
                err = _win_error("SetInformationJobObject failed")
                self.close()
                raise err

        def assign(self, process_handle):
            handle = _HANDLE(int(process_handle))
            if not self._k32.AssignProcessToJobObject(self.handle, handle):
                raise _win_error("AssignProcessToJobObject failed")

        def terminate(self, exit_code=124):
            self._k32.TerminateJobObject(self.handle, _DWORD(exit_code))

        def peak_rss_kb(self):
            info = _JOBOBJECT_EXTENDED_LIMIT_INFORMATION()
            ok = self._k32.QueryInformationJobObject(
                self.handle,
                _JobObjectExtendedLimitInformation,
                ctypes.byref(info),
                ctypes.sizeof(info),
                None,
            )
            if not ok:
                return None
            return int(info.PeakJobMemoryUsed) // 1024

        def active_processes(self):
            info = _JOBOBJECT_BASIC_ACCOUNTING_INFORMATION()
            ok = self._k32.QueryInformationJobObject(
                self.handle,
                _JobObjectBasicAccountingInformation,
                ctypes.byref(info),
                ctypes.sizeof(info),
                None,
            )
            if not ok:
                return None
            return int(info.ActiveProcesses)

        def close(self):
            if getattr(self, "handle", None):
                self._k32.CloseHandle(self.handle)
                self.handle = None

    def _classify_windows(rc, peak_rss_kb, max_rss_kb, timed_out):
        if timed_out:
            return "timeout", 124
        if rc is None:
            return "error", 2
        # 10/20 是求解器已完成的 SAT/UNSAT 结论，不能被内存启发式覆盖。
        if max_rss_kb > 0 and rc != 0 and rc not in (10, 20):
            unsigned = rc & 0xFFFFFFFF if rc < 0 else rc
            triggered = unsigned in _MEMORY_EXIT_CODES
            if peak_rss_kb is not None and peak_rss_kb >= max_rss_kb * 0.95:
                triggered = True
            if triggered:
                return "memory", 137
        return "ok", rc

    def _run_windows(command, timeout_ms, max_rss_kb, stdout, stderr):
        started = time.monotonic()
        job = None
        proc = None
        timed_out = False
        try:
            job = _WindowsJob(max_rss_kb)
            try:
                spawn_command = _windows_spawn_command(command)
                proc = subprocess.Popen(
                    spawn_command, stdout=stdout, stderr=stderr
                )
            except OSError as exc:
                raise WrapperError("failed to start command: %s" % exc)
            try:
                # 必须在 Popen 之后尽快赋值：Python subprocess 不暴露主线程句柄，
                # 无法用 CREATE_SUSPENDED 在赋值后再放行。极短窗口内子进程若已
                # 创建孙进程，可能逃出作业；作业关闭时的 KILL_ON_JOB_CLOSE 仍会
                # 清理已加入作业的整棵树。
                job.assign(proc._handle)
            except BaseException:
                try:
                    proc.kill()
                except OSError:
                    pass
                try:
                    proc.wait(timeout=5)
                except Exception:
                    pass
                raise

            if timeout_ms > 0:
                try:
                    proc.wait(timeout=timeout_ms / 1000.0)
                except subprocess.TimeoutExpired:
                    timed_out = True
                    job.terminate(124)
                    try:
                        proc.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        proc.kill()
                        proc.wait()
            else:
                proc.wait()

            rc = proc.returncode
            peak_rss_kb = job.peak_rss_kb()
            # 查询在作业关闭之前完成；关闭句柄本身会清理残留子进程。
        finally:
            if job is not None:
                job.close()

        wall_ms = int(round((time.monotonic() - started) * 1000))
        status, exit_code = _classify_windows(rc, peak_rss_kb, max_rss_kb, timed_out)
        return _result(
            status,
            exit_code,
            wall_ms,
            peak_rss_kb,
            timeout_ms,
            max_rss_kb,
            command,
        )


# ---------------------------------------------------------------------------
# POSIX: setsid + RLIMIT_AS + killpg
# ---------------------------------------------------------------------------


def _make_posix_preexec(max_rss_kb):
    def _preexec():
        os.setsid()
        if max_rss_kb > 0 and not IS_DARWIN:
            import resource

            limit = max_rss_kb * 1024
            resource.setrlimit(resource.RLIMIT_AS, (limit, limit))
        # Darwin/XNU 不执行 RLIMIT_AS：在此处调用 setrlimit 会在 preexec_fn 内
        # 抛错（subprocess.SubprocessError: Exception occurred in preexec_fn），
        # 并让整棵进程树在启动前就崩溃。macOS 的内存硬上限改由 _posix_wait 中
        # 的 RSS 看门狗（ps -o rss=）实时采样并在越限时 killpg 实施，见下。
        # 其它 POSIX（Linux）仍用 RLIMIT_AS，行为不变。

    return _preexec


def _proc_vm_peak_kb(pid):
    """Linux /proc 的 VmPeak（KiB）；不可用时返回 None。"""
    try:
        with open("/proc/%d/status" % pid, "r", encoding="ascii") as handle:
            for line in handle:
                if line.startswith("VmPeak:"):
                    return int(line.split()[1])
    except OSError:
        return None
    return None


def _proc_rss_kb(pid):
    """Darwin 下用 ``ps -o rss=`` 读取进程当前常驻集（KiB）。

    仅 Darwin 使用：XNU 不执行 RLIMIT_AS，故 macOS 的内存硬上限需要外部看门狗
    轮询实际 RSS，越限即 killpg。非 Darwin 返回 None（Linux 由 RLIMIT_AS + /proc
    VmPeak 处理）。
    """
    if not IS_DARWIN:
        return None
    try:
        out = subprocess.check_output(
            ["ps", "-o", "rss=", "-p", str(pid)],
            stderr=subprocess.DEVNULL,
        )
    except (OSError, subprocess.CalledProcessError):
        return None
    text = out.decode("ascii", "ignore").strip()
    if not text:
        return None
    try:
        return int(text.split()[0])
    except (ValueError, IndexError):
        return None


def _rusage_peak_kb(usage):
    if usage is None:
        return None
    peak = int(usage.ru_maxrss)
    if sys.platform == "darwin":
        peak //= 1024
    return peak


def _decode_wait_status(status):
    if os.WIFEXITED(status):
        return os.WEXITSTATUS(status)
    if os.WIFSIGNALED(status):
        return 128 + os.WTERMSIG(status)
    return 1


def _posix_wait(proc, timeout_ms, max_rss_kb):
    pid = proc.pid
    deadline = (
        time.monotonic() + timeout_ms / 1000.0 if timeout_ms > 0 else None
    )
    vm_peak_kb = None
    # Darwin 没有可执行的 RLIMIT_AS：用 RSS 看门狗轮询 ps 实测常驻集，越限即
    # killpg，从而给出与 Linux RLIMIT_AS 等价的“内存硬上限 + 整树清理”语义。
    rss_watchdog = max_rss_kb > 0 and IS_DARWIN
    rss_peak_kb = None

    if timeout_ms <= 0 and max_rss_kb <= 0:
        wpid, status, usage = os.wait4(pid, 0)
        return status, usage, False, vm_peak_kb, rss_peak_kb

    while True:
        # 先采样再回收：wait4(WNOHANG) 一旦返回 pid，/proc/<pid>/status 就随
        # 回收消失；把 VmPeak 采样放在回收之前，可多覆盖一个轮询窗口，降低
        # “子进程触及上限后快速退出”时的采样竞态。真正的高水位仍由自检子
        # 进程在 MemoryError 后继续存活 5 秒来保证（见 _self_test）。
        if max_rss_kb > 0:
            vm = _proc_vm_peak_kb(pid)
            if vm:
                vm_peak_kb = vm if vm_peak_kb is None else max(vm_peak_kb, vm)
            if rss_watchdog:
                rss = _proc_rss_kb(pid)
                if rss is not None:
                    rss_peak_kb = (
                        rss if rss_peak_kb is None else max(rss_peak_kb, rss)
                    )
                    if rss >= max_rss_kb:
                        try:
                            os.killpg(pid, signal.SIGKILL)
                        except ProcessLookupError:
                            pass
                        wpid, status, usage = os.wait4(pid, 0)
                        return status, usage, False, vm_peak_kb, rss_peak_kb
        wpid, status, usage = os.wait4(pid, os.WNOHANG)
        if wpid == pid:
            return status, usage, False, vm_peak_kb, rss_peak_kb
        if deadline is not None and time.monotonic() >= deadline:
            try:
                os.killpg(pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            wpid, status, usage = os.wait4(pid, 0)
            return status, usage, True, vm_peak_kb, rss_peak_kb
        time.sleep(0.01)


def _classify_posix(rc, peak_rss_kb, vm_peak_kb, max_rss_kb, timed_out):
    if timed_out:
        return "timeout", 124
    # 10/20 是求解器已完成的 SAT/UNSAT 结论，不能被内存启发式覆盖。
    if max_rss_kb > 0 and rc != 0 and rc not in (10, 20):
        rss_hit = (
            peak_rss_kb is not None and peak_rss_kb >= max_rss_kb * 0.95
        )
        vm_hit = (
            vm_peak_kb is not None and vm_peak_kb >= max_rss_kb * 0.95
        )
        if rss_hit or vm_hit:
            return "memory", 137
    return "ok", rc


def _run_posix(command, timeout_ms, max_rss_kb, stdout, stderr):
    started = time.monotonic()
    preexec = _make_posix_preexec(max_rss_kb)
    try:
        proc = subprocess.Popen(
            command,
            stdout=stdout,
            stderr=stderr,
            preexec_fn=preexec,
        )
    except (OSError, subprocess.SubprocessError) as exc:
        raise WrapperError("failed to start command: %s" % exc)

    try:
        status, usage, timed_out, vm_peak_kb, rss_peak_kb = _posix_wait(
            proc, timeout_ms, max_rss_kb
        )
    except BaseException:
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except OSError:
            pass
        try:
            os.waitpid(proc.pid, 0)
        except OSError:
            pass
        raise

    rc = _decode_wait_status(status)
    # 正常结束时也清理进程组中残留的后代，避免直接子进程退出后孙进程逃逸。
    if not timed_out:
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
    # 已经由 wait4 回收；设置 returncode 防止 Popen 析构时再次 waitpid。
    proc.returncode = rc
    peak_rss_kb = _rusage_peak_kb(usage)
    # Darwin 的 RSS 看门狗可能与 wait4 回收竞态，取实测峰值与 rusage 峰值较大者。
    if rss_peak_kb is not None:
        peak_rss_kb = (
            rss_peak_kb if peak_rss_kb is None else max(peak_rss_kb, rss_peak_kb)
        )
    wall_ms = int(round((time.monotonic() - started) * 1000))
    result_status, exit_code = _classify_posix(
        rc, peak_rss_kb, vm_peak_kb, max_rss_kb, timed_out
    )
    return _result(
        result_status,
        exit_code,
        wall_ms,
        peak_rss_kb,
        timeout_ms,
        max_rss_kb,
        command,
    )


# ---------------------------------------------------------------------------
# 入口
# ---------------------------------------------------------------------------


def run_limited(command, timeout_ms, max_rss_kb, stdout=None, stderr=None):
    if IS_WINDOWS:
        return _run_windows(
            command, timeout_ms, max_rss_kb, stdout, stderr
        )
    return _run_posix(command, timeout_ms, max_rss_kb, stdout, stderr)


def _parse_nonnegative(text, option):
    try:
        value = int(text, 10)
    except (TypeError, ValueError):
        raise UsageError("%s expects a non-negative integer, got %r" % (option, text))
    if value < 0:
        raise UsageError("%s expects a non-negative integer, got %r" % (option, text))
    return value


def parse_args(argv):
    timeout_ms = 0
    max_rss_kb = 0
    json_mode = False
    self_test = False
    command = None
    index = 0
    while index < len(argv):
        arg = argv[index]
        if arg == "--":
            command = list(argv[index + 1 :])
            break
        if arg in ("--timeout-ms", "--max-rss-kb"):
            if index + 1 >= len(argv):
                raise UsageError("%s requires a value" % arg)
            value = _parse_nonnegative(argv[index + 1], arg)
            if arg == "--timeout-ms":
                if value >= 0xFFFFFFFF:
                    raise UsageError(
                        "--timeout-ms must be less than 0xFFFFFFFF "
                        "(Windows treats 0xFFFFFFFF as INFINITE)"
                    )
                timeout_ms = value
            else:
                if 0 < value < 4096:
                    raise UsageError(
                        "--max-rss-kb must be 0 or at least 4096 KiB"
                    )
                if value > (1 << 50):
                    raise UsageError("--max-rss-kb is unreasonably large")
                max_rss_kb = value
            index += 2
            continue
        if arg == "--json":
            json_mode = True
            index += 1
            continue
        if arg == "--self-test":
            self_test = True
            index += 1
            continue
        if arg in ("-h", "--help"):
            print(USAGE, end="")
            raise SystemExit(0)
        raise UsageError("unexpected argument %r (command must follow --)" % arg)

    if self_test:
        if command:
            raise UsageError("--self-test does not accept a command")
        return {
            "timeout_ms": timeout_ms,
            "max_rss_kb": max_rss_kb,
            "json": json_mode,
            "self_test": True,
            "command": None,
        }
    if not command:
        raise UsageError("no command; put it after --")
    return {
        "timeout_ms": timeout_ms,
        "max_rss_kb": max_rss_kb,
        "json": json_mode,
        "self_test": False,
        "command": command,
    }


# ---------------------------------------------------------------------------
# PID 探活（tree-kill 自检）
# ---------------------------------------------------------------------------


def _tasklist_alive(pid):
    try:
        proc = subprocess.run(
            ["tasklist", "/FI", "PID eq %d" % pid, "/NH"],
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            timeout=10,
        )
    except (OSError, subprocess.TimeoutExpired):
        return True  # 无法判断时按存活处理，让自检失败而不误报清理成功
    text = proc.stdout.decode("mbcs" if IS_WINDOWS else "utf-8", "replace")
    return str(pid) in text


def _pid_alive(pid):
    if pid <= 0:
        return False
    if IS_WINDOWS:
        k32 = _kernel32()
        handle = k32.OpenProcess(0x1000, False, pid)  # QUERY_LIMITED_INFORMATION
        if not handle:
            if ctypes.get_last_error() == 5:  # ERROR_ACCESS_DENIED
                return _tasklist_alive(pid)
            return False
        try:
            code = _DWORD()
            if not k32.GetExitCodeProcess(handle, ctypes.byref(code)):
                return _tasklist_alive(pid)
            return code.value == 259  # STILL_ACTIVE
        finally:
            k32.CloseHandle(handle)
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False
    except PermissionError:
        return True


# ---------------------------------------------------------------------------
# 自检
# ---------------------------------------------------------------------------


def _self_test(as_json):
    python = sys.executable
    devnull = subprocess.DEVNULL
    cases = []

    def record(name, ok, detail, result=None):
        entry = {"name": name, "ok": bool(ok), "detail": detail}
        if result is not None:
            entry["result"] = result
        cases.append(entry)
        return entry

    def run_case(name, command, timeout_ms, max_rss_kb):
        try:
            return run_limited(
                command, timeout_ms, max_rss_kb, devnull, devnull
            )
        except WrapperError as exc:
            record(name, False, "wrapper error: %s" % exc)
            return None

    # (a) 短超时休眠 -> 124/timeout
    result = run_case(
        "timeout",
        [python, "-I", "-B", "-c", "import time; time.sleep(3)"],
        300,
        0,
    )
    if result is not None:
        ok = (
            result["status"] == "timeout"
            and result["exit_code"] == 124
            and result["wall_ms"] >= 250
            and result["wall_ms"] < 2500
        )
        record(
            "timeout",
            ok,
            "expected timeout/124 under 300ms limit; got %s/%s wall_ms=%s"
            % (result["status"], result["exit_code"], result["wall_ms"]),
            result,
        )

    # (b) 约 256MB 分配 + 64MB 上限 -> 137/memory
    # 按 1 MiB 递增提交：Windows 的 ProcessMemoryLimit 在提交超限时让分配
    # 失败而不是直接杀进程，逐块提交才能把作业峰值推到上限附近，供包装器
    # 依据“非零退出 + 峰值接近上限”分类为 memory。
    #
    # 竞态根治：POSIX 分类依赖 /proc/<pid>/status 的 VmPeak 高水位，包装器
    # 每 10ms 采样一次。原先 `except MemoryError: sys.exit(1)` 会让子进程
    # 在触及上限后立即退出，wait4 回收与采样竞态，偶发把 memory/137 误判为
    # ok/1。现在把 sleep 放在 except 之外：无论是否命中上限，子进程都先存活
    # 5 秒再退出，VmPeak 在整个窗口内可读，137/memory 判定确定化。
    alloc_code = (
        "import sys, time\n"
        "chunks = []\n"
        "hit = False\n"
        "try:\n"
        "    for _ in range(256):\n"
        "        buf = bytearray(1024 * 1024)\n"
        "        for i in range(0, len(buf), 4096):\n"
        "            buf[i] = 1\n"
        "        chunks.append(buf)\n"
        "except MemoryError:\n"
        "    hit = True\n"
        "time.sleep(5)\n"
        "sys.exit(1 if hit else 0)\n"
    )
    result = run_case(
        "memory",
        [python, "-I", "-B", "-c", alloc_code],
        20000,
        65536,
    )
    if result is not None:
        ok = result["status"] == "memory" and result["exit_code"] == 137
        record(
            "memory",
            ok,
            "expected memory/137 under 65536 KiB limit; got %s/%s peak_rss_kb=%s"
            % (
                result["status"],
                result["exit_code"],
                result["peak_rss_kb"],
            ),
            result,
        )

    # (c) 正常退出码透传 -> 7，JSON exit_code=7
    result = run_case(
        "passthrough",
        [python, "-I", "-B", "-c", "import sys; sys.exit(7)"],
        0,
        0,
    )
    if result is not None:
        ok = (
            result["exit_code"] == 7
            and result["status"] == "ok"
            and result["limits"]["timeout_ms"] == 0
            and result["limits"]["max_rss_kb"] == 0
            and result["command"]
            == [python, "-I", "-B", "-c", "import sys; sys.exit(7)"]
        )
        record(
            "passthrough",
            ok,
            "expected ok/7 and self-consistent JSON; got %s/%s"
            % (result["status"], result["exit_code"]),
            result,
        )

    # (d) 整棵进程树清理：子进程再启动一个休眠孙进程，超时后孙进程必须消失
    pid_file = None
    try:
        fd, pid_file = tempfile.mkstemp(prefix="rwwl-tree-", suffix=".pid")
        os.close(fd)
        os.unlink(pid_file)
        tree_code = (
            "import subprocess, sys, time\n"
            "g = subprocess.Popen([sys.executable, '-I', '-B', '-c', "
            "'import time; time.sleep(60)'])\n"
            "open(sys.argv[1], 'w').write(str(g.pid))\n"
            "time.sleep(60)\n"
        )
        result = run_case(
            "tree-kill",
            [python, "-I", "-B", "-c", tree_code, pid_file],
            1500,
            0,
        )
        grandchild = None
        read_error = None
        deadline = time.monotonic() + 2.0
        while time.monotonic() < deadline:
            if os.path.exists(pid_file):
                try:
                    text = open(pid_file, "r", encoding="ascii").read().strip()
                except OSError as exc:
                    text = ""
                    read_error = str(exc)
                if text:
                    grandchild = int(text)
                    break
            time.sleep(0.02)
        alive = _pid_alive(grandchild) if grandchild is not None else None
        # 给作业/进程组一点退出时间，再确认。
        if alive:
            deadline = time.monotonic() + 5.0
            while time.monotonic() < deadline and _pid_alive(grandchild):
                time.sleep(0.05)
            alive = _pid_alive(grandchild)
        if result is None:
            pass
        else:
            ok = (
                result["status"] == "timeout"
                and result["exit_code"] == 124
                and grandchild is not None
                and alive is False
            )
            detail = (
                "expected timeout/124 and grandchild dead; got %s/%s "
                "grandchild=%s alive=%s"
                % (
                    result["status"],
                    result["exit_code"],
                    grandchild,
                    alive,
                )
            )
            if read_error:
                detail += " read_error=%s" % read_error
            record("tree-kill", ok, detail, result)
    finally:
        if pid_file and os.path.exists(pid_file):
            try:
                os.unlink(pid_file)
            except OSError:
                pass

    # (e) Windows 作业聚合内存：父、子同时提交，--max-rss-kb 必须约束整棵树。
    if IS_WINDOWS:
        hog = (
            "import sys, time\n"
            "chunks = []\n"
            "try:\n"
            "    while True:\n"
            "        buf = bytearray(1024 * 1024)\n"
            "        for i in range(0, len(buf), 4096):\n"
            "            buf[i] = 1\n"
            "        chunks.append(buf)\n"
            "except MemoryError:\n"
            "    sys.exit(1)\n"
        )
        tree_mem = (
            "import subprocess, sys\n"
            "g = subprocess.Popen([sys.executable, '-I', '-B', '-c', sys.argv[1]])\n"
            "chunks = []\n"
            "try:\n"
            "    while True:\n"
            "        buf = bytearray(1024 * 1024)\n"
            "        for i in range(0, len(buf), 4096):\n"
            "            buf[i] = 1\n"
            "        chunks.append(buf)\n"
            "except MemoryError:\n"
            "    pass\n"
            "g.wait()\n"
            "sys.exit(1)\n"
        )
        result = run_case(
            "tree-memory",
            [python, "-I", "-B", "-c", tree_mem, hog],
            20000,
            65536,
        )
        if result is not None:
            ok = result["status"] == "memory" and result["exit_code"] == 137
            record(
                "tree-memory",
                ok,
                "expected memory/137 under 65536 KiB job aggregate; "
                "got %s/%s peak_rss_kb=%s"
                % (
                    result["status"],
                    result["exit_code"],
                    result["peak_rss_kb"],
                ),
                result,
            )

    failures = [case for case in cases if not case["ok"]]
    passed = len(cases) - len(failures)

    if as_json:
        payload = {
            "self_test": "pass" if not failures else "fail",
            "passed": passed,
            "total": len(cases),
            "cases": cases,
        }
        print(json.dumps(payload, ensure_ascii=False))
    else:
        for case in cases:
            print(
                "[%s] %s: %s"
                % ("PASS" if case["ok"] else "FAIL", case["name"], case["detail"])
            )
        print(
            "self-test: %s (%d/%d)"
            % ("PASS" if not failures else "FAIL", passed, len(cases))
        )
    return 0 if not failures else 1


# ---------------------------------------------------------------------------
# main
# ---------------------------------------------------------------------------


def _print_human(result):
    print(
        "run_with_limits: status=%s exit_code=%s wall_ms=%s peak_rss_kb=%s"
        % (
            result["status"],
            result["exit_code"],
            result["wall_ms"],
            result["peak_rss_kb"],
        ),
        file=sys.stderr,
    )


def main(argv):
    try:
        options = parse_args(argv)
    except UsageError as exc:
        print("run_with_limits: error: %s" % exc, file=sys.stderr)
        print(USAGE, end="", file=sys.stderr)
        # --json 在解析失败时也要在 stdout 留下单个错误对象，便于机器读取；
        # 只识别 -- 之前的 --json（之后属于子命令）。
        head = argv[: argv.index("--")] if "--" in argv else argv
        if "--json" in head:
            print(
                json.dumps(
                    {
                        "status": "error",
                        "exit_code": 2,
                        "wall_ms": 0,
                        "peak_rss_kb": None,
                        "limits": {"timeout_ms": None, "max_rss_kb": None},
                        "command": [],
                        "error": str(exc),
                    },
                    ensure_ascii=False,
                )
            )
        return 2

    if options["self_test"]:
        return _self_test(options["json"])

    timeout_ms = options["timeout_ms"]
    max_rss_kb = options["max_rss_kb"]
    command = options["command"]
    json_mode = options["json"]

    # --json 时子进程输出转 stderr，保证 stdout 只有一个 JSON 对象。
    child_out = sys.stderr if json_mode else None
    child_err = sys.stderr if json_mode else None

    try:
        result = run_limited(
            command, timeout_ms, max_rss_kb, child_out, child_err
        )
    except WrapperError as exc:
        print("run_with_limits: error: %s" % exc, file=sys.stderr)
        result = _result(
            "error",
            2,
            0,
            None,
            timeout_ms,
            max_rss_kb,
            command,
        )
    except KeyboardInterrupt:
        # run_limited 的 finally 已关闭作业/进程组；按中断约定退出。
        return 130

    if json_mode:
        print(json.dumps(result, ensure_ascii=False))
    else:
        _print_human(result)
    return result["exit_code"]


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#ifdef _WIN32
#include <fcntl.h>
#include <io.h>
#include <windows.h>
#else
#include <sys/resource.h>
#endif

#include "moonbit.h"

MOONBIT_FFI_EXPORT uint64_t quiescent_open_input(const uint8_t *path) {
#ifdef _WIN32
  int length = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
                                   (const char *)path, -1, NULL, 0);
  if (length == 0) return 0;
  wchar_t *wide_path = malloc((size_t)length * sizeof(*wide_path));
  if (wide_path == NULL) return 0;
  FILE *file = NULL;
  if (MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
                          (const char *)path, -1, wide_path, length) != 0) {
    file = _wfopen(wide_path, L"rb");
  }
  free(wide_path);
#else
  FILE *file = fopen((const char *)path, "rb");
#endif
  return (uint64_t)(uintptr_t)file;
}

MOONBIT_FFI_EXPORT int32_t quiescent_read_input(uint64_t handle,
                                                uint8_t *buffer,
                                                int32_t length) {
#ifdef _WIN32
  if (handle == 0 && _setmode(_fileno(stdin), _O_BINARY) == -1) return -1;
#endif
  FILE *file = handle == 0 ? stdin : (FILE *)(uintptr_t)handle;
  size_t count = fread(buffer, 1, (size_t)length, file);
  return ferror(file) ? -1 : (int32_t)count;
}

MOONBIT_FFI_EXPORT void quiescent_close_input(uint64_t handle) {
  if (handle != 0) fclose((FILE *)(uintptr_t)handle);
}

MOONBIT_FFI_EXPORT int32_t quiescent_write_output(const uint8_t *buffer,
                                                  int32_t length,
                                                  int32_t diagnostic) {
  FILE *file = diagnostic ? stderr : stdout;
  return fwrite(buffer, 1, (size_t)length, file) == (size_t)length ? 0 : -1;
}

MOONBIT_FFI_EXPORT int32_t quiescent_flush_output(void) {
  return fflush(stdout);
}

// 进程生命周期内的峰值常驻内存（KB）。Windows 通过 kernel32 动态解析
// K32GetProcessMemoryInfo，避免额外的 psapi 链接依赖；POSIX 使用 getrusage。
MOONBIT_FFI_EXPORT int64_t quiescent_peak_rss_kb(void) {
#ifdef _WIN32
  typedef struct {
    DWORD cb;
    SIZE_T PageFaultCount;
    SIZE_T PeakWorkingSetSize;
    SIZE_T WorkingSetSize;
    SIZE_T QuotaPeakPagedPoolUsage;
    SIZE_T QuotaPagedPoolUsage;
    SIZE_T QuotaPeakNonPagedPoolUsage;
    SIZE_T QuotaNonPagedPoolUsage;
    SIZE_T PagefileUsage;
    SIZE_T PeakPagefileUsage;
  } quiescent_pmc;
  typedef BOOL(WINAPI * quiescent_gpmi_fn)(HANDLE, quiescent_pmc *, DWORD);
  HMODULE kernel32 = GetModuleHandleA("kernel32.dll");
  if (kernel32 == NULL) return -1;
  quiescent_gpmi_fn gpmi = (quiescent_gpmi_fn)(void *)GetProcAddress(
      kernel32, "K32GetProcessMemoryInfo");
  if (gpmi == NULL) return -1;
  quiescent_pmc counters;
  counters.cb = sizeof(counters);
  if (!gpmi(GetCurrentProcess(), &counters, sizeof(counters))) return -1;
  return (int64_t)(counters.PeakWorkingSetSize / 1024);
#else
  struct rusage usage;
  if (getrusage(RUSAGE_SELF, &usage) != 0) return -1;
#ifdef __APPLE__
  return (int64_t)(usage.ru_maxrss / 1024);
#else
  return (int64_t)usage.ru_maxrss;
#endif
#endif
}

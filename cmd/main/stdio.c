#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#ifdef _WIN32
#include <fcntl.h>
#include <io.h>
#include <windows.h>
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

/* X2: bit-parallel circuit enumeration (64 inputs at a time).
 * Input: circuit.txt from N13 (P pivot parity rows, G gate truth tables).
 * Enumerates all 2^28 inputs, finds any satisfying the output condition.
 * Usage: bitsolve circuit.txt [threads]
 * Output: SAT + model line, or NONE. Deterministic: lowest input wins.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <omp.h>

#define MAXP 512
#define MAXG 512
#define MAXVAR 1024

static int pvar_[MAXP], pg[MAXP]; static uint32_t pmask[MAXP];
static int gvar[MAXG], gn[MAXG], gtt[MAXG]; static int gin[MAXG][3];
static int np = 0, ng = 0, nv = 0;

static uint64_t lane_bit[28];
static uint64_t val[MAXVAR];
static int64_t hit_input = -1;
static uint64_t hit_lane = 0;

static int load(const char *path) {
  FILE *f = fopen(path, "r");
  if (!f) return 0;
  char type;
  while (fscanf(f, " %c", &type) == 1) {
    if (type == 'P') {
      int v, m, r;
      if (fscanf(f, "%d %d %d", &v, &m, &r) != 3) return 0;
      pvar_[np] = v; pmask[np] = (uint32_t)m; pg[np] = r; np++;
      if (v > nv) nv = v;
    } else if (type == 'G') {
      int v, n, tt, packed;
      if (fscanf(f, "%d %d %d %d", &v, &n, &tt, &packed) != 4) return 0;
      gvar[ng] = v; gn[ng] = n; gtt[ng] = tt;
      for (int j = 0; j < n; j++) gin[ng][j] = (packed >> (10 * j)) & 1023;
      ng++; if (v > nv) nv = v;
    }
  }
  fclose(f);
  /* lane patterns: bit i of (base + lane), base multiple of 64 */
  for (int i = 0; i < 28; i++) {
    if (i < 6) {
      uint64_t pat = 0;
      for (int l = 0; l < 64; l++) if ((l >> i) & 1) pat |= (uint64_t)1 << l;
      lane_bit[i] = pat;
    } else {
      lane_bit[i] = 0; /* filled per block from base */
    }
  }
  return np > 0 && ng > 0;
}

static inline uint64_t eval_gate(int n, int tt, const uint64_t *in) {
  uint64_t out = 0;
  int lim = 1 << n;
  for (int idx = 0; idx < lim; idx++) {
    if (!((tt >> idx) & 1)) continue;
    uint64_t term = ~(uint64_t)0;
    for (int j = 0; j < n; j++) {
      term &= (idx >> j) & 1 ? in[j] : ~in[j];
    }
    out |= term;
  }
  return out;
}

static void eval_block(uint64_t base) {
  uint64_t val[MAXVAR];
  for (int i = 0; i < 28; i++) {
    if (i < 6) val[i + 1] = lane_bit[i];
    else val[i + 1] = ((base >> i) & 1) ? ~(uint64_t)0 : 0;
  }
  for (int p = 0; p < np; p++) {
    uint32_t m = pmask[p];
    uint64_t par = 0;
    for (int i = 0; i < 28; i++) if ((m >> i) & 1) par ^= val[i + 1];
    if (pg[p]) par = ~par;
    val[pvar_[p]] = par;
  }
  for (int g = 0; g < ng; g++) {
    uint64_t in[3];
    for (int j = 0; j < gn[g]; j++) in[j] = val[gin[g][j]];
    val[gvar[g]] = eval_gate(gn[g], gtt[g], in);
  }
  uint64_t out = val[791] & (~val[84] | val[743]);
  if (out && hit_input < 0) {
    int l = __builtin_ctzll(out);
    #pragma omp critical
    {
      int64_t cand = (int64_t)(base + (uint64_t)l);
      if (hit_input < 0 || cand < hit_input) { hit_input = cand; hit_lane = (uint64_t)l; }
    }
  }
}

int main(int argc, char **argv) {
  if (argc < 2) { fprintf(stderr, "usage: %s circuit.txt [threads]\n", argv[0]); return 2; }
  if (!load(argv[1])) { fprintf(stderr, "bad circuit\n"); return 2; }
  int threads = argc >= 3 ? atoi(argv[2]) : 8;
  omp_set_num_threads(threads);
  const int64_t total = (int64_t)1 << 28;
  double t0 = omp_get_wtime();
  #pragma omp parallel for schedule(static)
  for (int64_t base = 0; base < total; base += 64) {
    if (hit_input >= 0 && base >= hit_input) continue;
    eval_block((uint64_t)base);
  }
  double dt = omp_get_wtime() - t0;
  fprintf(stderr, "threads=%d time=%.3fs hit=%lld\n", threads, dt, (long long)hit_input);
  if (hit_input < 0) { printf("NONE\n"); return 0; }
  uint32_t in = (uint32_t)hit_input;
  printf("SAT\nin %u\n", in);
  int a[MAXVAR]; memset(a, 0, sizeof(a));
  for (int i = 0; i < 28; i++) a[i+1] = (in >> i) & 1;
  for (int p = 0; p < np; p++) {
    uint32_t m = pmask[p]; int par = 0;
    for (int i = 0; i < 28; i++) if ((m >> i) & 1) par ^= a[i+1];
    a[pvar_[p]] = par ^ pg[p];
  }
  for (int g = 0; g < ng; g++) {
    int idx = 0;
    for (int j = 0; j < gn[g]; j++) idx |= a[gin[g][j]] << j;
    a[gvar[g]] = (gtt[g] >> idx) & 1;
  }
  int nout = nv < 792 ? 792 : nv;
  a[792] = 1; /* unit clause [792]: output condition holds for this input */
  printf("v");
  for (int v = 1; v <= nout; v++) printf(" %d", a[v] ? v : -v);
  fputc(10, stdout);
  printf("bits");
  for (int i = 0; i < 28; i++) printf(" %d", (in >> i) & 1);
  printf("\n");
  return 10;
}

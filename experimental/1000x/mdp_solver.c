/* X1: deterministic XOR-aware CDCL prototype for circuit-like CNFs.
 * DIMACS in, detects complete XOR groups; propagates CNF (2-watch) and XOR
 * groups; learns 1UIP clauses using original clauses as reasons (CNF or XOR).
 * Usage: mdp_solver <cnf> [--max-conflicts N]
 * Exit: 10 SAT, 20 UNSAT, 0 UNKNOWN. Model is self-checked before SAT.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <time.h>

#define MAXLITS 64

typedef struct { int *lits; int size; int w0, w1; } Clause;

static int nvars = 0;
static Clause *clauses = NULL;
static int nclauses = 0, capclauses = 0;
static int *learnt_start = NULL, *learnt_n = NULL, *learnt_cap = NULL; /* per var occurrences (unused) */

static int8_t *assignv = NULL;
static int *levelv = NULL;      /* decision level */
static int *reasonv = NULL;     /* clause id, -1 decision/root */
static int8_t *phasev = NULL;   /* saved phase */
static int *trail = NULL; static int trail_n = 0;
static int qhead = 0;
static int *trail_lim = NULL; static int decision_level = 0;

static int **watch = NULL; static int *watch_n = NULL, *watch_cap = NULL;

static void die(const char *m) { fprintf(stderr, "error: %s\n", m); exit(2); }

static int lit_index(int lit) { int v = lit < 0 ? -lit : lit; return 2*(v-1) + (lit < 0 ? 1 : 0); }
static int value_lit(int lit) {
  int v = lit < 0 ? -lit : lit;
  int a = assignv[v];
  if (a < 0) return -1;
  return lit > 0 ? a : 1 - a;
}

static void watch_add(int lit, int ci) {
  int idx = lit_index(lit);
  if (watch_n[idx] == watch_cap[idx]) {
    watch_cap[idx] = watch_cap[idx] ? watch_cap[idx] * 2 : 4;
    watch[idx] = (int*)realloc(watch[idx], sizeof(int) * watch_cap[idx]);
    if (!watch[idx]) die("oom watch");
  }
  watch[idx][watch_n[idx]++] = ci;
}

typedef struct { int k; int *vars; int rhs; int unassigned; int parity; int *cmap; int map_n; } Xor;
static Xor *xors = NULL; static int nxors = 0, capxors = 0;
static int **var_xors = NULL; static int *var_xors_n = NULL;

static void add_xor(int k, const int *vars, int rhs, int *cmap, int map_n) {
  if (nxors == capxors) { capxors = capxors ? capxors*2 : 256; xors = realloc(xors, sizeof(Xor)*capxors); if(!xors) die("oom xor"); }
  Xor *g = &xors[nxors];
  g->k = k; g->vars = malloc(sizeof(int)*k); memcpy(g->vars, vars, sizeof(int)*k);
  g->rhs = rhs; g->unassigned = k; g->parity = 0;
  g->cmap = cmap; g->map_n = map_n;
  for (int i=0;i<k;i++) {
    int v = vars[i];
    var_xors[v] = realloc(var_xors[v], sizeof(int)*(var_xors_n[v]+1));
    var_xors[v][var_xors_n[v]++] = nxors;
  }
  nxors++;
}

static int read_cnf(const char *path) {
  FILE *f = fopen(path, "r");
  if (!f) return 0;
  char line[1<<16];
  int clause_buf[MAXLITS]; int cbn = 0;
  while (fgets(line, sizeof line, f)) {
    if (line[0]=='c' || line[0]=='%' || line[0]=='\n' || line[0]=='\r') continue;
    if (line[0]=='p') { int nv, nc; if (sscanf(line, "p cnf %d %d", &nv, &nc) >= 2) nvars = nv; continue; }
    char *p = line;
    while (*p) {
      while (*p==' '||*p=='\t'||*p=='\n'||*p=='\r') p++;
      if (!*p) break;
      int lit = (int)strtol(p, &p, 10);
      if (lit == 0) {
        if (cbn == 0) continue;
        if (nclauses == capclauses) { capclauses = capclauses?capclauses*2:1024; clauses = realloc(clauses, sizeof(Clause)*capclauses); if(!clauses) die("oom clauses"); }
        Clause *c = &clauses[nclauses];
        c->lits = malloc(sizeof(int)*cbn); memcpy(c->lits, clause_buf, sizeof(int)*cbn);
        c->size = cbn; c->w0 = 0; c->w1 = cbn > 1 ? 1 : 0;
        nclauses++; cbn = 0;
      } else {
        if (cbn >= MAXLITS) die("clause too long");
        clause_buf[cbn++] = lit;
      }
    }
  }
  fclose(f);
  return 1;
}

static int enqueue(int lit, int reason) {
  int v = lit < 0 ? -lit : lit;
  int want = lit > 0 ? 1 : 0;
  if (assignv[v] >= 0) return assignv[v] == want ? 1 : 0;
  if (reason >= 0) {
    Clause *rc = &clauses[reason];
    int has = 0, bad = 0;
    for (int z=0; z<rc->size; z++) {
      if (rc->lits[z] == lit) has = 1;
      else if (value_lit(rc->lits[z]) != 0) bad = 1;
    }
    if (!has || bad) {
      fprintf(stderr, "INVALID REASON lit=%d reason=%d lits:", lit, reason);
      for (int z=0; z<rc->size; z++) fprintf(stderr, " %d", rc->lits[z]);
      fputc(10, stderr);
      exit(3);
    }
  }
  assignv[v] = (int8_t)want;
  levelv[v] = decision_level;
  reasonv[v] = reason;
  phasev[v] = (int8_t)want;
  trail[trail_n++] = lit;
  for (int i=0;i<var_xors_n[v];i++) {
    Xor *g = &xors[var_xors[v][i]];
    g->unassigned--;
    if (want) g->parity ^= 1;
  }
  return 1;
}

static void undo_to(int mark) {
  while (trail_n > mark) {
    int lit = trail[--trail_n];
    int v = lit < 0 ? -lit : lit;
    int was = lit > 0 ? 1 : 0;
    assignv[v] = -1;
    levelv[v] = -1;
    reasonv[v] = -1;
    for (int i=0;i<var_xors_n[v];i++) {
      Xor *g = &xors[var_xors[v][i]];
      g->unassigned++;
      if (was) g->parity ^= 1;
    }
  }
  if (qhead > trail_n) qhead = trail_n;
}

static void cancel_until(int lvl) {
  if (decision_level <= lvl) return;
  undo_to(trail_lim[lvl + 1]);
  decision_level = lvl;
}

/* XOR reason lookup */
static int xor_reason_unit(Xor *x, int pos, int want) {
  if (!x->cmap || x->k > 12) return -2;
  uint32_t mask = 0;
  for (int j=0;j<x->k;j++) {
    int v = x->vars[j];
    if (j == pos) { if (want) mask |= 1u<<j; }
    else if (assignv[v] == 0) mask |= 1u<<j; /* positive literal false */
    /* var true -> negative literal false -> bit 0 */
  }
  return x->cmap[mask] ? x->cmap[mask] : -2;
}

static int xor_reason_conflict(Xor *x) {
  if (!x->cmap || x->k > 12) return -2;
  uint32_t mask = 0;
  for (int j=0;j<x->k;j++) if (assignv[x->vars[j]] == 0) mask |= 1u<<j;
  return x->cmap[mask] ? x->cmap[mask] : -2;
}

/* returns 1 ok, 0 conflict (sets *conflict_clause) */
static int propagate_cnf(int *conflict_clause) {
  while (qhead < trail_n) {
    int lit = trail[qhead++];
    int fl = -lit;
    int idx = lit_index(fl);
    int i = 0;
    while (i < watch_n[idx]) {
      int ci = watch[idx][i];
      Clause *c = &clauses[ci];
      if (c->size == 1) { *conflict_clause = ci; return 0; }
      int w0 = c->w0, w1 = c->w1;
      int ow;
      if (c->lits[w0] == fl) ow = w1;
      else if (c->lits[w1] == fl) { int t=w0; w0=w1; w1=t; ow=w1; c->w0=w0; c->w1=w1; }
      else { watch[idx][i] = watch[idx][--watch_n[idx]]; continue; }
      if (value_lit(c->lits[ow]) == 1) { i++; continue; }
      int found = -1;
      for (int j=0;j<c->size;j++) {
        if (j==w0 || j==w1) continue;
        if (value_lit(c->lits[j]) != 0) { found = j; break; }
      }
      if (found >= 0) {
        if (c->lits[w0] == fl) w0 = found; else w1 = found;
        c->w0 = w0; c->w1 = w1;
        watch[idx][i] = watch[idx][--watch_n[idx]];
        watch_add(c->lits[found], ci);
        continue;
      }
      if (!enqueue(c->lits[ow], ci)) { *conflict_clause = ci; return 0; }
      i++;
    }
  }
  return 1;
}

static int propagate(int *conflict_clause) {
  for (;;) {
    if (!propagate_cnf(conflict_clause)) return 0;
    int changed = 0;
    for (int g=0; g<nxors; g++) {
      Xor *x = &xors[g];
      if (x->unassigned == 0) {
        if (x->parity != x->rhs) {
          int ci = xor_reason_conflict(x);
          if (ci < 0) { fprintf(stderr, "xor conflict without reason (k=%d)\n", x->k); exit(3); }
          *conflict_clause = ci; return 0;
        }
      } else if (x->unassigned == 1) {
        int pos = -1;
        for (int j=0;j<x->k;j++) if (assignv[x->vars[j]] < 0) { pos = j; break; }
        int uv = x->vars[pos];
        int want = x->rhs ^ x->parity;
        int ci = xor_reason_unit(x, pos, want);
        if (ci < 0) { fprintf(stderr, "xor unit without reason (k=%d)\n", x->k); exit(3); }
        if (!enqueue(want ? uv : -uv, ci)) { *conflict_clause = ci; return 0; }
        changed = 1;
      }
    }
    if (!changed) return 1;
  }
}


static int8_t *modelv = NULL;
static int load_model(const char *path) {
  FILE *f = fopen(path, "r");
  if (!f) return 0;
  modelv = calloc(nvars+1, 1);
  char buf[1<<20];
  while (fgets(buf, sizeof buf, f)) {
    if (buf[0] != 'v') continue;
    char *q = buf+1;
    while (*q) {
      while (*q==' '||*q==10||*q==13||*q==9) q++;
      if (!*q) break;
      long lit = strtol(q, &q, 10);
      if (!lit) break;
      int v = lit < 0 ? (int)-lit : (int)lit;
      if (v <= nvars) modelv[v] = lit > 0 ? 1 : 0;
    }
    break;
  }
  fclose(f);
  return 1;
}
static void check_learnt(int *lits, int sz) {
  if (!modelv) return;
  int sat = 0;
  for (int i=0;i<sz;i++) {
    int lit = lits[i]; int v = lit<0?-lit:lit;
    if ((modelv[v] == 1) == (lit > 0)) { sat = 1; break; }
  }
  if (!sat) {
    fprintf(stderr, "UNSOUND LEARNT:");
    for (int i=0;i<sz;i++) fprintf(stderr, " %d", lits[i]);
    fputc(10, stderr);
    exit(3);
  }
}

static int *seen = NULL;
static int *touched = NULL;
static int touched_n = 0;

/* 1UIP analysis; returns learnt size, fills learnt[], sets *btlevel. */
static int analyze(int confl, int *learnt, int *btlevel) {
  int pathC = 0, p = 0, sz = 1; /* slot 0 reserved for the asserting literal */
  int idx = trail_n - 1;
  int ci = confl;
  touched_n = 0;
  memset(seen, 0, (nvars+1) * sizeof(int));
  for (;;) {
    Clause *c = &clauses[ci];
    for (int i=0;i<c->size;i++) {
      int q = c->lits[i];
      int v = q < 0 ? -q : q;
      if (v == (p < 0 ? -p : p)) continue;
      if (!seen[v] && levelv[v] > 0) {
        seen[v] = 1;
        touched[touched_n++] = v;
        if (levelv[v] == decision_level) pathC++;
        else {
          learnt[sz++] = q;
          if (getenv("X1_DEBUG")) fprintf(stderr, "  add q=%d lvl=%d sz=%d", q, levelv[v], sz);
          if (getenv("X1_DEBUG")) fputc(10, stderr);
        }
      }
    }
    while (idx >= 0) {
      int v = trail[idx] < 0 ? -trail[idx] : trail[idx];
      if (seen[v]) break;
      idx--;
    }
    if (idx < 0) { fprintf(stderr, "analyze underflow\n"); exit(3); }
    p = trail[idx];
    int pv = p < 0 ? -p : p;
    if (getenv("X1_DEBUG")) {
      fprintf(stderr, "  analyze iter ci=%d p=%d lvl=%d pathC=%d lits:", ci, p, levelv[pv], pathC);
      for (int z=0;z<clauses[ci].size;z++) fprintf(stderr, " %d(l%d)", clauses[ci].lits[z], levelv[abs(clauses[ci].lits[z])]);
      fputc(10, stderr);
    }
    seen[pv] = 0;
    idx--;
    pathC--;
    if (pathC <= 0) break;
    ci = reasonv[pv];
    if (ci < 0) { fprintf(stderr, "decision in analyze\n"); exit(3); }
  }
  learnt[0] = -p;
  int bt = 0;
  for (int i=1;i<sz;i++) {
    int v = learnt[i] < 0 ? -learnt[i] : learnt[i];
    if (levelv[v] > bt) bt = levelv[v];
  }
  for (int i=0;i<touched_n;i++) seen[touched[i]] = 0;
  *btlevel = bt;
  return sz;
}

static int add_clause(int *lits, int sz) {
  if (nclauses == capclauses) { capclauses = capclauses?capclauses*2:1024; clauses = realloc(clauses, sizeof(Clause)*capclauses); if(!clauses) die("oom clauses"); }
  Clause *c = &clauses[nclauses];
  c->lits = malloc(sizeof(int)*sz); memcpy(c->lits, lits, sizeof(int)*sz);
  c->size = sz; c->w0 = 0; c->w1 = sz > 1 ? 1 : 0;
  int ci = nclauses++;
  if (sz == 1) { watch_add(c->lits[0], ci); watch_add(c->lits[0], ci); }
  else { watch_add(c->lits[0], ci); watch_add(c->lits[1], ci); }
  return ci;
}

static long long nodes = 0, conflicts = 0;
static long long max_conflicts = 0;

static int all_assigned(void) {
  for (int v=1; v<=nvars; v++) if (assignv[v] < 0) return 0;
  return 1;
}

static int pick_var(void) {
  int free_max = nvars < 28 ? nvars : 28;
  for (int v=1; v<=free_max; v++) if (assignv[v] < 0) return v;
  for (int v=free_max+1; v<=nvars; v++) if (assignv[v] < 0) return v;
  return 0;
}

static int check_model(void) {
  for (int i=0;i<nclauses;i++) {
    Clause *c = &clauses[i];
    if (c->size <= 0) return 0;
    int sat = 0;
    for (int j=0;j<c->size;j++) if (value_lit(c->lits[j]) == 1) { sat = 1; break; }
    if (!sat) return 0;
  }
  return 1;
}

static int cdcl(void) {
  int conflict = -1;
  int *learnt = malloc(sizeof(int)*(nvars+1));
  for (;;) {
    if (!propagate(&conflict)) {
      conflicts++;
      if (max_conflicts && conflicts > max_conflicts) { free(learnt); return -1; }
      if (decision_level == 0) { free(learnt); return 0; }
      int bt;
      int sz = analyze(conflict, learnt, &bt);
      if (getenv("X1_DEBUG")) {
        fprintf(stderr, "conflict level=%d ci=%d size=%d:", decision_level, conflict, clauses[conflict].size);
        for (int z=0; z<clauses[conflict].size; z++) {
          int q = clauses[conflict].lits[z];
          fprintf(stderr, " %d(l%d)", q, levelv[q < 0 ? -q : q]);
        }
        fprintf(stderr, " -> learnt sz=%d bt=%d:", sz, bt);
        for (int z=0; z<sz; z++) {
          int q = learnt[z];
          fprintf(stderr, " %d(l%d)", q, levelv[q < 0 ? -q : q]);
        }
        fprintf(stderr, "\n");
      }
      cancel_until(bt);
      int ci = add_clause(learnt, sz);
      check_learnt(learnt, sz);
      if (!enqueue(learnt[0], ci)) {
        if (getenv("X1_DEBUG")) fprintf(stderr, "assert failed first=%d level=%d\n", learnt[0], decision_level);
        free(learnt); return 0;
      }
    } else {
      if (all_assigned()) { free(learnt); return check_model() ? 1 : -2; }
      int v = pick_var();
      if (!v) { free(learnt); return check_model() ? 1 : -2; }
      nodes++;
      decision_level++;
      trail_lim[decision_level] = trail_n;
      int want = phasev[v] ? phasev[v] : 1;
      if (!enqueue(want ? v : -v, -1)) { free(learnt); return 0; }
    }
  }
}

int main(int argc, char **argv) {
  if (argc < 2) { fprintf(stderr, "usage: %s <cnf> [--max-conflicts N]\n", argv[0]); return 2; }
  if (argc >= 4 && !strcmp(argv[2], "--max-conflicts")) max_conflicts = atoll(argv[3]);
  if (!read_cnf(argv[1])) die("cannot read cnf");
  if (getenv("X1_MODEL")) { if (!load_model(getenv("X1_MODEL"))) die("bad model"); }
  if (!nvars) die("no p line");
  assignv = malloc(sizeof(int8_t)*(nvars+1)); memset(assignv, -1, sizeof(int8_t)*(nvars+1));
  levelv = malloc(sizeof(int)*(nvars+1)); memset(levelv, -1, sizeof(int)*(nvars+1));
  reasonv = malloc(sizeof(int)*(nvars+1)); memset(reasonv, -1, sizeof(int)*(nvars+1));
  phasev = calloc(nvars+1, 1);
  seen = calloc(nvars+1, sizeof(int)); touched = malloc(sizeof(int)*(nvars+1));
  trail = malloc(sizeof(int)*(nvars+1));
  trail_lim = malloc(sizeof(int)*(nvars+2));
  watch = calloc(2*nvars, sizeof(int*)); watch_n = calloc(2*nvars, sizeof(int)); watch_cap = calloc(2*nvars, sizeof(int));
  var_xors = calloc(nvars+1, sizeof(int*)); var_xors_n = calloc(nvars+1, sizeof(int));
  trail_lim[0] = 0;

  for (int ci=0; ci<nclauses; ci++) {
    Clause *c = &clauses[ci];
    if (c->size == 0) { printf("UNSAT\n"); return 20; }
    if (c->size == 1) {
      if (!enqueue(c->lits[0], -1)) { printf("UNSAT\n"); return 20; }
      watch_add(c->lits[0], ci); watch_add(c->lits[0], ci);
    } else {
      c->w0 = 0; c->w1 = 1;
      watch_add(c->lits[0], ci); watch_add(c->lits[1], ci);
    }
  }

  /* XOR detection */
  int *used = calloc(nclauses, sizeof(int));
  int max_group = 1 << 13;
  int *idxs = malloc(sizeof(int)*max_group);
  uint32_t *masks = malloc(sizeof(uint32_t)*max_group);
  int *cmap_buf = malloc(sizeof(int)*(1<<13));
  if (!idxs || !masks || !cmap_buf) die("oom grouping");
  for (int i=0;i<nclauses;i++) {
    if (used[i]) continue;
    Clause *c = &clauses[i];
    int k = c->size;
    if (k < 2 || k > 12) continue;
    int vs[MAXLITS];
    for (int j=0;j<k;j++) vs[j] = c->lits[j] < 0 ? -c->lits[j] : c->lits[j];
    for (int a=0;a<k;a++) for (int b=a+1;b<k;b++) if (vs[b]<vs[a]) { int t=vs[a]; vs[a]=vs[b]; vs[b]=t; }
    int dup=0; for (int a=1;a<k;a++) if (vs[a]==vs[a-1]) dup=1;
    if (dup) continue;
    int nidx=0;
    for (int j=i;j<nclauses;j++) {
      Clause *d = &clauses[j];
      if (d->size != k) continue;
      int vs2[MAXLITS];
      for (int a=0;a<k;a++) vs2[a] = d->lits[a] < 0 ? -d->lits[a] : d->lits[a];
      for (int a=0;a<k;a++) for (int b=a+1;b<k;b++) if (vs2[b]<vs2[a]) { int t=vs2[a]; vs2[a]=vs2[b]; vs2[b]=t; }
      if (memcmp(vs, vs2, sizeof(int)*k)) continue;
      if (nidx >= max_group) { nidx = -1; break; }
      idxs[nidx++] = j;
    }
    if (nidx < 0) continue;
    int need = 1 << (k-1);
    if (nidx != need) continue;
    int seen_n=0, par=-1, ok=1;
    for (int t=0;t<nidx;t++) {
      Clause *d = &clauses[idxs[t]];
      uint32_t mask=0;
      for (int a=0;a<k;a++) {
        for (int b=0;b<k;b++) {
          int lv = d->lits[b] < 0 ? -d->lits[b] : d->lits[b];
          if (lv == vs[a]) { if (d->lits[b] > 0) mask |= 1u<<a; break; }
        }
      }
      for (int s=0;s<seen_n;s++) if (masks[s]==mask) { ok=0; break; }
      if (!ok) break;
      masks[seen_n++] = mask;
      int p = __builtin_popcount(mask) & 1;
      if (par < 0) par = p; else if (par != p) { ok=0; break; }
    }
    if (!ok || seen_n != need || par < 0) continue;
    int rhs = 1 ^ (k & 1) ^ par;
    int map_n = 1 << k;
    for (int m=0;m<map_n;m++) cmap_buf[m] = 0;
    for (int t=0;t<nidx;t++) cmap_buf[masks[t]] = idxs[t] + 1; /* store id+1, 0 = absent */
    int *cmap = malloc(sizeof(int)*map_n); memcpy(cmap, cmap_buf, sizeof(int)*map_n);
    add_xor(k, vs, rhs, cmap, map_n);
    for (int t=0;t<nidx;t++) used[idxs[t]] = 1;
  }
  /* convert cmap id+1 -> id */
  for (int g=0;g<nxors;g++) for (int m=0;m<xors[g].map_n;m++) if (xors[g].cmap[m]) xors[g].cmap[m]--;

  /* absorb units into XOR counters */
  for (int g=0; g<nxors; g++) {
    Xor *x = &xors[g];
    x->unassigned = x->k;
    x->parity = 0;
    for (int j=0;j<x->k;j++) {
      int v = x->vars[j];
      if (assignv[v] >= 0) { x->unassigned--; if (assignv[v] == 1) x->parity ^= 1; }
    }
  }

  if (!propagate(&(int){-1})) { printf("UNSAT\n"); return 20; }
  clock_t t0 = clock();
  int r = cdcl();
  double wall = (double)(clock()-t0)/CLOCKS_PER_SEC;
  fprintf(stderr, "conflicts=%lld decisions=%lld vars=%d clauses=%d xors=%d time=%.3fs\n",
          conflicts, nodes, nvars, nclauses, nxors, wall);
  if (r < 0) { printf("UNKNOWN\n"); return 0; }
  if (r == 0) { printf("UNSAT\n"); return 20; }
  if (r == -2) { printf("UNSOUND\n"); return 3; }
  printf("SAT\nv");
  for (int v=1; v<=nvars; v++) printf(" %d", assignv[v] ? v : -v);
  printf("\n");
  return 10;
}

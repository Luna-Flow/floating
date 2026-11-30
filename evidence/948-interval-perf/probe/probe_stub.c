#include <moonbit.h>
#include <stdio.h>
#include <stdint.h>
#include <unistd.h>
#include <libproc.h>
#include <sys/resource.h>
unsigned long long mbw_count = 0, mbw_bytes = 0;
uint64_t probe_instr(void) {
  struct rusage_info_v4 ri;
  proc_pid_rusage(getpid(), RUSAGE_INFO_V4, (rusage_info_t *)&ri);
  return ri.ri_instructions;
}
uint64_t probe_allocs(void) { return mbw_count; }
uint64_t probe_bytes(void) { return mbw_bytes; }
void *mbw_malloc(size_t n) { mbw_count++; mbw_bytes += n; return moonbit_malloc(n); }
int64_t *mbw_i64(int32_t l, int64_t v) { mbw_count++; mbw_bytes += 8ull*l; return moonbit_make_int64_array(l, v); }
int64_t *mbw_i64_raw(int32_t l) { mbw_count++; mbw_bytes += 8ull*l; return moonbit_make_int64_array_raw(l); }
int32_t *mbw_i32(int32_t l, int32_t v) { mbw_count++; mbw_bytes += 4ull*l; return moonbit_make_int32_array(l, v); }
int32_t *mbw_i32_raw(int32_t l) { mbw_count++; mbw_bytes += 4ull*l; return moonbit_make_int32_array_raw(l); }
void **mbw_ref(int32_t l, void *v) { mbw_count++; mbw_bytes += 8ull*l; return moonbit_make_ref_array(l, v); }
void **mbw_ref_raw(int32_t l) { mbw_count++; mbw_bytes += 8ull*l; return moonbit_make_ref_array_raw(l); }
moonbit_string_t mbw_str(int32_t s, uint16_t v) { mbw_count++; mbw_bytes += 2ull*s; return moonbit_make_string(s, v); }
moonbit_string_t mbw_str_raw(int32_t s) { mbw_count++; mbw_bytes += 2ull*s; return moonbit_make_string_raw(s); }
moonbit_bytes_t mbw_bytes_(int32_t s, int v) { mbw_count++; mbw_bytes += s; return moonbit_make_bytes(s, v); }
void **mbw_blit(int32_t a, void *v, void *src, int32_t so, int32_t d, int32_t l) { mbw_count++; mbw_bytes += 8ull*a; return moonbit_make_ref_array_with_blit(a, v, src, so, d, l); }

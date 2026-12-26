/* SPDX-License-Identifier: AGPL-3.0-or-later */
/* The C behind GNATCOLL.GMP and GNATCOLL.Iconv, for the browser: GMP's own mini-gmp under the names of the full library,
   and conversions between UTF-8, Latin-1 and UTF-32. */
#include <stddef.h>
#include <errno.h>
#include <string.h>
#include <strings.h>
#define mpq_abs __gmpq_abs
#define mpq_add __gmpq_add
#define mpq_canonicalize __gmpq_canonicalize
#define mpq_clear __gmpq_clear
#define mpq_cmp __gmpq_cmp
#define mpq_cmp_z __gmpq_cmp_z
#define mpq_div __gmpq_div
#define mpq_equal __gmpq_equal
#define mpq_get_d __gmpq_get_d
#define mpq_get_den __gmpq_get_den
#define mpq_get_num __gmpq_get_num
#define mpq_get_str __gmpq_get_str
#define mpq_init __gmpq_init
#define mpq_mul __gmpq_mul
#define mpq_neg __gmpq_neg
#define mpq_set __gmpq_set
#define mpq_set_d __gmpq_set_d
#define mpq_set_den __gmpq_set_den
#define mpq_set_num __gmpq_set_num
#define mpq_set_si __gmpq_set_si
#define mpq_set_str __gmpq_set_str
#define mpq_set_ui __gmpq_set_ui
#define mpq_set_z __gmpq_set_z
#define mpq_sub __gmpq_sub
#define mpq_swap __gmpq_swap
#define mpz_abs __gmpz_abs
#define mpz_add __gmpz_add
#define mpz_add_ui __gmpz_add_ui
#define mpz_and __gmpz_and
#define mpz_cdiv_q __gmpz_cdiv_q
#define mpz_cdiv_r __gmpz_cdiv_r
#define mpz_clear __gmpz_clear
#define mpz_cmp __gmpz_cmp
#define mpz_cmp_si __gmpz_cmp_si
#define mpz_cmp_ui __gmpz_cmp_ui
#define mpz_com __gmpz_com
#define mpz_fdiv_q __gmpz_fdiv_q
#define mpz_fdiv_r __gmpz_fdiv_r
#define mpz_fits_slong_p __gmpz_fits_slong_p
#define mpz_gcd __gmpz_gcd
#define mpz_get_si __gmpz_get_si
#define mpz_get_str __gmpz_get_str
#define mpz_init __gmpz_init
#define mpz_init_set __gmpz_init_set
#define mpz_init_set_si __gmpz_init_set_si
#define mpz_init_set_str __gmpz_init_set_str
#define mpz_ior __gmpz_ior
#define mpz_mod __gmpz_mod
#define mpz_mul __gmpz_mul
#define mpz_mul_si __gmpz_mul_si
#define mpz_neg __gmpz_neg
#define mpz_out_str __gmpz_out_str
#define mpz_pow_ui __gmpz_pow_ui
#define mpz_root __gmpz_root
#define mpz_rootrem __gmpz_rootrem
#define mpz_set __gmpz_set
#define mpz_set_si __gmpz_set_si
#define mpz_set_str __gmpz_set_str
#define mpz_set_ui __gmpz_set_ui
#define mpz_sizeinbase __gmpz_sizeinbase
#define mpz_sqrt __gmpz_sqrt
#define mpz_sqrtrem __gmpz_sqrtrem
#define mpz_sub __gmpz_sub
#define mpz_sub_ui __gmpz_sub_ui
#define mpz_swap __gmpz_swap
#define mpz_tdiv_q __gmpz_tdiv_q
#define mpz_tdiv_q_ui __gmpz_tdiv_q_ui
#define mpz_tdiv_r __gmpz_tdiv_r
#define mpz_tdiv_r_ui __gmpz_tdiv_r_ui
#define mpz_xor __gmpz_xor
#include "mini-gmp.c"
#include "mini-mpq.c"
int gmp_mpz_sgn(const mpz_t x) { return mpz_sgn(x); }
int gmp_mpz_odd_p(const mpz_t x) { return mpz_odd_p(x); }
int gmp_mpz_even_p(const mpz_t x) { return mpz_even_p(x); }

int gnatcoll_errno_e2big = E2BIG, gnatcoll_errno_einval = EINVAL, gnatcoll_errno_eilseq = EILSEQ;
enum { NONE, UTF8, LATIN1, UTF32LE };
static int charset(const char *s) {
   static const struct { const char *name; int set; } known[] = {{"UTF-8", UTF8}, {"UTF8", UTF8}, {"ISO-8859-1", LATIN1}, {"LATIN1", LATIN1}, {"US-ASCII", UTF8}, {"ASCII", UTF8}, {"UTF-32LE", UTF32LE}, {"UTF32LE", UTF32LE}};
   size_t n = strcspn(s, "/");
   for (int i = 0; i < (int)(sizeof known / sizeof *known); i++) if (strlen(known[i].name) == n && !strncasecmp(s, known[i].name, n)) return known[i].set;
   return NONE;
}
void *gnatcoll_iconv_open(const char *to, const char *from) { int t = charset(to), f = charset(from); return t && f ? (void *)(size_t)(t * 4 + f) : NULL; }
void gnatcoll_iconv_close(void *cd) {}
size_t gnatcoll_iconv(void *cd, char **in, size_t *inleft, char **out, size_t *outleft) {
   int to = (int)(size_t)cd / 4, from = (int)(size_t)cd % 4;
   while (*inleft) {
      const unsigned char *p = (const unsigned char *)*in; unsigned c = p[0]; size_t n = 1, m;
      if (from == UTF32LE) { if (*inleft < 4) return errno = EINVAL, -1; n = 4; c = p[0] | p[1] << 8 | p[2] << 16 | (unsigned)p[3] << 24; }
      else if (from == UTF8 && c >= 0x80) {
         n = c >= 0xF0 ? 4 : c >= 0xE0 ? 3 : 2; if (c < 0xC2 || c > 0xF4) return errno = EILSEQ, -1;
         c &= 0x7F >> n;
         for (size_t i = 1; i < n; i++) { if (i >= *inleft) return errno = EINVAL, -1; if ((p[i] & 0xC0) != 0x80) return errno = EILSEQ, -1; c = c << 6 | (p[i] & 0x3F); }
         if (c < (n == 4 ? 0x10000u : n == 3 ? 0x800u : 0x80u)) return errno = EILSEQ, -1;
      }
      if (c > 0x10FFFF || (c >= 0xD800 && c < 0xE000) || (to == LATIN1 && c > 0xFF)) return errno = EILSEQ, -1;
      m = to == UTF32LE ? 4 : to == LATIN1 || c < 0x80 ? 1 : c < 0x800 ? 2 : c < 0x10000 ? 3 : 4;
      if (*outleft < m) return errno = E2BIG, -1;
      unsigned char *q = (unsigned char *)*out;
      if (to == UTF32LE) { q[0] = c; q[1] = c >> 8; q[2] = c >> 16; q[3] = 0; }
      else if (m == 1) q[0] = c;
      else { for (size_t i = m - 1; i > 0; i--, c >>= 6) q[i] = 0x80 | (c & 0x3F); q[0] = (0xF00 >> m & 0xFF) | c; }
      *in += n; *inleft -= n; *out += m; *outleft -= m;
   }
   return 0;
}

/* GNATCOLL can start processes; a page cannot. */
int __gnat_waitpid(int pid) { return -1; }
int __gnat_expect_poll(void *fd, int n, int ms, void *dead, void *set) { return -1; }
int __gnat_expect_fork(void) { return -1; }
int __gnat_pipe(void *fd) { return -1; }
void __gnat_expect_portable_execvp(void *status, void *cmd, void *argv) {}

/* No terminal, no files. */
char *__gnatcoll_get_tmp_dir(void) { return strdup("/tmp"); }
int gnatcoll_has_mmap(void) { return 0; }
void *gnatcoll_mmap(void *at, long n, int prot, int flags, int fd, long from) { return (void *)-1; }
int gnatcoll_munmap(void *at, long n) { return 0; }
void gnatcoll_madvise(void *at, long n, int advice) {}
int gnatcoll_terminal_has_colors(int fd) { return 0; }
int gnatcoll_get_console_screen_buffer_info(int err) { return 0; }
void gnatcoll_set_console_text_attribute(int err, int attributes) {}
void gnatcoll_beginning_of_line(int err) {}
void gnatcoll_clear_to_end_of_line(int err) {}
int gnatcoll_terminal_width(int err) { return -1; }
int gnatcoll_terminal_lines(int err) { return -1; }

#ifdef NAMES
/* While looking for a fault: tell JavaScript about every Ada exception, whose stack then names the culprit. */
__attribute__((import_module("debug"), import_name("raised"))) void debug_raised(const char *message);
void __real___gnat_debug_raise_exception(void *id, const char *message, void *bounds);
void __wrap___gnat_debug_raise_exception(void *id, const char *message, void *bounds) { debug_raised(message); }
#endif

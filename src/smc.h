#ifndef MACFANCTL_SMC_H
#define MACFANCTL_SMC_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Returns 0 on success, negative on failure. */
int      smc_open(void);
void     smc_close(void);

/* Raw key access. type is a 4-char code, size is the byte width. */
int      smc_read_key(const char *key, uint32_t *type, uint32_t *size, uint8_t *bytes);
int      smc_write_key(const char *key, const uint8_t *bytes, uint32_t size);

/* Decode an SMC numeric value ('flt ', fpe2, sp78, ui8, ui16, ui32, si8, si16). */
double   smc_decode_number(uint32_t type, const uint8_t *bytes, uint32_t size);

/* Typed helpers. */
int      smc_read_number(const char *key, double *out);
int      smc_write_number(const char *key, double value);
int      smc_read_u8(const char *key, uint8_t *out);
int      smc_write_u8(const char *key, uint8_t value);

/* Key enumeration: count and key-at-index. out must hold 5 bytes. */
uint32_t smc_key_count(void);
int      smc_key_at(uint32_t index, char out[5]);

#ifdef __cplusplus
}
#endif

#endif

#ifndef KHANG_CORE_H
#define KHANG_CORE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

uint16_t khang_core_start(const char* data_dir, const char* cache_dir);
uint16_t khang_core_port(void);
uint16_t khang_core_ensure_alive(void);
size_t khang_core_token(char* buf, size_t buf_len);
void khang_core_stop(void);

#ifdef __cplusplus
}
#endif

#endif // KHANG_CORE_H

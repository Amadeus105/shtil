// Граница с ядром на Rust. Ответы: 4 байта длины (little-endian) и JSON в UTF-8.
// Ответ освобождает вызывающий: shtil_dealloc(ptr, длина + 4).
#ifndef SHTIL_H
#define SHTIL_H

#include <stddef.h>
#include <stdint.h>

typedef struct ShtilBrowser ShtilBrowser;

uint8_t *shtil_alloc(size_t len);
void shtil_dealloc(uint8_t *ptr, size_t len);
ShtilBrowser *shtil_new(void);
void shtil_free(ShtilBrowser *browser);
uint8_t *shtil_call(ShtilBrowser *browser, const uint8_t *ptr, size_t len);
uint8_t *shtil_compile(const uint8_t *ptr, size_t len, size_t limit);

#endif

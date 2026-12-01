/* i386compat.c - part of the 32 bit DLL only (build.bat); the 64 bit DLL does not use it.
 *
 * vsnprintf() and snprintf() of the MinGW runtime call _vscprintf() when the text does not fit in the buffer.
 * msvcrt.dll has no _vscprintf on old Windows, so the runtime links a helper that looks it up at run time, and that
 * helper is compiled by the MSYS2 packagers for a newer CPU (it contains a CMOV). This file defines _vscprintf() with
 * the same fallback that the runtime uses (_vsnprintf() into a buffer that grows until the text fits). It is
 * compiled for the i386 CPU like the rest of the DLL, and the helper of the runtime is no longer linked.
 *
 * No header is included, so that the declarations of the runtime do not mark _vscprintf as imported. build.bat keeps
 * the symbol out of the exports of the DLL (-Wl,--exclude-symbols). */

#include <stddef.h>

typedef __builtin_va_list adf_va_list;

void *malloc(size_t size);
void free(void *block);
int _vsnprintf(char *buf, size_t count, const char *fmt, adf_va_list ap);

int _vscprintf(const char *fmt, adf_va_list ap)
{
    size_t cap = 256;

    if (!fmt)
        return -1;
    for (;;) {
        char *buf = (char *)malloc(cap);
        adf_va_list copy;
        int n;

        if (!buf)
            return -1;
        __builtin_va_copy(copy, ap);
        n = _vsnprintf(buf, cap, fmt, copy);
        __builtin_va_end(copy);
        free(buf);
        if (n >= 0 && (size_t)n < cap)         /* it fitted, with room for the terminating zero */
            return n;
        if (cap >= 0x10000000u)                /* more than 256 MB of text: give up */
            return -1;
        cap <<= 1;
    }
}

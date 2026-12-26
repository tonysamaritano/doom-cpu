#pragma once

#ifndef __ASSEMBLY__

// NuttX wraps these architecture types in stdint.h and sys/types.h.
typedef __INT8_TYPE__ _int8_t;
typedef __UINT8_TYPE__ _uint8_t;
typedef __INT16_TYPE__ _int16_t;
typedef __UINT16_TYPE__ _uint16_t;
typedef __INT32_TYPE__ _int32_t;
typedef __UINT32_TYPE__ _uint32_t;
typedef __INT64_TYPE__ _int64_t;
typedef __UINT64_TYPE__ _uint64_t;
#define __INT64_DEFINED

typedef __INTMAX_TYPE__ _intmax_t;
typedef __UINTMAX_TYPE__ _uintmax_t;
typedef __SIZE_TYPE__ _size_t;
typedef __PTRDIFF_TYPE__ _ssize_t;
typedef __WCHAR_TYPE__ _wchar_t;
typedef __WINT_TYPE__ _wint_t;
typedef int _wctype_t;

typedef _int32_t intreg_t;
typedef _uint32_t uintreg_t;
typedef uintreg_t irqstate_t;

#endif

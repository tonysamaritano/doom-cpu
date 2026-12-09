#pragma once

#include <cstdint>
#include <cstdlib>

namespace arithmetic
{
enum Operation : unsigned
{
    Mul,
    Mulh,
    Mulhsu,
    Mulhu,
    Div,
    Divu,
    Rem,
    Remu,
    FixMul = 8,
    FixDiv = 12,
};

struct Request
{
    Operation op;
    uint32_t lhs;
    uint32_t rhs;
};

inline int64_t signed_word(uint32_t value)
{
    if (value & 0x80000000u)
        return static_cast<int64_t>(value) - (int64_t{1} << 32);
    return value;
}

inline bool saturates(Request request)
{
    return (std::abs(signed_word(request.lhs)) >> 14) >=
           std::abs(signed_word(request.rhs));
}

inline uint32_t reference(Request request)
{
    const auto lhs = request.lhs;
    const auto rhs = request.rhs;
    const auto unsigned_product = uint64_t{lhs} * rhs;
    // Widen before using signed arithmetic so even INT32_MIN / -1 is defined.
    const auto signed_lhs = signed_word(lhs);
    const auto signed_rhs = signed_word(rhs);
    switch (request.op)
    {
    case Mul:
        return static_cast<uint32_t>(unsigned_product);
    case Mulh:
        return static_cast<uint64_t>(signed_lhs * signed_rhs) >> 32;
    case Mulhsu:
        return static_cast<uint64_t>(signed_lhs * rhs) >> 32;
    case Mulhu:
        return unsigned_product >> 32;
    case Div:
        return rhs ? static_cast<uint32_t>(signed_lhs / signed_rhs)
                   : UINT32_MAX;
    case Divu:
        return rhs ? lhs / rhs : UINT32_MAX;
    case Rem:
        return rhs ? static_cast<uint32_t>(signed_lhs % signed_rhs) : lhs;
    case Remu:
        return rhs ? lhs % rhs : lhs;
    case FixMul:
        return static_cast<uint64_t>(signed_lhs * signed_rhs) >> 16;
    case FixDiv:
        if (saturates(request))
            return (signed_lhs < 0) != (signed_rhs < 0) ? 0x80000000u
                                                        : 0x7fffffffu;
        return static_cast<uint32_t>((signed_lhs * 65536) / signed_rhs);
    }
    std::abort();
}

} // namespace arithmetic

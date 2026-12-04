#include <stdarg.h>
#include <stdint.h>

void expect_word(uintptr_t actual, uintptr_t expected);
void check_stack_tail(va_list *args);

void check_crossing(int a, int b, int c, int d, int e, int f, ...)
{
    va_list args;
    va_start(args, f);
    int register_value = va_arg(args, int);
    va_list copy;
    va_copy(copy, args);
    const unsigned int *register_guard = va_arg(args, unsigned int *);

    /* Consume the original's stack words before reading r10 via the copy. */
    check_stack_tail(&args);
    const unsigned int *copied_guard = va_arg(copy, unsigned int *);
    int copied_stack_value = va_arg(copy, int);
    va_end(copy);
    va_end(args);
    unsigned int fixed_sum = (unsigned int)a + b + c + d + e + f;
    expect_word(fixed_sum, 21);
    expect_word(register_value, 7);
    expect_word(*register_guard, 81);
    expect_word((uintptr_t)copied_guard, (uintptr_t)register_guard);
    expect_word(copied_stack_value, 9);
}

void check_stack(int a, int b, int c, int d, int e, int f, int g, int h, ...)
{
    va_list args;
    va_start(args, h);
    unsigned int *result = va_arg(args, unsigned int *);
    *result = va_arg(args, unsigned int);
    va_end(args);
    unsigned int fixed_sum = (unsigned int)a + b + c + d + e + f + g + h;
    expect_word(fixed_sum, 36);
}

void check_after_stack(int a, int b, int c, int d, int e, int f, int g, int h,
                       int i, ...)
{
    va_list args;
    va_start(args, i);
    unsigned int *result = va_arg(args, unsigned int *);
    *result = va_arg(args, unsigned int);
    va_end(args);
    unsigned int fixed_sum = (unsigned int)a + b + c + d + e + f + g + h + i;
    expect_word(fixed_sum, 45);
}

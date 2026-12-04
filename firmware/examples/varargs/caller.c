#include <stdarg.h>
#include <stdint.h>

void expect_word(uintptr_t actual, uintptr_t expected);
void check_crossing(int, int, int, int, int, int, ...);
void check_stack(int, int, int, int, int, int, int, int, ...);
void check_after_stack(int, int, int, int, int, int, int, int, int, ...);

void check_stack_tail(va_list *args)
{
    int value = va_arg(*args, int);
    const unsigned int *guard = va_arg(*args, unsigned int *);
    expect_word(value, 9);
    expect_word(*guard, 121);
}

void check_c_calls(void)
{
    unsigned int register_guard = 81;
    unsigned int stack_guard = 121;
    unsigned int result = 0;
    check_crossing(1, 2, 3, 4, 5, 6, 7, &register_guard, 9, &stack_guard);

    /* Eight named words fill the argument registers. */
    check_stack(1, 2, 3, 4, 5, 6, 7, 8, &result, 55u);
    expect_word(result, 55);

    /* A ninth named word occupies the first incoming stack slot. */
    check_after_stack(1, 2, 3, 4, 5, 6, 7, 8, 9, &result, 77u);
    expect_word(result, 77);
    expect_word(register_guard, 81);
    expect_word(stack_guard, 121);
}

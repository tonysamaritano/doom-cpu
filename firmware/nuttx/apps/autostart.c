/* Only the standalone link supplies this first interactive command. NSH
 * still performs the normal foreground task spawn and stack allocation. */
#include "soc.h"
#ifdef TBT_LAUNCHER
#include "launcher.h"
#endif
#include <stdbool.h>
#include <stdint.h>
#include <string.h>
#include <unistd.h>

/* SW2 is pause during play. At power-on it requests plain NSH. */
static bool shell_override(void)
{
    const volatile uint32_t *pins = (const volatile uint32_t *)INPUTS_BASE;
    return (*pins & (1u << 3)) != 0;
}

#ifdef TBT_LAUNCHER
static bool play;
void __real_nsh_initialize(void);

// Finish using the panel and input queue before NSH opens any sessions.
void __wrap_nsh_initialize(void)
{
    play = !shell_override() && launcher_play();
    __real_nsh_initialize();
}
#endif

ssize_t __real_readline_fd_ex(char *, int, int, int, unsigned int);

ssize_t __wrap_readline_fd_ex(char *line, int size, int input, int output,
                              unsigned int options)
{
    static bool first = true;
    static const char command[] = "doom\n";
    if (first && input == STDIN_FILENO && output >= 0)
    {
        first = false;
#ifndef TBT_LAUNCHER
        bool play = !shell_override();
#endif
        if (play && size >= (int)sizeof(command))
        {
            memcpy(line, command, sizeof(command));
            write(output, command, sizeof(command) - 1);
            return sizeof(command) - 1;
        }
    }
    return __real_readline_fd_ex(line, size, input, output, options);
}

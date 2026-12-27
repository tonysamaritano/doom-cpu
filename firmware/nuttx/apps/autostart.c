/* Only the standalone link supplies this first interactive command. NSH
 * still performs the normal foreground task spawn and stack allocation. */
#include "soc.h"
#include <stdbool.h>
#include <stdint.h>
#include <string.h>
#include <unistd.h>

ssize_t __real_readline_fd_ex(char *, int, int, int, unsigned int);

ssize_t __wrap_readline_fd_ex(char *line, int size, int input, int output,
                              unsigned int options)
{
    static bool first = true;
    static const char command[] = "doom\n";
    if (first && input == STDIN_FILENO && output >= 0)
    {
        first = false;
        /* SW2 is pause during play. At power-on it requests plain NSH. */
        const volatile uint32_t *pins = (const volatile uint32_t *)INPUTS_BASE;
        if (!(*pins & (1u << 3)) && size >= (int)sizeof(command))
        {
            memcpy(line, command, sizeof(command));
            write(output, command, sizeof(command) - 1);
            return sizeof(command) - 1;
        }
    }
    return __real_readline_fd_ex(line, size, input, output, options);
}

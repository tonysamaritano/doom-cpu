#include <nuttx/config.h>
#include <stdbool.h>
#include <stdio.h>
#include <system/readline.h>
#include <unistd.h>

#ifdef CONFIG_READLINE_CMD_HISTORY
// NSH passes output = -1 for script input. Readline 13.1.1 would save
// every line (including rcS) to the shared interactive history anyway.
static ssize_t script_line(char *line, int size, int input)
{
    int n = 0;
    while (n < size - 1)
    {
        ssize_t result = read(input, line + n, 1);
        if (result < 0 || (result == 0 && n == 0))
            return -1;
        if (result == 0 || line[n++] == '\n')
        {
            line[n] = '\0';
            return n;
        }
    }
    return -1; // Never execute a partial command.
}
#endif

// NSH parses every successful read. NuttX 13.1.1 also returns success when
// the buffer fills before Enter. Consume all fragments of that one line
// before returning an empty command to the parser.
ssize_t __wrap_readline_fd(char *line, int size, int input, int output)
{
#ifdef CONFIG_READLINE_CMD_HISTORY
    if (output < 0)
        return script_line(line, size, input);
#endif
    bool full = false;
    for (;;)
    {
        ssize_t n = readline_fd_ex(line, size, input, output, 0);
        if (n <= 0 || output < 0) // Leave noninteractive script reads intact.
            return n;
        if (n < size - 1 || line[n - 1] == '\n')
        {
            if (!full)
                return n;
            dprintf(output, "Line too long\n");
            line[0] = '\n';
            line[1] = '\0';
            return 1;
        }
        full = true;
    }
}

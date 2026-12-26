#include <stdbool.h>
#include <stdio.h>
#include <system/readline.h>
#include <unistd.h>

// NSH parses every successful read. NuttX 13.1.1 also returns success when
// the buffer fills before Enter. Consume all fragments of that one line
// before returning an empty command to the parser.
ssize_t __wrap_readline_fd(char *line, int size, int input, int output)
{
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

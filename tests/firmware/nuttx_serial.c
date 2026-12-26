#include <errno.h>
#include <fcntl.h>
#include <nuttx/serial/serial.h>
#include <string.h>
#include <sys/ioctl.h>
#include <syslog.h>
#include <termios.h>
#include <unistd.h>

#include "nuttx_test.h"

#if !defined(CONFIG_SERIAL_CONSOLE) || !defined(CONFIG_RAMLOG_SYSLOG) ||       \
    defined(CONFIG_SYSLOG_DEFAULT) || defined(CONFIG_CONSOLE_SYSLOG)
#error "The UART must own the console and the RAM log must own syslog"
#endif

// Only the large startup image retains this section. Keep the same console
// traffic and application code while increasing the work before nx_start.
unsigned char serial_padding[16 * 1024];

// Only the registration failure image redirects the upper half here.
int __wrap_uart_register(const char *path, uart_dev_t *dev)
{
    CHECK(strcmp(path, "/dev/console") == 0 && dev->isconsole);
    return -EIO;
}

int main(int argc, char **argv)
{
    // The first line starts just after the ROM acknowledges the jump.
    char line[96];
    CHECK(read(STDIN_FILENO, line, sizeof(line)) == 80);
    for (int i = 0; i < 79; ++i)
        CHECK(line[i] == '!' + i);
    CHECK(line[79] == '\n');
    CHECK(write(STDOUT_FILENO, "rd> ", 4) == 4);
    CHECK(read(STDIN_FILENO, line, sizeof(line)) == 5);
    CHECK(memcmp(line, "ping\n", 5) == 0);

    struct serial_icounter_s errors;
    CHECK(ioctl(STDIN_FILENO, TIOCGICOUNT, (unsigned long)&errors) == 0);
    CHECK(!errors.frame && !errors.overrun && !errors.buf_overrun);
    CHECK(write(STDOUT_FILENO, "pong\n", 5) == 5);
    CHECK(tcdrain(STDOUT_FILENO) == 0);

    syslog(LOG_INFO, "serial diagnostic\n");
    int log = open(CONFIG_SYSLOG_DEVPATH, O_RDONLY | O_NONBLOCK);
    CHECK(log >= 0);
    char data[256];
    ssize_t n = read(log, data, sizeof(data) - 1);
    CHECK(n > 0);
    data[n] = '\0';
    CHECK(strstr(data, "serial diagnostic"));
    CHECK(close(log) == 0);

    // Leave the runner's line terminator unmodified by the upper half.
    struct termios attributes;
    CHECK(tcgetattr(STDOUT_FILENO, &attributes) == 0);
    attributes.c_oflag &= ~OPOST;
    CHECK(tcsetattr(STDOUT_FILENO, TCSANOW, &attributes) == 0);
    CHECK(write(STDOUT_FILENO, "OK\n", 3) == 3);
    for (;;)
    {
    }
}

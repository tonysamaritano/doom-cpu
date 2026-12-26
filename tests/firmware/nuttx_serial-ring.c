#include <fcntl.h>
#include <nuttx/serial/serial.h>
#include <string.h>
#include <sys/ioctl.h>
#include <syslog.h>
#include <termios.h>
#include <unistd.h>

#include "nuttx_test.h"
#include "nuttx_timing.h"

static char message[301];

static void check_log(void)
{
    static char data[512];
    int fd = open(CONFIG_SYSLOG_DEVPATH, O_RDONLY | O_NONBLOCK);
    CHECK(fd >= 0);
    ssize_t size = read(fd, data, sizeof(data) - 1);
    CHECK(size > 0);
    data[size] = '\0';
    CHECK(strstr(data, message));
    CHECK(close(fd) == 0);
}

static void check_ring(int pending, unsigned lost)
{
    int count;
    CHECK(ioctl(STDIN_FILENO, FIONREAD, (unsigned long)&count) == 0);
    CHECK(count == pending);
    struct serial_icounter_s errors;
    CHECK(ioctl(STDIN_FILENO, TIOCGICOUNT, (unsigned long)&errors) == 0);
    CHECK(!errors.frame && !errors.overrun && errors.buf_overrun == lost);
}

// Let the IRQ handler drain the hardware while the application is busy.
// Check the oldest bytes, including the wrap on the second fill.
static __attribute__((noinline)) void read_burst(unsigned seed, unsigned lost)
{
    static unsigned char bytes[255];
    up_udelay(10000);
    MARK(ring_reader);
    check_ring(sizeof(bytes), lost);
    CHECK(read(STDIN_FILENO, bytes, sizeof(bytes)) == sizeof(bytes));
    for (unsigned i = 0; i < sizeof(bytes); ++i)
        CHECK(bytes[i] == (i ^ seed));
    check_ring(0, lost);
}

int main(int argc, char **argv)
{
    struct termios attributes = {0};
    CHECK(tcgetattr(STDIN_FILENO, &attributes) == 0);
    attributes.c_iflag = attributes.c_oflag = attributes.c_lflag = 0;
    attributes.c_cc[VMIN] = 1;
    CHECK(tcsetattr(STDIN_FILENO, TCSANOW, &attributes) == 0);
    check_ring(0, 0);
    for (unsigned i = 0; i < sizeof(message) - 1; ++i)
        message[i] = '!' + i % 90;
    CHECK(write(STDOUT_FILENO, "fill", 4) == 4);
    up_udelay(500);
    MARK(log_begin);
    syslog(LOG_INFO, "%s\n", message);
    MARK(log_end);
    read_burst(0, 0);
    check_log();

    CHECK(write(STDOUT_FILENO, "more", 4) == 4);
    read_burst(255, 17);
    CHECK(write(STDOUT_FILENO, "next", 4) == 4);
    unsigned char byte;
    CHECK(read(STDIN_FILENO, &byte, 1) == 1 && byte == 0xa5);
    check_ring(0, 17);
    CHECK(write(STDOUT_FILENO, "\nOK\n", 4) == 4);
    for (;;)
    {
    }
}

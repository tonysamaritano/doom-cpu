// Single-use FTP inbox for the dedicated cable. No file operations, paths,
// background workers or persistent listeners live here.
#include "transfer.h"
#include "console_endpoint.h"
#include <errno.h>
#include <poll.h>
#include <stdio.h>
#include <string.h>
#include <strings.h>
#include <sys/time.h>
#include <time.h>

// On the console the other usable address of the dedicated /30 is the Mac.
#ifndef TRANSFER_PEER
#define TRANSFER_PEER (CONFIG_NETINIT_IPADDR + 1)
#endif

#ifndef TRANSFER_PORT
#define TRANSFER_PORT 2121
#endif
#ifndef TRANSFER_SECONDS
#define TRANSFER_SECONDS 300
#endif

struct connection
{
    const struct upload *job;
    time_t deadline;
    int control, passive;
    size_t received, size;
};

static time_t now(void)
{
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec;
}

static int listen_port(unsigned first, unsigned *port)
{
    for (unsigned i = first; i < first + (first ? 8 : 1); ++i)
    {
        int fd = console_endpoint(SOCK_STREAM, i);
        if (fd < 0)
            continue; // NuttX also excludes sockets in TIME_WAIT.
        if (listen(fd, 1) == 0)
        {
            // A zero base lets the host OS choose a fresh port for tests.
            struct sockaddr_in local;
            socklen_t len = sizeof(local);
            if (i || !getsockname(fd, (struct sockaddr *)&local, &len))
            {
                *port = i ? i : ntohs(local.sin_port);
                return fd;
            }
        }
        close(fd);
    }
    return -1;
}

static int wait_input(struct connection *c, int fd, unsigned seconds)
{
    struct pollfd p = {.fd = fd, .events = POLLIN};
    time_t until = now() + seconds;
    do
    {
        if (!c->job->progress(c->received, c->size))
            return -ECANCELED;
        if (now() >= c->deadline)
            return -ETIMEDOUT;
        int n = poll(&p, 1, 100);
        if (n > 0)
            return p.revents & (POLLIN | POLLHUP) ? 0 : -EIO;
        if (n < 0 && errno != EINTR)
            return -errno;
    } while (now() < until);
    return -ETIMEDOUT;
}

static int peer(struct connection *c, int listener, unsigned seconds)
{
    int rc = wait_input(c, listener, seconds);
    if (rc)
        return rc;
    struct sockaddr_in addr;
    socklen_t size = sizeof(addr);
    int fd = accept(listener, (struct sockaddr *)&addr, &size);
    if (fd < 0)
        return -errno;
    if (addr.sin_addr.s_addr != htonl(TRANSFER_PEER))
    {
        close(fd);
        return -EACCES;
    }
    return fd;
}

static bool reply(int fd, const char *s)
{
    size_t length = strlen(s);
    return send(fd, s, length, 0) == (ssize_t)length;
}

static int command(struct connection *c, char *line, size_t size)
{
    for (size_t i = 0; i < size; ++i)
    {
        int rc = wait_input(c, c->control, 15);
        if (rc)
            return rc;
        if (recv(c->control, line + i, 1, MSG_DONTWAIT) != 1)
            return -ECONNRESET;
        if (i && line[i] == '\n' && line[i - 1] == '\r')
        {
            line[i - 1] = 0;
            return 0;
        }
        if (!line[i])
            return -EINVAL;
    }
    return -E2BIG;
}

static int receive_file(struct connection *c, int data)
{
    const struct upload *job = c->job;
    for (;;)
    {
        int rc = wait_input(c, data, 10);
        if (rc)
            return rc;
        size_t left = c->size - c->received;
        uint8_t overflow;
        ssize_t n = recv(data, left ? job->bytes + c->received : &overflow,
                         left ? (left < 4096 ? left : 4096) : 1, MSG_DONTWAIT);
        if (n < 0)
            return -errno;
        if (!n)
            return left ? -EIO : 0;
        if (!left)
            return -EFBIG;
        c->received += n;
    }
}

static int store_file(struct connection *c)
{
    if (!reply(c->control, "150 Ready for IWAD\r\n"))
        return -EIO;
    int data = peer(c, c->passive, 10);
    close(c->passive);
    c->passive = -1;
    int rc = data;
    if (data >= 0)
    {
        rc = receive_file(c, data);
        close(data);
        if (!rc)
            rc = c->job->commit();
    }
    if (rc < 0)
    {
        const char *error = rc == -EBUSY ? "550 Card busy, close open files\r\n"
                            : rc == -ENOSPC ? "550 Card full\r\n"
                            : rc == -EEXIST ? "550 All slots occupied\r\n"
                            : rc == -ETIMEDOUT
                                ? "550 Transfer timed out\r\n"
                                : "550 Upload incomplete or unsupported\r\n";
        reply(c->control, error);
    }
    else if (reply(c->control, rc ? "226 Already verified\r\n"
                                  : "226 Verified on card\r\n"))
    {
        // Permit a standard client to finish its login with QUIT.
        struct pollfd p = {.fd = c->control, .events = POLLIN};
        if (poll(&p, 1, 1000) > 0)
        {
            char end[16];
            c->deadline = now() + 2;
            if (!command(c, end, sizeof(end)) && !strcasecmp(end, "QUIT"))
                reply(c->control, "221 Closing\r\n");
        }
    }
    return rc;
}

static int serve(struct connection *c)
{
    int fd = c->control;
    struct timeval limit = {.tv_sec = 2};
    if (setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &limit, sizeof(limit)) < 0)
        return -errno;
    bool binary = false, login = false;
    const char *answer = "220 UAC game inbox\r\n";
    char line[128], address[72];
    while (reply(fd, answer))
    {
        int rc = command(c, line, sizeof(line));
        if (rc)
            return rc;
        if (!strcasecmp(line, "QUIT"))
        {
            reply(fd, "221 Closing\r\n");
            return -ECANCELED;
        }
        if (!strcasecmp(line, "USER anonymous"))
        {
            login = true;
            answer = "230 Logged in\r\n";
        }
        else if (!login)
            answer = "530 Use anonymous\r\n";
        else if (!strcasecmp(line, "SYST"))
            answer = "215 UNIX Type: L8\r\n";
        else if (!strcasecmp(line, "PWD"))
            answer = "257 \"/\"\r\n";
        else if (!strcasecmp(line, "NOOP"))
            answer = "200 OK\r\n";
        else if (!strncasecmp(line, "TYPE ", 5))
        {
            binary = !strcasecmp(line + 5, "I");
            answer = binary ? "200 Binary\r\n" : "504 Use binary mode\r\n";
        }
        else if (!strcasecmp(line, "PASV") || !strcasecmp(line, "EPSV"))
        {
            if (c->passive >= 0)
                close(c->passive);
            unsigned port;
            c->passive = listen_port(TRANSFER_PORT ? 49152 : 0, &port);
            if (c->passive < 0)
                answer = "425 No data port\r\n";
            else
            {
                uint32_t ip = CONFIG_NETINIT_IPADDR;
                if (!strcasecmp(line, "EPSV"))
                    snprintf(address, sizeof(address),
                             "229 Extended passive (|||%u|)\r\n", port);
                else
                    snprintf(address, sizeof(address),
                             "227 Passive (%u,%u,%u,%u,%u,%u)\r\n", ip >> 24,
                             (ip >> 16) & 255, (ip >> 8) & 255, ip & 255,
                             port >> 8, port & 255);
                answer = address;
            }
        }
        else if (!strncasecmp(line, "STOR ", 5))
        {
            int size = c->job->select(line + 5);
            if (size == -ENOSPC)
                answer = "550 Card full\r\n";
            else if (size == -EEXIST)
                answer = "550 No free slot\r\n";
            else if (size <= 0 || (size_t)size > c->job->capacity)
                answer = "502 Unsupported IWAD name\r\n";
            else if (!binary || c->passive < 0)
                answer = "503 Use TYPE I and PASV\r\n";
            else
            {
                c->size = (size_t)size;
                return store_file(c);
            }
        }
        else
            answer = "502 Unsupported command\r\n";
    }
    return -EIO;
}

int transfer_receive(const struct upload *job)
{
    unsigned port;
    int listener = listen_port(TRANSFER_PORT, &port);
    if (listener < 0)
        return -EADDRINUSE;
    struct connection c = {.job = job,
                           .size = job->capacity,
                           .deadline = now() + TRANSFER_SECONDS,
                           .passive = -1};
    c.control = job->ready(port) ? peer(&c, listener, 120) : -ECANCELED;
    close(listener);
    if (c.control < 0)
        return c.control;
    int rc = serve(&c);
    if (c.passive >= 0)
        close(c.passive);
    close(c.control);
    return rc;
}

#include "image_file.h"
#include <errno.h>
#include <fcntl.h>
#include <string.h>
#include <unistd.h>

static int consume(const char *path, uint8_t *buffer, size_t capacity,
                   const uint8_t *expected, size_t size,
                   image_progress progress, bool exact)
{
    if (!size || !capacity || (!expected && size > capacity))
        return -EFBIG;
    int fd = open(path, O_RDONLY);
    if (fd < 0)
        return -errno;
    int result = 0;
    size_t done = 0;
    while (done < size)
    {
        if (progress && !progress(done, size))
        {
            result = -ECANCELED;
            break;
        }
        size_t bytes = size - done;
        if (bytes > capacity)
            bytes = capacity;
        uint8_t *dest = expected ? buffer : buffer + done;
        ssize_t n = read(fd, dest, bytes > 16384 ? 16384 : bytes);
        if (n < 0 && errno == EINTR)
            continue;
        if (n <= 0)
        {
            result = n ? -errno : -EIO;
            break;
        }
        if (expected && memcmp(dest, expected + done, n))
        {
            result = -EILSEQ;
            break;
        }
        done += n;
    }
    uint8_t extra;
    if (!result && exact && read(fd, &extra, 1) != 0)
        result = -EIO;
    if (close(fd) && !result)
        result = -errno;
    if (!result && progress && !progress(done, size))
        result = -ECANCELED;
    return result;
}

int image_read(const char *path, uint8_t *buffer, size_t capacity, size_t size,
               image_progress progress)
{
    return consume(path, buffer, capacity, NULL, size, progress, true);
}

int image_prefix(const char *path, uint8_t *buffer, size_t bytes)
{
    return consume(path, buffer, bytes, NULL, bytes, NULL, false);
}

int image_compare(const char *path, uint8_t *scratch, size_t capacity,
                  const uint8_t *expected, size_t size, image_progress progress)
{
    if (!expected)
        return -EINVAL;
    return consume(path, scratch, capacity, expected, size, progress, true);
}

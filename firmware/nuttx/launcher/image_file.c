#include "image_file.h"
#include <errno.h>
#include <fcntl.h>
#include <unistd.h>

int image_read(const char *path, uint8_t *buffer, size_t capacity, size_t size,
               image_progress progress)
{
    if (!size || size > capacity)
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
        ssize_t n = read(fd, buffer + done, bytes > 16384 ? 16384 : bytes);
        if (n < 0 && errno == EINTR)
            continue;
        if (n <= 0)
        {
            result = n ? -errno : -EIO;
            break;
        }
        done += n;
    }
    uint8_t extra;
    if (!result && read(fd, &extra, 1) != 0)
        result = -EIO;
    if (close(fd) && !result)
        result = -errno;
    if (!result && progress && !progress(done, size))
        result = -ECANCELED;
    return result;
}

#include "saves.h"
#include "console_image.h"
#include "volume.h"
#include <errno.h>
#include <nuttx/clock.h>
#include <nuttx/crc32.h>
#include <nuttx/semaphore.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

// All media operations run on the supervisor. The child waits with its
// archive intact. Even on forced exit the supervisor owns its heap until
// the last request has finished and the task has retired.
static sem_t ready = SEM_INITIALIZER(0), done = SEM_INITIALIZER(0);
static bool resync;
static struct
{
    unsigned slot, size;
    void *buffer;
    int result;
    bool recovered;
} request;

void saves_reset(void)
{
    nxsem_reset(&ready, 0);
    nxsem_reset(&done, 0);
    resync = false;
}

static int exchange(unsigned slot, void *buffer, unsigned size)
{
    request.recovered = false;
    request.slot = slot;
    request.buffer = buffer;
    request.size = size;
    resync = true;
    if (nxsem_post(&ready) < 0 || nxsem_wait_uninterruptible(&done) < 0)
        exit(EXIT_FAILURE);
    return request.result;
}

int saves_list(char titles[][SAVE_TITLE])
{
    memset(titles, 0, SAVE_SLOTS * SAVE_TITLE);
    return exchange(SAVE_SLOTS, titles, 0);
}

int saves_read(unsigned slot, uint8_t *data)
{
    return slot < SAVE_SLOTS ? exchange(slot, data, 0) : -EINVAL;
}

int saves_write(unsigned slot, uint8_t *data, unsigned size)
{
    if (slot >= SAVE_SLOTS || size > SAVE_LIMIT || size < SAVE_TITLE)
        return -EINVAL;
    return exchange(slot, data, size);
}

bool saves_recovered(void)
{
    return request.result > 0 && request.recovered;
}

bool saves_resync(void)
{
    bool pending = resync;
    resync = false;
    return pending;
}

// Two independent FAT files per slot. A header binds the entire archive
// to one edition, slot and generation. Numeric fields are little endian
// on RD32. The checksum excludes only its own word.
struct record
{
    uint32_t checksum;
    char magic[4];
    uint32_t edition, slot, generation;
    uint8_t data[SAVE_LIMIT];
};

#define HEADER offsetof(struct record, data)
#define MAGIC "UAC1"

static uint32_t checksum(const struct record *r, size_t bytes)
{
    return crc32((const uint8_t *)r->magic, bytes - sizeof(r->checksum));
}

struct copy
{
    char path[sizeof(SD_SAVES "/SHR_1A.SAV")];
    bool occupied, owned;
    uint32_t generation, checksum;
};

static int inspect(struct copy *copy, enum edition id, unsigned slot,
                   unsigned bank, struct record *r, bool prefix)
{
    static const char *const names[EDITIONS] = {"SHR", "ULT", "D2", "HRT"};
    snprintf(copy->path, sizeof(copy->path), SD_SAVES "/%s_%u%c.SAV", names[id],
             slot + 1, 'A' + bank);
    struct stat st;
    if (stat(copy->path, &st) < 0)
        return errno == ENOENT ? 0 : -errno;
    copy->occupied = true;
    if (!S_ISREG(st.st_mode))
        return 0;
    // FAT publishes a zero length at create/truncate, before syncing
    // the new size. Reuse an interrupted file at this reserved name.
    if (!st.st_size)
        copy->owned = true;
    if (st.st_size < HEADER || st.st_size > sizeof(*r))
        return 0;
    int rc = prefix
                 ? image_prefix(copy->path, (uint8_t *)r, HEADER + SAVE_TITLE)
                 : image_read(copy->path, (uint8_t *)r, sizeof(*r), st.st_size,
                              NULL);
    if (rc)
        return rc;
    if (memcmp(r->magic, MAGIC, sizeof(r->magic)) ||
        r->edition != (unsigned)id || r->slot != slot)
        return 0;
    copy->owned = true;
    unsigned size = st.st_size - HEADER;
    // The native header is 50 bytes, followed by game state and EOF.
    if (!r->generation || size < 51 || !memchr(r->data, 0, SAVE_TITLE))
        return 0;
    // Both menus use an empty title to disable a slot. A damaged title
    // must not displace a usable partner in the prefix-only listing.
    if (prefix && !r->data[0])
        return 0;
    if (!prefix &&
        (r->data[size - 1] != 0x1d || r->checksum != checksum(r, st.st_size)))
        return 0;
    copy->generation = r->generation;
    copy->checksum = r->checksum;
    return size;
}

static int store(struct copy *target, enum edition id, unsigned slot,
                 uint32_t generation, struct record *r)
{
    if (target->occupied && !target->owned)
        return -EEXIST;
    if (!generation)
        return -EOVERFLOW;
    size_t bytes = HEADER + request.size;
    memcpy(r->magic, MAGIC, sizeof(r->magic));
    r->edition = id;
    r->slot = slot;
    r->generation = generation;
    memcpy(r->data, request.buffer, request.size);
    r->checksum = checksum(r, bytes);
    int rc = volume_save(target->path, target->occupied, (uint8_t *)r, bytes);
    if (volume_close() < 0 && !rc)
        rc = -EIO;
    if (!rc)
        rc = volume_saves(false);
    if (!rc)
    {
        uint8_t scratch[1024];
        rc = image_compare(target->path, scratch, sizeof(scratch), (uint8_t *)r,
                           bytes, NULL);
    }
    return rc;
}

static int select_copy(enum edition id, unsigned slot, struct record *r,
                       bool prefix)
{
    struct copy copies[2] = {0};
    bool listing = request.slot == SAVE_SLOTS;
    unsigned newest = 0;
    int size = 0, missing = -ENOENT;
    for (unsigned i = 0; i < 2; ++i)
    {
        int n = inspect(&copies[i], id, slot, i, r, prefix);
        if (n < 0)
        {
            // Don't overwrite a copy we couldn't inspect. A read or menu
            // can still use its partner and unrelated slots.
            if (request.size)
                return n;
            missing = n;
            // The block driver fences the entire mount on a short I/O.
            // Reprobe read-only before looking at any other file.
            int rc = volume_saves(false);
            if (rc)
                return rc;
            continue;
        }
        if (!n || (size && copies[i].generation <= copies[newest].generation))
            continue;
        newest = i;
        size = n;
        if (listing)
            memcpy((char *)request.buffer + SAVE_TITLE * slot, r->data,
                   SAVE_TITLE);
        else if (!request.size)
            memcpy(request.buffer, r->data, n);
    }
    if (size && copies[0].generation == copies[1].generation &&
        copies[0].checksum != copies[1].checksum)
        return -EILSEQ;
    if (listing)
        return 0;
    if (!request.size)
    {
        const struct copy *other = &copies[1 - newest];
        request.recovered =
            missing != -ENOENT || (other->occupied && !other->generation);
        return size ? size : missing;
    }
    unsigned next = size ? 1 - newest : copies[0].occupied;
    return store(&copies[next], id, slot, copies[newest].generation + 1, r);
}

static int visit(enum edition id, unsigned slot, struct record *r)
{
    if (request.slot != SAVE_SLOTS)
        return select_copy(id, slot, r, false);

    // A damaged generation can tie the intact partner. Only pay for two
    // full reads on an ambiguous pair, and never offer a genuine conflict.
    char *title = (char *)request.buffer + SAVE_TITLE * slot;
    int rc = select_copy(id, slot, r, true);
    if (rc == -EILSEQ)
    {
        *title = 0;
        rc = select_copy(id, slot, r, false);
        if (rc)
            *title = 0;
        if (rc == -EILSEQ)
            return 0;
    }
    return rc;
}

static int process(enum edition id)
{
    struct record *r = malloc(sizeof(*r));
    if (!r)
        return -ENOMEM;
    int rc = volume_saves(request.size != 0);
    if (!rc)
    {
        if (request.slot == SAVE_SLOTS)
        {
            for (unsigned i = 0; i < SAVE_SLOTS && !rc; ++i)
                rc = visit(id, i, r);
        }
        else
            rc = visit(id, request.slot, r);
        if (volume_close() < 0 && rc >= 0)
            rc = -EIO;
    }
    free(r);
    return rc == -ENOENT && request.slot == SAVE_SLOTS ? 0 : rc;
}

void saves_service(void)
{
    // Wake immediately for a request, periodically for a killed child.
    if (nxsem_tickwait_uninterruptible(&ready, MSEC2TICK(50)) < 0)
        return;
    request.result = -EINVAL;
    for (enum edition id = SHAREWARE; id < EDITIONS; ++id)
        if (!strcmp(edition_info(id).name, session_image().name))
        {
            request.result = process(id);
            break;
        }
    if (request.result < 0)
        printf("SD savegame error %d\n", request.result);
    nxsem_post(&done);
}

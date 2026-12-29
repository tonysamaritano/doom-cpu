#pragma once
#include <sys/types.h>

struct file
{
    const struct file_operations *f_inode;
    int f_oflags;
    void *f_priv;
};

struct file_operations
{
    int (*open)(struct file *);
    int (*close)(struct file *);
    ssize_t (*read)(struct file *, char *, size_t);
    ssize_t (*write)(struct file *, const char *, size_t);
    int (*ioctl)(struct file *, int, unsigned long);
};

int register_driver(const char *, const struct file_operations *, mode_t,
                    void *);
int unregister_driver(const char *);
int file_open(struct file *, const char *, int, ...);
ssize_t file_read(struct file *, void *, size_t);
int file_close(struct file *);

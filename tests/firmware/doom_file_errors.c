/* Exercise the bare-metal file stubs linked into the game. */
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/stat.h>

_Noreturn void benchmark_failed(void)
{
    for (;;)
        ;
}

int main(void)
{
    errno = 0;
    if (fopen("file", "r") != NULL || errno != ENOENT)
        return 1;
    errno = 0;
    if (fclose(NULL) != EOF || errno != EBADF)
        return 2;
    errno = 0;
    if (fseek(NULL, 0, SEEK_SET) != -1 || errno != EBADF)
        return 3;
    errno = 0;
    if (ftell(NULL) != -1 || errno != EBADF)
        return 4;
    char byte = 0;
    errno = 0;
    if (fread(&byte, 1, 1, NULL) || errno != EBADF)
        return 5;
    errno = 0;
    if (fwrite(&byte, 1, 1, NULL) || errno != EBADF)
        return 6;
    errno = 0;
    if (remove("file") != -1 || errno != EROFS)
        return 7;
    errno = 0;
    if (rename("file", "new") != -1 || errno != EROFS)
        return 8;
    errno = 0;
    if (mkdir("dir", 0) != -1 || errno != EROFS)
        return 9;
    errno = 0;
    if (system(NULL) || system("") != -1 || errno != EPERM)
        return 10;
    printf("File errors OK\n");
    return 0;
}

#include <assert.h>

// Trigger the release's assertion path in the child running sh -c.
struct nsh_vtbl_s;
int __wrap_cmd_sleep(struct nsh_vtbl_s *vtbl, int argc, char **argv)
{
    ASSERT(argc == 0);
    return 0;
}

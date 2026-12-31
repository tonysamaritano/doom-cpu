#include <nuttx/config.h>
#include <string.h>

#include "../nshlib/nsh.h"
#include "../nshlib/nsh_console.h"

int __real_nsh_builtin(struct nsh_vtbl_s *, const char *, char **,
                       const struct nsh_param_s *);

// NSH 13.1.1 falls back to "sh -c" for background commands. If redirection
// prevents sh itself from starting, another fallback would recurse. Report
// a recognized command with failed status (1), leaving other lookups alone.
int __wrap_nsh_builtin(struct nsh_vtbl_s *vtbl, const char *cmd, char **argv,
                       const struct nsh_param_s *param)
{
    int result = __real_nsh_builtin(vtbl, cmd, argv, param);
    if (result < 0 && vtbl->np.np_bg && strcmp(cmd, "sh") == 0)
    {
        nsh_error(vtbl, g_fmtcmdfailed, cmd, "launch", NSH_ERRNO);
        return 1;
    }
    return result;
}

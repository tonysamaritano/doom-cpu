#include <nuttx/config.h>

// Kconfig strips C escapes from strings. Give NSH and readline the
// same ANSI suffix, even on redraw after editing a command.
#undef CONFIG_NSH_PROMPT_SUFFIX
#define CONFIG_NSH_PROMPT_SUFFIX " \033[1;36mUAC\033[0m nsh> "

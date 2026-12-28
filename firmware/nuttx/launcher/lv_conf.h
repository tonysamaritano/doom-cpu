#ifndef LV_CONF_H
#define LV_CONF_H

/* Use LVGL's opt-in defaults, independent of the OS's bundled LVGL config.
 * L8 is the index itself. Only solid fills and glyph masks are needed. */
#define LV_KCONFIG_PRESENT
#define LV_COLOR_DEPTH 8
#define LV_DRAW_BUF_STRIDE_ALIGN 1
#define LV_USE_DRAW_SW 1
#define LV_DRAW_SW_SUPPORT_L8 1
#define LV_USE_STDLIB_MALLOC LV_STDLIB_CLIB
#define LV_USE_STDLIB_STRING LV_STDLIB_CLIB
#define LV_USE_STDLIB_SPRINTF LV_STDLIB_CLIB
#define LV_USE_ASSERT_NULL 1
#define LV_USE_ASSERT_MALLOC 1
#define LV_ASSERT_HANDLER_INCLUDE <stdlib.h>
#define LV_ASSERT_HANDLER abort();
#define LV_FONT_CUSTOM_DECLARE                                                 \
    LV_FONT_DECLARE(tbt_mono) LV_FONT_DECLARE(tbt_title)
#define LV_FONT_DEFAULT &tbt_mono

#endif

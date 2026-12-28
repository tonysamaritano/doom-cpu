// The same drawing code runs on the console and in the host preview.
#include "menu.h"
#include "fonts.inc"
#include <lvgl.h>

enum
{
    INK = 0,
    PAPER = 253,
    TOMATO = 254,
    SKY = 255
};

/* Text is always ink on paper or the inverse. The entire antialiasing
 * ramp therefore stays below both solid accent indices. */
uint16_t menu_color(unsigned index)
{
    if (index == TOMATO)
        return lv_color_to_u16(lv_color_hex(0xe64d35));
    if (index == SKY)
        return lv_color_to_u16(lv_color_hex(0x9fbdd0));
    // TBT ink #202622 through paper #f5efe4.
    return lv_color_to_u16(lv_color_make(32 + 213 * index / PAPER,
                                         38 + 201 * index / PAPER,
                                         34 + 194 * index / PAPER));
}

static lv_color_t index_color(uint8_t index)
{
    // Equal channels give exact L8 values even for the two accents.
    return lv_color_make(index, index, index);
}

static void rect(lv_layer_t *layer, int x, int y, int w, int h, uint8_t color)
{
    lv_draw_rect_dsc_t style;
    lv_draw_rect_dsc_init(&style);
    style.bg_color = index_color(color);
    style.bg_opa = LV_OPA_COVER;
    lv_area_t area = {x, y, x + w - 1, y + h - 1};
    lv_draw_rect(layer, &style, &area);
}

static void text(lv_layer_t *layer, int x, int y, const char *s,
                 const lv_font_t *font, uint8_t color)
{
    lv_draw_label_dsc_t style;
    lv_draw_label_dsc_init(&style);
    style.font = font;
    style.color = index_color(color);
    style.text = s;
    lv_area_t area = {x, y, FRAME_WIDTH - 1, y + font->line_height - 1};
    lv_draw_label(layer, &style, &area);
}

static void key(lv_layer_t *layer, int x, const char *number)
{
    rect(layer, x, 169, 23, 21, INK);
    text(layer, x + 7, 170, number, &tbt_mono, PAPER);
}

static void device(lv_layer_t *layer, enum page page)
{
    // Stepped diagonal and an eight-bit silhouette for each tool.
    for (int i = 0; i < 16; ++i)
        rect(layer, 239 - i * 2, 33 + i * 8, 81 + i * 2, 8, SKY);
    if (page == PLAY)
    {
        rect(layer, 231, 78, 76, 40, INK);
        rect(layer, 235, 74, 68, 48, INK);
        rect(layer, 235, 82, 68, 28, PAPER);
        rect(layer, 239, 78, 60, 36, PAPER);
        rect(layer, 242, 92, 22, 7, INK);
        rect(layer, 250, 84, 7, 23, INK);
        rect(layer, 279, 97, 10, 10, TOMATO);
        rect(layer, 290, 86, 10, 10, TOMATO);
        rect(layer, 265, 109, 10, 3, INK);
    }
    else if (page == INFO)
    {
        for (int i = 0; i < 5; ++i)
        {
            rect(layer, 247 + i * 10, 63, 5, 68, INK);
            rect(layer, 235, 75 + i * 10, 68, 5, INK);
        }
        rect(layer, 242, 70, 54, 54, PAPER);
        rect(layer, 245, 73, 48, 48, INK);
        rect(layer, 255, 83, 28, 28, TOMATO);
        rect(layer, 249, 77, 4, 4, PAPER);
    }
    else
    {
        rect(layer, 233, 70, 72, 54, INK);
        rect(layer, 237, 74, 64, 7, PAPER);
        rect(layer, 240, 76, 10, 3, TOMATO);
        for (int i = 0; i < 4; ++i)
        {
            rect(layer, 244 + i * 3, 90 + i * 3, 5, 4, PAPER);
            rect(layer, 244 + i * 3, 108 - i * 3, 5, 4, PAPER);
        }
        rect(layer, 265, 108, 19, 4, TOMATO);
    }
}

static void draw(lv_event_t *event)
{
    static const struct
    {
        const char *number, *title, *description, *action;
    } items[] = {
        [PLAY] = {"01 / 03", "DOOM", "E1M1 / HANGAR", "PLAY"},
        [INFO] = {"02 / 03", "INFO", "SYSTEM DETAILS", "VIEW"},
        [SHELL] = {"03 / 03", "SHELL", "NUTTX CONSOLE", "OPEN"},
    };
    lv_layer_t *layer = lv_event_get_layer(event);
    enum page page = *(enum page *)lv_event_get_user_data(event);
    rect(layer, 14, 10, 12, 12, TOMATO);
    text(layer, 34, 7, "TONY BUILDS THINGS", &tbt_mono, INK);
    rect(layer, 0, 31, FRAME_WIDTH, 2, INK);
    rect(layer, 0, 161, FRAME_WIDTH, 2, INK);
    if (page == RESUME || page == QUIT_GAME)
    {
        bool resume = page == RESUME;
        text(layer, 246, 7, "PAUSED", &tbt_mono, INK);
        device(layer, PLAY);
        text(layer, 10, 54, "DOOM", &tbt_title, INK);
        rect(layer, 14, 130, 22, 4, TOMATO);
        text(layer, 44, 123, resume ? "RESUME GAME" : "QUIT TO HOME", &tbt_mono,
             INK);
        key(layer, 14, "3");
        key(layer, 41, "2");
        text(layer, 72, 170, "SWITCH", &tbt_mono, INK);
        key(layer, 139, "1");
        text(layer, 170, 170, "BACK", &tbt_mono, INK);
        key(layer, 228, "0");
        text(layer, 259, 170, resume ? "RESUME" : "QUIT", &tbt_mono, INK);
        return;
    }
    if (page == RESET_NEEDED)
    {
        text(layer, 14, 61, "CONSOLE STOPPED", &tbt_mono, INK);
        rect(layer, 14, 88, 36, 4, TOMATO);
        text(layer, 14, 112, "PRESS RESET TO RESTART", &tbt_mono, INK);
        return;
    }
    if (page == DETAILS || page == TERMINAL)
    {
        bool info = page == DETAILS;
        text(layer, 234, 7, info ? "SYSTEM" : "SERIAL", &tbt_mono, INK);
        text(layer, 14, 47,
             info ? "ARTY A7-100T   /   NUTTX " TBT_OS : "NUTTX SHELL",
             &tbt_mono, INK);
        rect(layer, 14, 73, 36, 4, TOMATO);
        text(layer, 14, 89,
             info ? "CPU     RD32IMD AT " TBT_MHZ " MHZ"
                  : "UART B     " TBT_BAUD " 8N1",
             &tbt_mono, INK);
        text(layer, 14, 117,
             info ? "VIDEO   320 X 200 / INDEXED" : "TYPE DOOM TO PLAY",
             &tbt_mono, INK);
        key(layer, 14, "1");
        text(layer, 46, 170, info ? "BACK" : "HOME", &tbt_mono, INK);
        return;
    }
    text(layer, 246, 7, items[page].number, &tbt_mono, INK);
    device(layer, page);
    text(layer, 10, 54, items[page].title, &tbt_title, INK);
    rect(layer, 14, 130, 22, 4, TOMATO);
    text(layer, 44, 123, items[page].description, &tbt_mono, INK);
    if (page == PLAY)
        text(layer, 14, 141, "HOME / HOLD 2 + 3", &tbt_mono, INK);
    key(layer, 14, "3");
    key(layer, 41, "2");
    text(layer, 72, 170, "BROWSE", &tbt_mono, INK);
    key(layer, 239, "0");
    text(layer, 271, 170, items[page].action, &tbt_mono, INK);
}

static enum page current;

static void complete(lv_display_t *display, const lv_area_t *area,
                     uint8_t *pixels)
{
    (void)area;
    (void)pixels;
    // The display buffer is the destination. The owner submits the snapshot.
    lv_display_flush_ready(display);
}

void menu_open(uint8_t *frame)
{
    lv_init();
    lv_display_t *display = lv_display_create(FRAME_WIDTH, FRAME_HEIGHT);
    lv_display_set_color_format(display, LV_COLOR_FORMAT_L8);
    lv_display_set_buffers(display, frame, NULL, FRAME_SIZE,
                           LV_DISPLAY_RENDER_MODE_FULL);
    lv_display_set_flush_cb(display, complete);
    lv_obj_t *screen = lv_display_get_screen_active(display);
    lv_obj_set_style_bg_color(screen, index_color(PAPER), 0);
    lv_obj_set_style_bg_opa(screen, LV_OPA_COVER, 0);
    lv_obj_add_event_cb(screen, draw, LV_EVENT_DRAW_MAIN, &current);
}

void menu_draw(enum page page)
{
    current = page;
    lv_obj_invalidate(lv_screen_active());
    lv_refr_now(NULL);
}

void menu_close(void)
{
    lv_deinit();
}

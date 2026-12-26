#pragma once

#include "button_stream.h"

struct button_stats
{
    unsigned peak, resyncs;
};

/* One consumer. Flushing returns the current time and held mask together. */
struct button_sample rd32_buttons_flush(void);
enum button_result rd32_buttons_take(struct button_sample *sample);
struct button_stats rd32_buttons_stats(void);

/* Stop the tick producer until reboot. Pending samples remain readable. */
void rd32_buttons_stop(void);

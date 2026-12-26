#pragma once

// The flat image retains engine globals until the next boot. Run once.
int doom_run(void);

// Also called on termination during startup. Never block or print here.
void doom_release(void);

#pragma once
#include "catalog.h"
#include "session.h"

// Startup and the supervisor update the menu snapshot only outside MENU.
void storage_home(void);
const struct catalog *storage_catalog(void);

// A request can come from a shell task. Only the supervisor runs services.
int storage_request(const char *command, const char *name);
bool storage_run(enum session_state action, bool dashboard);

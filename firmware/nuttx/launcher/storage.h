#pragma once
#include "session.h"

// A request can come from a shell task. Only the supervisor runs services.
int storage_request(const char *command, const char *name);
bool storage_run(enum session_state action, bool dashboard);

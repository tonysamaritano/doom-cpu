if(CONFIG_NSH_READLINE)
    target_sources(apps PRIVATE console_line.c)
    if(CONFIG_MMCSD)
        # SHA-256 is the only digest needed for game admission. Use the
        # pinned source without pulling the full crypto device library in.
        target_sources(apps PRIVATE console_builtin.c "${CMAKE_SOURCE_DIR}/crypto/sha2.c")
    endif()
    if(CONFIG_READLINE_EDIT AND CONFIG_READLINE_TABCOMPLETION)
        # With editing and completion, O3 inlining exceeds the RD32I
        # conditional branch range inside readline_common.
        get_target_property(apps_dir apps SOURCE_DIR)
        set_property(
            SOURCE "${apps_dir}/system/readline/readline_common.c" TARGET_DIRECTORY apps
            APPEND
            PROPERTY COMPILE_OPTIONS -Os
        )
        set_property(
            SOURCE "${apps_dir}/nshlib/nsh_prompt.c" TARGET_DIRECTORY apps
            APPEND
            PROPERTY COMPILE_OPTIONS "-include${CMAKE_CURRENT_SOURCE_DIR}/console_prompt.h"
        )
    endif()
endif()
if(CONFIG_SYSTEM_NSH AND CONFIG_RD32_CONSOLE_SERIAL AND CONFIG_SIG_DEFAULT)
    target_sources(apps PRIVATE console_session.c)
    set_property(
        SOURCE "${CMAKE_CURRENT_SOURCE_DIR}/console_session.c" TARGET_DIRECTORY apps
        APPEND
        PROPERTY INCLUDE_DIRECTORIES "${CMAKE_CURRENT_SOURCE_DIR}/../../boards/common"
    )
endif()
if(CONFIG_RD32_GAME)
    target_sources(apps PRIVATE game_memory.c game_stack.c)
    set(game_stack_size 16384)
    set_property(
        SOURCE "${CMAKE_CURRENT_SOURCE_DIR}/game_stack.c" TARGET_DIRECTORY apps
        APPEND
        PROPERTY COMPILE_DEFINITIONS "GAME_STACK_SIZE=${game_stack_size}"
    )
    # Share the shell's FIFO priority. The shell can request termination only
    # when the game yields, sleeps or blocks, never halfway through a draw.
    # The exit hook clears owner before draining TP1. Before enabling Ctrl-C
    # or termination by a higher-priority task, guard against a second signal
    # skipping the drain while the first exit is still in progress.
    if(CONFIG_RR_INTERVAL OR NOT CONFIG_INIT_PRIORITY EQUAL CONFIG_SYSTEM_NSH_PRIORITY)
        message(FATAL_ERROR "The game requires the shell and init task at one FIFO priority")
    endif()
    # Register only. The outer image supplies the application and its data.
    if(CONFIG_MMCSD)
        nuttx_add_application(NAME heretic PRIORITY ${CONFIG_SYSTEM_NSH_PRIORITY} STACKSIZE ${game_stack_size})
    endif()
    nuttx_add_application(NAME doom PRIORITY ${CONFIG_SYSTEM_NSH_PRIORITY} STACKSIZE ${game_stack_size})
endif()
if(CONFIG_RD32_PERF)
    target_sources(apps PRIVATE rdperf.c)
    set_property(
        SOURCE "${CMAKE_CURRENT_SOURCE_DIR}/rdperf.c" TARGET_DIRECTORY apps
        APPEND
        PROPERTY INCLUDE_DIRECTORIES "${CMAKE_CURRENT_SOURCE_DIR}/../../boards/common"
    )
    nuttx_add_application(NAME rdperf PRIORITY ${CONFIG_SYSTEM_NSH_PRIORITY} STACKSIZE 4096)
endif()

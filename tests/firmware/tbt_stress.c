// Link the production supervisor to a cheap, disposable game. Each pass
// still spawns and retires a real NuttX task on the shared scratch stack.
// No deferred data copy, renderer, button input or viewer traffic.
// The normal guest replay checks those paths separately.
#include "game.h"
#include "indexed_frame.h"
#include "launcher.h"
#include "rd32_io.h"
#include "session.h"
#include "soc.h"
#include "supervisor.h"
#include <errno.h>
#include <fcntl.h>
#include <nuttx/config.h>
#include <nuttx/fs/fs.h>
#include <nuttx/sched.h>
#include <sched.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

enum
{
    BEFORE = 1,
    PREPARE,
    ENGINE,
    EARLY_WAKE,
    FOREIGN,
    KILL_FIRST,
    KILL_BUSY,
    ROUNDS = 1000
};
static volatile unsigned round_id, closed, released;
static volatile bool running;
static enum
{
    DRAIN,
    GUARD,
    STUCK
} fault;
static unsigned rounds;
static pid_t supervisor;

void *game_malloc(size_t);
void game_free(void *);
bool __real_doom_stack_start(void);
void __real_game_heap_close(void);
int __real_waitpid(int, int *, int);

static void check(bool ok)
{
    if (!ok)
    {
        printf("STRESS FAILED %u\n", round_id);
        exit(EXIT_FAILURE);
    }
}

// The fault fixture owns this path. Registration must unwind the earlier
// two nodes without removing a device that belongs to someone else.
int __real_rd32_devices_register(void);
int __wrap_rd32_devices_register(void)
{
    if (*(volatile const uint32_t *)INPUTS_BASE & 4)
    {
        static const struct file_operations existing = {0};
        check(!register_driver(RD32_POWER, &existing, 0444, NULL));
    }
    return __real_rd32_devices_register();
}

static void check_devices(void)
{
    struct file file;
    struct rd32_panel panel;
    struct rd32_keys keys;
    struct rd32_power power;
    uint32_t first[COUNTERS], second[COUNTERS];
    check(file_open(&file, RD32_PANEL, O_RDWR) == -EBUSY);
    check(!file_open(&file, RD32_PANEL, O_RDONLY));
    check(file_read(&file, &panel, sizeof(panel)) == sizeof(panel));
    check(!panel.pixels && panel.panel_only && panel.width == FRAME_WIDTH &&
          panel.height == FRAME_HEIGHT);
    check(file_ioctl(&file, RD32_PANEL_PRESENT, 0) == -EACCES);
    check(!file_close(&file));
    check(!file_open(&file, RD32_BUTTONS, O_RDONLY));
    check(file_read(&file, &keys, sizeof(keys)) == sizeof(keys));
    check((keys.pins & 3) == (unsigned)fault);
    check(!file_close(&file));
    check(!file_open(&file, RD32_POWER, O_RDONLY));
    // The RTL fixture supplies known nonzero values on the metered SoC.
    // No meter register is safe to touch on the ordinary streaming SoC.
    if (keys.pins & 16)
    {
        check(file_read(&file, &power, sizeof(power)) == sizeof(power));
        check(power.sensors.input_mv == 5118 && power.sensors.input_ma == 500);
        check(power.sensors.core_mv == 996 && power.sensors.core_ma == 125);
        check(power.totals.epoch && power.totals.samples &&
              power.totals.retired);
        uint64_t start = power.totals.microjoules;
        usleep(10000);
        check(file_read(&file, &power, sizeof(power)) == sizeof(power));
        check(power.totals.microjoules > start && power.totals.core_uj);
        puts("METER CHECK OK");
    }
    else
        check(file_read(&file, &power, sizeof(power)) == -ENODEV);
    check(!file_close(&file));
    check(!file_open(&file, RD32_PERF, O_RDONLY));
    check(file_read(&file, first, sizeof(first) - 1) == -EMSGSIZE);
    check(file_read(&file, first, sizeof(first)) == sizeof(first));
    check(file_read(&file, second, sizeof(second)) == sizeof(second));
    check(first[CYCLES] != second[CYCLES] && first[RETIRED] != second[RETIRED]);
    check(!file_close(&file));
    puts("DEVICE CHECK OK");
}

bool __wrap_launcher_home(bool boot)
{
    check(boot == (round_id == 0));
    // A missing display on the first attempt must keep the shell usable.
    return round_id != 0;
}

void __wrap_launcher_error(void)
{
    check(fault == GUARD && round_id == rounds + 1);
    puts("GUARD BLOCKED");
}

void __wrap_launcher_wait(bool bypass)
{
    check(!running && closed == round_id && bypass == (round_id == 0));
    if (!round_id)
    {
        supervisor = getpid();
        fault = *(volatile const uint32_t *)INPUTS_BASE & 3;
        check_devices();
        extern volatile uint32_t __iwad_start[], __iwad_end[];
        volatile uint32_t *last =
            (volatile uint32_t *)((uintptr_t)__iwad_end - 4);
        *__iwad_start = 0x12345678;
        *last = 0xabcdef01;
        check(*__iwad_start == 0x12345678 && *last == 0xabcdef01);
        puts("IWAD WINDOW OK");
        rounds = fault == DRAIN ? ROUNDS : 10;
        check(doom_main(1, NULL) == EXIT_SUCCESS);
        check(doom_main(1, NULL) == EXIT_FAILURE);
    }
    else
        check(session_claim(REQUESTED));
    if (round_id == rounds)
    {
        check(released == rounds - 3);
        printf("%u REAPS\n", rounds);
    }
    ++round_id;
}

bool __wrap_doom_stack_start(void)
{
    // NuttX installs default signal actions in nxtask_start. Before that
    // point SIGKILL succeeds without doing anything. Park at the first
    // game call, before any guard or deferred state has been written.
    if (round_id == KILL_FIRST)
    {
        running = true;
        sleep(10);
        check(false);
    }
    if (round_id == BEFORE)
        exit(EXIT_FAILURE);
    return __real_doom_stack_start();
}

void __wrap_doom_prepare_memory(void)
{
    if (round_id == PREPARE)
    {
        check(doom_main(1, NULL) == EXIT_FAILURE);
        exit(EXIT_FAILURE);
    }
}

int __wrap_doom_run(void)
{
    if (round_id == ENGINE)
        exit(EXIT_FAILURE);
    if (round_id == FOREIGN)
        game_free(&rounds);
    running = true;
    if (round_id == KILL_BUSY || (fault == STUCK && round_id > rounds))
    {
        sleep(10);
        check(false);
    }
    if (fault == GUARD && round_id > rounds)
        *(volatile uint32_t *)nxsched_self()->stack_base_ptr = 0;
    if (round_id == EARLY_WAKE)
    {
        check(doom_main(1, NULL) == EXIT_FAILURE);
        usleep(40000);
    }
    // Intentionally leak. The private heap must reclaim it on every exit.
    check(game_malloc(6 * 1024 * 1024) != NULL);
    running = false;
    return EXIT_SUCCESS;
}

int __wrap_waitpid(int pid, int *status, int flags)
{
    if (getpid() != supervisor)
        return __real_waitpid(pid, status, flags);
    // Model notification while a child's close is still blocking.
    if (round_id == KILL_FIRST || round_id == EARLY_WAKE ||
        round_id == KILL_BUSY || (fault == STUCK && round_id > rounds))
    {
        usleep(10000);
        check(running && nxsched_get_tcb(pid));
        if (round_id == KILL_FIRST || round_id == KILL_BUSY)
        {
            check(kill(pid, SIGKILL) == 0);
            running = false;
        }
        else
        {
            if (fault == STUCK && round_id > rounds)
                puts("STUCK CHILD");
            return pid;
        }
    }
    return __real_waitpid(pid, status, flags);
}

bool __wrap_doom_release(void)
{
    check(!running);
    if (round_id == ENGINE)
        check(doom_main(1, NULL) == EXIT_FAILURE);
    ++released;
    if (round_id > rounds && fault == DRAIN)
    {
        puts("DRAIN BLOCKED");
        return false;
    }
    return true;
}

void __wrap_game_heap_close(void)
{
    check(!running && round_id <= rounds);
    __real_game_heap_close();
    ++closed;
}

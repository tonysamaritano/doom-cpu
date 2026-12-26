#include <errno.h>
#include <sched.h>
#include <semaphore.h>
#include <signal.h>
#include <string.h>
#include <unistd.h>

#include "nuttx_test.h"

static sem_t send_next;
static pid_t recipient;
static volatile int phase;

static void receive(int signo)
{
    sigset_t active;
    CHECK(getpid() == recipient && !up_interrupt_context());
    CHECK(up_irq_save() == 1);
    up_irq_enable();
    CHECK(sigprocmask(SIG_SETMASK, NULL, &active) == 0);
    CHECK(sigismember(&active, SIGTERM) && sigismember(&active, SIGALRM));
    CHECK(sigismember(&active, signo));
    if (signo == SIGUSR1)
    {
        CHECK(phase == 1 && !sigismember(&active, SIGUSR2));
        phase = 2;
        errno = EBUSY;
        CHECK(sem_post(&send_next) == 0);
        CHECK(phase == 3 && errno == EBUSY);
        phase = 4;
    }
    else
    {
        CHECK(signo == SIGUSR2 && phase == 4);
        CHECK(!sigismember(&active, SIGUSR1));
        errno = EINVAL;
        phase = 5;
    }
}

// Each post preempts the recipient. The second signal arrives inside the
// first handler, but NuttX serializes actions on the same thread.
static int sender(int argc, char **argv)
{
    CHECK(sem_wait(&send_next) == 0 && phase == 0);
    CHECK(kill(recipient, SIGUSR1) == 0);
    phase = 1;
    CHECK(sem_wait(&send_next) == 0 && phase == 2);
    CHECK(kill(recipient, SIGUSR2) == 0 && phase == 2);
    phase = 3;
    return 0;
}

void test_signals(void)
{
    struct sigaction action = {.sa_handler = receive};
    sigset_t before, after;
    recipient = getpid();
    sigemptyset(&before);
    sigaddset(&before, SIGTERM);
    CHECK(sigprocmask(SIG_SETMASK, &before, NULL) == 0);
    sigemptyset(&action.sa_mask);
    sigaddset(&action.sa_mask, SIGALRM);
    CHECK(sigaction(SIGUSR1, &action, NULL) == 0);
    CHECK(sigaction(SIGUSR2, &action, NULL) == 0);
    CHECK(sem_init(&send_next, 0, 0) == 0);
    CHECK(task_create("sender", CONFIG_INIT_PRIORITY + 1,
                      CONFIG_DEFAULT_TASK_STACKSIZE, sender, NULL) > 0);
    errno = E2BIG;
    CHECK(sem_post(&send_next) == 0);
    CHECK(phase == 5 && errno == E2BIG);
    CHECK(sigprocmask(SIG_SETMASK, NULL, &after) == 0);
    CHECK(!memcmp(&before, &after, sizeof(before)));
    CHECK(sem_destroy(&send_next) == 0);
    up_puts("Signals delivered");
}

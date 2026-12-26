// RD32IMD has no wait-for-interrupt instruction. Return to the NuttX idle
// loop with interrupts enabled so it can continue deferred work.
void up_idle(void)
{
}

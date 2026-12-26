/* Syncs, then restarts the clock into its bootloader: reboot(2) with "bootloader" as its argument.
   No libc, so it is small enough to paste over the USB console. */
static long sc(long n, long a, long b, long c, long d)
{
	register long r7 asm("r7") = n;
	register long r0 asm("r0") = a;
	register long r1 asm("r1") = b;
	register long r2 asm("r2") = c;
	register long r3 asm("r3") = d;
	asm volatile("svc 0" : "+r"(r0) : "r"(r7), "r"(r1), "r"(r2), "r"(r3) : "memory");
	return r0;
}

void _start(void)
{
	sc(36, 0, 0, 0, 0);                                                 /* sync */
	sc(88, 0xfee1dead, 672274793, 0xA1B2C3D4, (long)"bootloader");      /* reboot, RESTART2 */
	sc(1, 1, 0, 0, 0);                                                  /* exit */
}

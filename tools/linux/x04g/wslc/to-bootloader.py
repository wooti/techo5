"""Restarts a clock running TECHO5 into its bootloader (fastboot), over the USB console.
TECHO5 has no command for this, so a 600-byte helper (rb.c, built by rb.sh into rb.b64) asks the kernel."""
import os, subprocess, sys, time
here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(here, "..", "..", ".."))
from techo5lib import Console, CONSOLE_TECHO5
b64 = open(os.path.join(here, 'rb.b64')).read().strip()
c = Console('', CONSOLE_TECHO5)
out = c.run('echo %s | base64 -d | gzip -dc > /tmp/rb && chmod 755 /tmp/rb && /bin/sync && echo HELPER-OK' % b64)
if not out or 'HELPER-OK' not in out:
    sys.exit('No answer on the USB console: is the clock plugged in, running TECHO5, and up for a minute?')
c.run('(sleep 1; /tmp/rb) >/dev/null 2>&1 &')
for _ in range(15):
    time.sleep(3)
    r = subprocess.run(['fastboot', 'devices'], capture_output=True, text=True, timeout=10)
    if 'fastboot' in r.stdout:
        sys.exit(print('In the bootloader:', r.stdout.strip()))
sys.exit('It restarted, but fastboot cannot see it: check the driver in Device Manager.')

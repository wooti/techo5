#!/usr/bin/env python3
"""Runs commands on a clock running TECHO5, over its USB console (a root shell):
    python console.py "uptime" "cat /etc/techo5-release"
Connect one clock at a time."""
import os
import sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..'))
from techo5lib import CONSOLE_TECHO5, Console, list_consoles  # noqa: E402

if len(list_consoles(CONSOLE_TECHO5)) != 1:
    sys.exit('Found %d TECHO5 consoles on USB; need exactly one.' % len(list_consoles(CONSOLE_TECHO5)))
c = Console('', CONSOLE_TECHO5)
for command in sys.argv[1:]:
    out = c.run(command)
    print('$ %s\n%s' % (command, '(no answer: is it still starting?)' if out is None else out))

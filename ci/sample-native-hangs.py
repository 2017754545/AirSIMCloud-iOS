"""Retain diagnostic stacks when a fixture process stays alive unusually long."""
from pathlib import Path
import subprocess
import sys
import time

output = Path('build/hang-samples')
output.mkdir(parents=True, exist_ok=True)
first_seen = {}
captured = set()
while True:
    result = subprocess.run(['pgrep', '-x', 'AirSIMCloudV2'], capture_output=True, text=True)
    active = {int(value) for value in result.stdout.split() if value.isdigit()}
    first_seen = {pid:when for pid,when in first_seen.items() if pid in active}
    for pid in active:
        started = first_seen.setdefault(pid, time.monotonic())
        if pid in captured or time.monotonic() - started < 45:
            continue
        captured.add(pid)
        with (output / f'app-{pid}-capture.log').open('wb') as log:
            for command in [
                ['sample', str(pid), '2', '10', '-file', str(output / f'app-{pid}.txt')],
                ['xcrun', 'simctl', 'io', sys.argv[1], 'screenshot', str(output / f'app-{pid}.png')],
            ]:
                try:
                    subprocess.run(command, stdout=log, stderr=log, timeout=15, check=False)
                except subprocess.TimeoutExpired:
                    log.write(b'Diagnostic capture timed out\n')
    time.sleep(2)

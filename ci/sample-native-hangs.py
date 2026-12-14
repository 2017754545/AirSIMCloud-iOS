"""Retain diagnostic stacks when a fixture process stays alive unusually long."""
from pathlib import Path
import subprocess
import sys
import time
import os
import uuid

output = Path('build/hang-samples')
output.mkdir(parents=True, exist_ok=True)
first_seen = {}
captured = set()
device=str(uuid.UUID(sys.argv[1])).upper()
product=os.environ.get('APP_PRODUCT','AirSIMCloudV2')
if product not in {'AirSIMCloudV2','Voxora'}:raise ValueError('Unexpected app product')
while True:
    result = subprocess.run(['pgrep', '-x', product], capture_output=True, text=True,timeout=10)
    active=set()
    for value in result.stdout.split():
        if not value.isdigit():continue
        command=subprocess.run(['ps','-ww','-p',value,'-o','command='],capture_output=True,text=True,timeout=10).stdout
        if '/Devices/'+device+'/' in command:active.add(int(value))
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

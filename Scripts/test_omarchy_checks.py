"""Run generated command fixtures without installing packages or contacting hosts."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

check_script, update_script = map(Path, sys.argv[1:])
with tempfile.TemporaryDirectory() as temp:
    root = Path(temp)
    def tool(name, body):
        path = root / name
        path.write_text('#!/bin/sh\n' + body + '\n')
        path.chmod(0o700)
    tool('uname', 'echo Linux')
    tool('sudo', 'exit 1')
    tool('pacman', 'exit 0')
    tool('omarchy-update', 'echo UNEXPECTED_INSTALL; exit 99')
    tool('checkupdates', 'echo "repo-tool 1 -> 2"')
    tool('yay', 'echo "aur-tool 1 -> 2"')
    tool('mise', "printf '%s\\n' '" + json.dumps({'tool': {'current':'1.0.0','latest':'2.0.0'}}) + "'")
    tool('omarchy-migrate', 'echo migration-fixture.sh')
    env = dict(os.environ, PATH=str(root) + ':/opt/homebrew/bin:/usr/bin:/bin')
    def execute(path):
        return subprocess.run(['/bin/sh', str(path)], env=env, text=True, capture_output=True, timeout=15)
    result = execute(check_script)
    assert result.returncode == 0, result.stdout + result.stderr
    assert 'PACKAGE_COUNT:4' in result.stdout, result.stdout
    for name in ['repo-tool','aur:aur-tool','mise:tool','omarchy:migrations']:
        assert 'PACKAGE:' + name + '|' in result.stdout, result.stdout
    tool('checkupdates', 'exit 1')
    result = execute(check_script)
    assert result.returncode != 0 and 'STATUS:metadata-failed' in result.stdout and 'STATUS:ok' not in result.stdout
    result = execute(update_script)
    assert result.returncode != 0 and 'UNEXPECTED_INSTALL' not in result.stdout
    tool('sudo', 'exit 0')
    tool('omarchy-update', 'if gum confirm fixture; then echo UNEXPECTED_REBOOT; exit 99; fi; echo NATIVE_UPDATE_FIXTURE')
    result = execute(update_script)
    assert result.returncode == 0 and 'UPDATE:ok' in result.stdout, result.stdout + result.stderr
    assert 'UNEXPECTED_REBOOT' not in result.stdout
    print('Omarchy fixtures passed: all categories counted, failed refresh not current, unauthorized install blocked')

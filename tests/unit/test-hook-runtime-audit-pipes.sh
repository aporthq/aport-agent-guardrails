#!/bin/bash
# A completed audit must close captured hook output, not wait for its watchdog.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
python3 - "$ROOT" << 'PY'
import os
from pathlib import Path
import subprocess
import sys
import tempfile

root = Path(sys.argv[1])
with tempfile.TemporaryDirectory(prefix="aport-audit-pipes-") as directory:
    audit = Path(directory) / "audit.log"
    process = subprocess.Popen(
        ["bash", "-c", 'source "$1/bin/lib/hook-runtime.sh"; '
         'aport_hook_append_audit_line "$2" audit-regression',
         "audit-pipes", str(root), str(audit)],
        stdout=subprocess.PIPE, stderr=subprocess.PIPE,
    )
    try:
        assert process.wait(timeout=10) == 0, "AUDIT_APPEND_SUCCEEDS"
        assert audit.read_text() == "audit-regression\n", "AUDIT_APPENDED_ONCE"
        for stream in (process.stdout, process.stderr):
            os.set_blocking(stream.fileno(), False)
            try:
                output = os.read(stream.fileno(), 4096)
            except BlockingIOError:
                raise AssertionError(
                    "AUDIT_WATCHDOG_PIPE_CLOSED: a completed writer left hook output open"
                ) from None
            assert output == b"", "AUDIT_WRITER_HAS_NO_PROTOCOL_OUTPUT"
    finally:
        for stream in (process.stdout, process.stderr):
            stream.close()
        if process.poll() is None:
            process.kill()
            process.wait()

    # Retain the real timeout wrapper and append failure mapping. The stalled
    # writer execs sleep so the production watchdog owns the actual writer PID.
    result = subprocess.run(
        ["bash", "-c", 'source "$1/bin/lib/hook-runtime.sh"; '
         'aport_hook_run_audit_python_writer() { exec /bin/sleep 30; }; '
         'aport_hook_append_audit_line "$2" stalled-regression',
         "audit-timeout", str(root), str(audit)],
        capture_output=True, timeout=8,
    )
    assert result.returncode == 1, "AUDIT_STALLED_WRITER_FAILS_CLOSED"
    assert result.stdout == b"", "AUDIT_TIMEOUT_HAS_NO_PROTOCOL_OUTPUT"
    assert audit.read_text() == "audit-regression\n", "AUDIT_TIMEOUT_DID_NOT_APPEND"

print("PASS: completed audit closes output pipes; stalled writer remains bounded and fails closed")
PY

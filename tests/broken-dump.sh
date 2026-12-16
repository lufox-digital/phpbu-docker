#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Lufox Digital GmbH
#
# End-to-end test of a compressed database dump. A stand-in for mysqldump
# writes 200 kB and then ends with a given exit code. phpbu must report the
# exit code 0 as a good backup and every other one as a failure, although gzip
# at the end of the pipe succeeds both times.
#
# Usage: tests/broken-dump.sh <image>

set -euo pipefail

IMAGE="${1:?usage: tests/broken-dump.sh <image>}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cat > "$WORK/mysqldump" <<'EOF'
#!/bin/sh
head -c 150000 /dev/urandom | base64
exit "$DUMP_EXIT_CODE"
EOF
cat > "$WORK/backup.json" <<'EOF'
{
  "verbose": true,
  "backups": [
    {
      "name": "database",
      "source": {
        "type": "mysqldump",
        "options": {"databases": "test", "pathToMysqldump": "/stand-in"}
      },
      "target": {
        "dirname": "/tmp/backups",
        "filename": "database.sql",
        "compress": "gzip"
      },
      "checks": [{"type": "sizemin", "value": "1k"}]
    }
  ]
}
EOF
chmod 755 "$WORK" "$WORK/mysqldump"
chmod 644 "$WORK/backup.json"

run() {
  local exit_code="$1"
  docker run --rm -e "DUMP_EXIT_CODE=$exit_code" \
    -v "$WORK:/stand-in:ro" \
    "$IMAGE" --configuration=/stand-in/backup.json
}

if ! run 0; then
  echo "::error::a complete dump was reported as a failure"
  exit 1
fi
if run 2; then
  echo "::error::a dump that broke off was reported as a good backup"
  exit 1
fi
echo "OK: a complete dump passes, a dump that breaks off fails"

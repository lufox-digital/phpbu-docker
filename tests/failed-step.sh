#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Lufox Digital GmbH
#
# End-to-end test of the exit code when a step after the backup fails. The
# container has no network, so the copy over SFTP fails in every image: the
# minimal one has no SFTP library, and the full one cannot reach a server.
# phpbu must end with an error then, and the backup file must still be there.
# Without the copy the same backup must end with exit code 0.
#
# Usage: tests/failed-step.sh <image>

set -euo pipefail

IMAGE="${1:?usage: tests/failed-step.sh <image>}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

config() {
  cat <<EOF
{
  "verbose": true,
  "backups": [
    {
      "name": "files",
      "source": {"type": "tar", "options": {"path": "/app/vendor/phpbu"}},
      "target": {"dirname": "/tmp/backups", "filename": "files.tar"},
      "syncs": [$1]
    }
  ]
}
EOF
}

config '' > "$WORK/good.json"
config '{
        "type": "sftp",
        "options": {
          "host": "127.0.0.1",
          "user": "backup",
          "password": "secret",
          "path": "files"
        }
      }' > "$WORK/failed-copy.json"
chmod 755 "$WORK"
chmod 644 "$WORK"/*.json

# Prints "<exit code of phpbu> <size of the backup file>" as the last line.
run() {
  docker run --rm --network none -v "$WORK:/config:ro" --entrypoint sh "$IMAGE" -c '
    status=0
    /app/docker-entrypoint.sh --configuration="/config/$1" >&2 || status=$?
    echo "$status $(wc -c < /tmp/backups/files.tar)"
  ' sh "$1"
}

read -r status size < <(run good.json)
if [[ "$status" -ne 0 || "$size" -eq 0 ]]; then
  echo "::error::a good backup ended with exit code $status and a file of $size bytes"
  exit 1
fi
read -r status size < <(run failed-copy.json)
if [[ "$size" -eq 0 ]]; then
  echo "::error::the backup file is missing after a failed copy"
  exit 1
fi
if [[ "$status" -eq 0 ]]; then
  echo "::error::a failed copy ended with exit code 0"
  exit 1
fi
echo "OK: a good backup ends with 0, a failed copy with $status, and the backup file stays"

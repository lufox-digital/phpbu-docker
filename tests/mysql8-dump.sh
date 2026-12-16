#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Lufox Digital GmbH
#
# End-to-end test of a dump from a MySQL 8 server. Its default login method is
# caching_sha2_password, and the client loads that method from a plugin file.
# Without the file a dump with that login method fails.
#
# Usage: tests/mysql8-dump.sh <image>

set -euo pipefail

IMAGE="${1:?usage: tests/mysql8-dump.sh <image>}"
# mysql:8.4, pinned by digest.
MYSQL_IMAGE="mysql:8.4@sha256:2eefa37102820b382a2655dd5f0d3c237dc9e7101881cf8606f0552b134676ac"
RUN_ID="phpbu-mysql8-test-$$"
WORK="$(mktemp -d)"

cleanup() {
  docker rm -fv "$RUN_ID-server" >/dev/null 2>&1 || true
  docker network rm "$RUN_ID" >/dev/null 2>&1 || true
  rm -rf "$WORK"
}
trap cleanup EXIT

# The server has a certificate of its own, so the client must not verify it.
printf '[client]\nskip-ssl-verify-server-cert\n' > "$WORK/my.cnf"
chmod 755 "$WORK"
chmod 644 "$WORK/my.cnf"

docker network create "$RUN_ID" >/dev/null
docker run -d --name "$RUN_ID-server" --network "$RUN_ID" \
  -e MYSQL_ROOT_PASSWORD=secret -e MYSQL_DATABASE=app "$MYSQL_IMAGE" >/dev/null

# The server restarts once during its setup and opens the network port only
# after that (at most 120 seconds).
for _ in $(seq 1 60); do
  if docker exec "$RUN_ID-server" mysql -h127.0.0.1 -uroot -psecret \
    -e 'CREATE TABLE app.marker (id INT)' >/dev/null 2>&1; then
    break
  fi
  sleep 2
done

status=0
docker run --rm --network "$RUN_ID" -v "$WORK:/cnf:ro" -e MYSQL_HOME=/cnf \
  --entrypoint mysqldump "$IMAGE" -h "$RUN_ID-server" -uroot -psecret app \
  > "$WORK/dump.sql" || status=$?

if [[ "$status" -ne 0 ]] || ! grep -q 'CREATE TABLE .marker.' "$WORK/dump.sql"; then
  echo "::error::the dump from MySQL 8 failed with status $status"
  exit 1
fi
echo "OK: the dump from MySQL 8 contains the test table"

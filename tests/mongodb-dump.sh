#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Lufox Digital GmbH
#
# End-to-end test of the MongoDB tools, which the image builds from source: dump
# a collection from a server with login, drop it, restore it and read it back.
#
# Usage: tests/mongodb-dump.sh <image>

set -euo pipefail

IMAGE="${1:?usage: tests/mongodb-dump.sh <image>}"
# mongo:8, pinned by digest.
MONGO_IMAGE="mongo:8@sha256:34be06c7f5c32c92e765027e9a06b6dd7765906e724a809e3e988155695bf236"
RUN_ID="phpbu-mongodb-test-$$"
WORK="$(mktemp -d)"

cleanup() {
  docker rm -fv "$RUN_ID-server" >/dev/null 2>&1 || true
  docker network rm "$RUN_ID" >/dev/null 2>&1 || true
  rm -rf "$WORK"
}
trap cleanup EXIT

chmod 755 "$WORK"

docker network create "$RUN_ID" >/dev/null
docker run -d --name "$RUN_ID-server" --network "$RUN_ID" \
  -e MONGO_INITDB_ROOT_USERNAME=root -e MONGO_INITDB_ROOT_PASSWORD=secret \
  "$MONGO_IMAGE" >/dev/null

query() {
  docker exec "$RUN_ID-server" mongosh --quiet --host "$RUN_ID-server" \
    -u root -p secret --authenticationDatabase admin app --eval "$1"
}

tool() {
  docker run --rm -i --network "$RUN_ID" --entrypoint "$1" "$IMAGE" \
    --host "$RUN_ID-server" -u root -p secret --authenticationDatabase admin \
    --archive --gzip "${@:2}"
}

# During its setup the server listens on localhost only, so the first answer
# under its network name comes from the finished server (at most 120 seconds).
for _ in $(seq 1 60); do
  if query 'db.marker.insertOne({value: "kept"})' >/dev/null 2>&1; then
    break
  fi
  sleep 2
done

status=0
tool mongodump --db app > "$WORK/dump.gz" || status=$?
if [[ "$status" -ne 0 ]] || ! gzip -t "$WORK/dump.gz"; then
  echo "::error::mongodump failed with status $status"
  exit 1
fi

query 'db.marker.drop()' >/dev/null
tool mongorestore < "$WORK/dump.gz" || status=$?
found="$(query 'db.marker.countDocuments({value: "kept"})')"
if [[ "$status" -ne 0 || "$found" != "1" ]]; then
  echo "::error::mongorestore ended with status $status and ${found:-no} documents"
  exit 1
fi
echo "OK: the document is back after dump and restore"

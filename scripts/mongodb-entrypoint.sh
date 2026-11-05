#!/bin/sh
set -eu

test -s /run/local-runtime/mongodb-keyfile
install -m 0400 /run/local-runtime/mongodb-keyfile /data/db/.keyfile.tmp
chown 999:999 /data/db/.keyfile.tmp
mv -f /data/db/.keyfile.tmp /data/db/.keyfile
exec /usr/local/bin/docker-entrypoint.sh "$@"

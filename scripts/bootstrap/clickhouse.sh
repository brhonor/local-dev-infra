#!/bin/bash
set -eu

case "$APP_USER" in ''|*[!A-Za-z0-9_]*|[0-9]*) echo 'APP_USER has invalid characters' >&2; exit 2;; esac
[[ "$APP_PASSWORD" != *$'\n'* && "$APP_PASSWORD" != *$'\r'* ]] || { echo 'APP_PASSWORD cannot contain newlines' >&2; exit 2; }
escaped=${APP_PASSWORD//\\/\\\\}
escaped=${escaped//\'/\\\'}
clickhouse-client --host clickhouse --user "$CLICKHOUSE_USER" --password "$CLICKHOUSE_PASSWORD" --multiquery <<SQL
CREATE DATABASE IF NOT EXISTS demo;
CREATE DATABASE IF NOT EXISTS test;
CREATE USER IF NOT EXISTS ${APP_USER} IDENTIFIED WITH sha256_password BY '${escaped}';
ALTER USER ${APP_USER} IDENTIFIED WITH sha256_password BY '${escaped}';
GRANT SELECT, INSERT, CREATE TABLE, ALTER, TRUNCATE, DROP TABLE ON demo.* TO ${APP_USER};
GRANT SELECT, INSERT, CREATE TABLE, ALTER, TRUNCATE, DROP TABLE ON test.* TO ${APP_USER};
SQL
echo 'clickhouse bootstrap complete'

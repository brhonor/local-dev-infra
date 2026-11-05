#!/bin/bash
set -eu

case "$APP_USER" in
  ''|*[!A-Za-z0-9_]*|[0-9]*) echo 'APP_USER must start with a letter or underscore and contain only letters, numbers, underscores' >&2; exit 2;;
esac
[[ "$APP_PASSWORD" != *$'\n'* && "$APP_PASSWORD" != *$'\r'* ]] || { echo 'APP_PASSWORD cannot contain newlines' >&2; exit 2; }

escaped_password=${APP_PASSWORD//\\/\\\\}
escaped_password=${escaped_password//\'/\'\'}

MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql --protocol=TCP --host=mysql --user=root --batch <<SQL
CREATE DATABASE IF NOT EXISTS demo CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
CREATE DATABASE IF NOT EXISTS test CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
CREATE USER IF NOT EXISTS '${APP_USER}'@'%' IDENTIFIED BY '${escaped_password}';
ALTER USER '${APP_USER}'@'%' IDENTIFIED BY '${escaped_password}';
GRANT SELECT, INSERT, UPDATE, DELETE, CREATE, ALTER, INDEX, DROP, REFERENCES ON demo.* TO '${APP_USER}'@'%';
GRANT SELECT, INSERT, UPDATE, DELETE, CREATE, ALTER, INDEX, DROP, REFERENCES ON test.* TO '${APP_USER}'@'%';
SQL
echo 'mysql bootstrap complete'

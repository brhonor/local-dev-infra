#!/bin/sh
set -eu

admin_redis() { REDISCLI_AUTH="$REDIS_ADMIN_PASSWORD" redis-cli -h redis "$@"; }

admin_redis ACL SETUSER "$APP_USER" on resetpass ">$APP_PASSWORD" '~*' '&*' '+@all' >/dev/null
admin_redis ACL SAVE >/dev/null
admin_redis -n 0 SET local-dev-infra:demo:ready 1 >/dev/null
admin_redis -n 1 SET local-dev-infra:test:ready 1 >/dev/null
test "$(admin_redis -n 0 GET local-dev-infra:demo:ready)" = 1
test "$(admin_redis -n 1 GET local-dev-infra:test:ready)" = 1
echo 'redis bootstrap complete'

#!/usr/bin/env bash
# shellcheck disable=SC2016
set -Eeuo pipefail

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
compose() { docker compose --project-directory "$ROOT" --file "$ROOT/compose.yaml" "$@"; }
token="persist_$(date +%s)_$$"
services=("$@")
[[ ${#services[@]} -gt 0 ]] || services=(mysql redis postgres mongodb clickhouse kafka qdrant)
case "${BIND_ADDRESS:-127.0.0.1}" in
  0.0.0.0|::) base="http://127.0.0.1:6333";;
  *) base="http://${BIND_ADDRESS:-127.0.0.1}:6333";;
esac
cleanup() {
  set +e
  compose exec -T mysql sh -ec "MYSQL_PWD=\"\$APP_PASSWORD\" mysql -h127.0.0.1 -u\"\$APP_USER\" test -e \"DROP TABLE IF EXISTS ${token}\"" >/dev/null 2>&1
  compose exec -T postgres sh -ec "PGPASSWORD=\"\$APP_PASSWORD\" psql -h127.0.0.1 -U\"\$APP_USER\" -dtest -c \"DROP TABLE IF EXISTS ${token}\"" >/dev/null 2>&1
  compose exec -T mongodb sh -ec "mongosh --quiet -u \"\$APP_USER\" -p \"\$APP_PASSWORD\" --authenticationDatabase test test --eval 'db.getCollection(\"${token}\").drop()'" >/dev/null 2>&1
  compose exec -T clickhouse sh -ec "clickhouse-client --user \"\$APP_USER\" --password \"\$APP_PASSWORD\" --query \"DROP TABLE IF EXISTS test.${token}\"" >/dev/null 2>&1
  compose exec -T redis sh -ec 'REDISCLI_AUTH="$REDIS_ADMIN_PASSWORD" redis-cli -h 127.0.0.1 DEL "$1" >/dev/null' _ "persist:$token" >/dev/null 2>&1
  compose exec -T kafka sh -ec '/opt/kafka/bin/kafka-topics.sh --bootstrap-server 127.0.0.1:19092 --delete --topic "$1" >/dev/null 2>&1 || true' _ "persist-$token" >/dev/null 2>&1
  curl -fsS -H "api-key: $QDRANT_API_KEY" -X DELETE "$base/collections/${token}" >/dev/null 2>&1
}
trap cleanup EXIT

wait_healthy() {
  local service=$1 id state deadline=$((SECONDS + 90))
  while :; do
    id=$(compose ps -q "$service" 2>/dev/null || true)
    state=$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$id" 2>/dev/null || true)
    [[ "$state" == healthy ]] && return 0
    (( SECONDS < deadline )) || { echo "$service did not become healthy after restart" >&2; return 1; }
    sleep 2
  done
}

for service in "${services[@]}"; do
  case "$service" in
    mysql) compose exec -T mysql sh -ec "MYSQL_PWD=\"\$APP_PASSWORD\" mysql -h127.0.0.1 -u\"\$APP_USER\" test -e \"CREATE TABLE ${token}(v VARCHAR(100)); INSERT INTO ${token} VALUES('${token}')\"";;
    redis) compose exec -T redis sh -ec 'REDISCLI_AUTH="$REDIS_ADMIN_PASSWORD" redis-cli -h 127.0.0.1 SET "$1" "$1" >/dev/null' _ "persist:$token";;
    postgres) compose exec -T postgres sh -ec "PGPASSWORD=\"\$APP_PASSWORD\" psql -h127.0.0.1 -U\"\$APP_USER\" -dtest -c \"CREATE TABLE ${token}(v TEXT); INSERT INTO ${token} VALUES('${token}')\"";;
    mongodb) compose exec -T mongodb sh -ec "mongosh --quiet -u \"\$APP_USER\" -p \"\$APP_PASSWORD\" --authenticationDatabase test test --eval 'db.getCollection(\"${token}\").insertOne({_id:1,v:\"${token}\"})'" >/dev/null;;
    clickhouse) compose exec -T clickhouse sh -ec "clickhouse-client --user \"\$APP_USER\" --password \"\$APP_PASSWORD\" --multiquery --query \"CREATE TABLE test.${token}(v String) ENGINE=MergeTree ORDER BY tuple(); INSERT INTO test.${token} VALUES('${token}')\"";;
    kafka) compose exec -T kafka sh -ec '/opt/kafka/bin/kafka-topics.sh --bootstrap-server 127.0.0.1:19092 --create --topic "$1" --partitions 1 --replication-factor 1 >/dev/null' _ "persist-$token"; printf '%s\n' "$token" | compose exec -T kafka /opt/kafka/bin/kafka-console-producer.sh --bootstrap-server 127.0.0.1:19092 --topic "persist-$token" >/dev/null;;
    qdrant)
      curl -fsS -H "api-key: $QDRANT_API_KEY" -H 'Content-Type: application/json' -X PUT \
        -d '{"vectors":{"size":4,"distance":"Cosine"}}' "$base/collections/${token}" >/dev/null
      curl -fsS -H "api-key: $QDRANT_API_KEY" -H 'Content-Type: application/json' -X PUT \
        -d '{"points":[{"id":1,"vector":[0.1,0.2,0.3,0.4],"payload":{"source":"persistence"}}]}' \
        "$base/collections/${token}/points?wait=true" >/dev/null;;
  esac
  compose restart "$service" >/dev/null
  wait_healthy "$service"
  case "$service" in
    mysql) compose exec -T mysql sh -ec "MYSQL_PWD=\"\$APP_PASSWORD\" mysql -N -B -h127.0.0.1 -u\"\$APP_USER\" test -e \"SELECT v FROM ${token}\"" | grep -q "$token";;
    redis) compose exec -T redis sh -ec 'test "$(REDISCLI_AUTH="$REDIS_ADMIN_PASSWORD" redis-cli -h 127.0.0.1 GET "$1")" = "$1" && test "$(REDISCLI_AUTH="$APP_PASSWORD" redis-cli -h 127.0.0.1 --user "$APP_USER" GET "$1")" = "$1"' _ "persist:$token";;
    postgres) compose exec -T postgres sh -ec "PGPASSWORD=\"\$APP_PASSWORD\" psql -h127.0.0.1 -U\"\$APP_USER\" -dtest -Atc \"SELECT v FROM ${token}\"" | grep -q "$token";;
    mongodb) compose exec -T mongodb sh -ec "mongosh --quiet -u \"\$APP_USER\" -p \"\$APP_PASSWORD\" --authenticationDatabase test test --eval 'if (db.getCollection(\"${token}\").findOne({_id:1}).v !== \"${token}\") quit(2)'" >/dev/null;;
    clickhouse) compose exec -T clickhouse sh -ec "clickhouse-client --user \"\$APP_USER\" --password \"\$APP_PASSWORD\" --query \"SELECT v FROM test.${token}\"" | grep -q "$token";;
    kafka) compose exec -T kafka sh -ec '/opt/kafka/bin/kafka-console-consumer.sh --bootstrap-server 127.0.0.1:19092 --topic "$1" --from-beginning --max-messages 1 --timeout-ms 15000' _ "persist-$token" | grep -q "$token";;
    qdrant)
      curl -fsS -H "api-key: $QDRANT_API_KEY" "$base/collections/${token}" | grep -q '"green"'
      curl -fsS -H "api-key: $QDRANT_API_KEY" "$base/collections/${token}/points/1" | grep -q '"id":1';;
  esac
  printf '  %-12s persistence passed\n' "$service"
done

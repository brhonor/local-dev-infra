#!/usr/bin/env bash
# shellcheck disable=SC2016
set -Eeuo pipefail

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
compose() { docker compose --project-directory "$ROOT" --file "$ROOT/compose.yaml" "$@"; }
token="local_smoke_$(date +%s)_$$"
message="local-dev-infra-$token"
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
  compose exec -T redis sh -ec 'REDISCLI_AUTH="$REDIS_ADMIN_PASSWORD" redis-cli -h 127.0.0.1 DEL "$1" >/dev/null' _ "smoke:$token" >/dev/null 2>&1
  compose exec -T kafka sh -ec '/opt/kafka/bin/kafka-topics.sh --bootstrap-server 127.0.0.1:19092 --delete --topic "$1" >/dev/null 2>&1 || true' _ "smoke-$token" >/dev/null 2>&1
  curl -fsS -H "api-key: $QDRANT_API_KEY" -X DELETE "$base/collections/${token}" >/dev/null 2>&1
}
trap cleanup EXIT

for service in "${services[@]}"; do
  case "$service" in
    mysql)
      result=$(compose exec -T mysql sh -ec "MYSQL_PWD=\"\$APP_PASSWORD\" mysql -N -B -h127.0.0.1 -u\"\$APP_USER\" test -e \"CREATE TABLE ${token}(id INT PRIMARY KEY, v VARCHAR(100)); INSERT INTO ${token} VALUES (1, '${message}'); SELECT v FROM ${token} WHERE id=1\"")
      [[ "$result" == "$message" ]] || exit 1;;
    redis)
      compose exec -T redis sh -ec 'REDISCLI_AUTH="$APP_PASSWORD" redis-cli -h 127.0.0.1 --user "$APP_USER" SET "$1" "$2" >/dev/null; test "$(REDISCLI_AUTH="$APP_PASSWORD" redis-cli -h 127.0.0.1 --user "$APP_USER" GET "$1")" = "$2"' _ "smoke:$token" "$message";;
    postgres)
      result=$(compose exec -T postgres sh -ec "PGPASSWORD=\"\$APP_PASSWORD\" psql -h127.0.0.1 -U\"\$APP_USER\" -dtest -Atc \"CREATE TABLE ${token}(id INT PRIMARY KEY, v TEXT); INSERT INTO ${token} VALUES (1, '${message}'); SELECT v FROM ${token} WHERE id=1\"")
      [[ "$result" == *"$message"* ]] || exit 1;;
    mongodb)
      compose exec -T mongodb sh -ec "mongosh --quiet -u \"\$APP_USER\" -p \"\$APP_PASSWORD\" --authenticationDatabase test test --eval 'db.getCollection(\"${token}\").insertOne({_id:1,v:\"${message}\"}); if (db.getCollection(\"${token}\").findOne({_id:1}).v !== \"${message}\") quit(2)'" >/dev/null;;
    clickhouse)
      result=$(compose exec -T clickhouse sh -ec "clickhouse-client --user \"\$APP_USER\" --password \"\$APP_PASSWORD\" --multiquery --format TSVRaw --query \"CREATE TABLE test.${token}(id UInt32,v String) ENGINE=MergeTree ORDER BY id; INSERT INTO test.${token} VALUES(1,'${message}'); SELECT v FROM test.${token}\"")
      [[ "$result" == *"$message"* ]] || exit 1;;
    kafka)
      compose exec -T kafka sh -ec '/opt/kafka/bin/kafka-topics.sh --bootstrap-server 127.0.0.1:19092 --create --topic "$1" --partitions 1 --replication-factor 1 >/dev/null' _ "smoke-$token"
      printf '%s\n' "$message" | compose exec -T kafka /opt/kafka/bin/kafka-console-producer.sh --bootstrap-server 127.0.0.1:19092 --topic "smoke-$token" >/dev/null
      result=$(compose exec -T kafka /opt/kafka/bin/kafka-console-consumer.sh --bootstrap-server 127.0.0.1:19092 --topic "smoke-$token" --from-beginning --max-messages 1 --timeout-ms 15000)
      [[ "$result" == *"$message"* ]] || exit 1;;
    qdrant)
      curl -fsS -H "api-key: $QDRANT_API_KEY" -H 'Content-Type: application/json' -X PUT \
        -d '{"vectors":{"size":4,"distance":"Cosine"}}' "$base/collections/${token}" >/dev/null
      curl -fsS -H "api-key: $QDRANT_API_KEY" -H 'Content-Type: application/json' -X PUT \
        -d '{"points":[{"id":1,"vector":[0.1,0.2,0.3,0.4],"payload":{"source":"smoke"}}]}' "$base/collections/${token}/points?wait=true" >/dev/null
      curl -fsS -H "api-key: $QDRANT_API_KEY" -H 'Content-Type: application/json' -X POST \
        -d '{"query":[0.1,0.2,0.3,0.4],"limit":1}' "$base/collections/${token}/points/query" | grep -q '"id":1';;
  esac
  printf '  %-12s smoke passed\n' "$service"
done

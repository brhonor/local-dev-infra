#!/usr/bin/env bash
# shellcheck disable=SC1090,SC2016
set -Eeuo pipefail

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
ENV_FILE="$ROOT/.env"
COMPOSE_FILE="$ROOT/compose.yaml"
RUNTIME_DIR="$ROOT/.runtime"
WAIT_TIMEOUT_DEFAULT=300
SERVICES=(mysql redis postgres mongodb clickhouse kafka qdrant)

log() { printf '[local-dev-infra] %s\n' "$*"; }
warn() { printf '[local-dev-infra] WARNING: %s\n' "$*" >&2; }
die() { printf '[local-dev-infra] ERROR: %s\n' "$*" >&2; exit 1; }

compose() { docker compose --project-directory "$ROOT" --file "$COMPOSE_FILE" "$@"; }

qdrant_base() {
  case "${BIND_ADDRESS:-127.0.0.1}" in
    0.0.0.0|::) printf '%s' 'http://127.0.0.1:6333';;
    *) printf 'http://%s:6333' "${BIND_ADDRESS:-127.0.0.1}";;
  esac
}

service_ok() {
  local wanted=$1 item
  for item in "${SERVICES[@]}"; do [[ "$wanted" == "$item" ]] && return 0; done
  return 1
}

select_services() {
  local raw=${1:-} item
  SELECTED=()
  if [[ -z "$raw" ]]; then SELECTED=("${SERVICES[@]}"); return; fi
  for item in "$@"; do
    service_ok "$item" || die "未知服务 $item，可用服务：${SERVICES[*]}"
    [[ " ${SELECTED[*]-} " == *" $item "* ]] || SELECTED+=("$item")
  done
}

require_nonempty() {
  local name=$1 value=${!1-}
  [[ -n "$value" ]] || die "$name 不能为空"
}

validate_identifier() {
  local name=$1 value=$2
  [[ "$value" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || die "$name 必须以字母或下划线开头，并且只包含字母、数字、下划线"
}

validate_positive_integer() {
  local name=$1 value=$2
  [[ "$value" =~ ^[1-9][0-9]*$ ]] || die "$name 必须是正整数"
}

validate_memory() {
  local name=$1 value=$2
  [[ "$value" =~ ^[1-9][0-9]*([kKmMgGtTpP]([bB])?)?$ ]] || die "$name 不是有效的内存大小"
}

validate_cpu() {
  local name=$1 value=$2
  [[ "$value" =~ ^([1-9][0-9]*|[0-9]+\.[0-9]+)$ ]] || die "$name 必须是正数，例如 0.5 或 1.0"
}

validate_environment() {
  local key
  for key in TZ BIND_ADDRESS MYSQL_IMAGE REDIS_IMAGE POSTGRES_IMAGE MONGO_IMAGE \
    CLICKHOUSE_IMAGE KAFKA_IMAGE QDRANT_IMAGE MYSQL_MEMORY_LIMIT MYSQL_CPUS \
    REDIS_MAXMEMORY REDIS_MEMORY_LIMIT REDIS_CPUS POSTGRES_MEMORY_LIMIT POSTGRES_CPUS \
    MONGO_MEMORY_LIMIT MONGO_CPUS CLICKHOUSE_MEMORY_LIMIT CLICKHOUSE_CPUS KAFKA_MEMORY_LIMIT \
    KAFKA_CPUS QDRANT_MEMORY_LIMIT QDRANT_CPUS KAFKA_NUM_PARTITIONS BOOTSTRAP_TOPIC_PARTITIONS \
    KAFKA_RETENTION_HOURS KAFKA_RETENTION_BYTES KAFKA_SEGMENT_BYTES KAFKA_HEAP_OPTS QDRANT_VECTOR_SIZE \
    APP_USER APP_PASSWORD MYSQL_ROOT_PASSWORD REDIS_ADMIN_PASSWORD \
    POSTGRES_ADMIN_USER POSTGRES_ADMIN_PASSWORD MONGO_ADMIN_USER MONGO_ADMIN_PASSWORD \
    MONGO_REPLICA_SET MONGO_REPLICA_KEY CLICKHOUSE_ADMIN_USER CLICKHOUSE_ADMIN_PASSWORD \
    KAFKA_CLUSTER_ID KAFKA_ADVERTISED_HOST QDRANT_API_KEY QDRANT_DISTANCE; do
    require_nonempty "$key"
  done

  validate_identifier APP_USER "$APP_USER"
  validate_identifier POSTGRES_ADMIN_USER "$POSTGRES_ADMIN_USER"
  validate_identifier MONGO_ADMIN_USER "$MONGO_ADMIN_USER"
  validate_identifier CLICKHOUSE_ADMIN_USER "$CLICKHOUSE_ADMIN_USER"
  [[ "$MONGO_REPLICA_SET" =~ ^[A-Za-z][A-Za-z0-9_-]*$ ]] || die 'MONGO_REPLICA_SET 格式无效'
  [[ "${BIND_ADDRESS-}" != *[[:space:]]* ]] || die 'BIND_ADDRESS 不能包含空白字符'

  for key in APP_PASSWORD MYSQL_ROOT_PASSWORD REDIS_ADMIN_PASSWORD POSTGRES_ADMIN_PASSWORD \
    MONGO_ADMIN_PASSWORD MONGO_REPLICA_KEY CLICKHOUSE_ADMIN_PASSWORD QDRANT_API_KEY; do
    [[ "${!key}" != *$'\n'* && "${!key}" != *$'\r'* ]] || die "$key 不能包含换行"
  done
  [[ "$REDIS_ADMIN_PASSWORD" != *[[:space:]]* ]] || die 'REDIS_ADMIN_PASSWORD 不能包含空白字符（Redis ACL 文件需要单个密码 token）'

  validate_positive_integer WAIT_TIMEOUT "$WAIT_TIMEOUT"
  validate_positive_integer KAFKA_NUM_PARTITIONS "${KAFKA_NUM_PARTITIONS-}"
  validate_positive_integer BOOTSTRAP_TOPIC_PARTITIONS "${BOOTSTRAP_TOPIC_PARTITIONS-}"
  validate_positive_integer KAFKA_RETENTION_HOURS "${KAFKA_RETENTION_HOURS-}"
  validate_positive_integer KAFKA_RETENTION_BYTES "${KAFKA_RETENTION_BYTES-}"
  validate_positive_integer KAFKA_SEGMENT_BYTES "${KAFKA_SEGMENT_BYTES-}"
  validate_positive_integer QDRANT_VECTOR_SIZE "${QDRANT_VECTOR_SIZE-}"
  case "${QDRANT_DISTANCE-}" in Cosine|Euclid|Dot|Manhattan) ;; *) die 'QDRANT_DISTANCE 必须是 Cosine、Euclid、Dot 或 Manhattan';; esac

  for key in MYSQL_MEMORY_LIMIT REDIS_MEMORY_LIMIT POSTGRES_MEMORY_LIMIT MONGO_MEMORY_LIMIT \
    CLICKHOUSE_MEMORY_LIMIT KAFKA_MEMORY_LIMIT QDRANT_MEMORY_LIMIT; do
    validate_memory "$key" "${!key-}"
  done
  for key in MYSQL_CPUS REDIS_CPUS POSTGRES_CPUS MONGO_CPUS CLICKHOUSE_CPUS KAFKA_CPUS QDRANT_CPUS; do
    validate_cpu "$key" "${!key-}"
  done

  case "$APP_USER" in
    root|postgres|default|"$POSTGRES_ADMIN_USER"|"$MONGO_ADMIN_USER"|"$CLICKHOUSE_ADMIN_USER")
      die 'APP_USER 不能复用管理账号或 Redis default 用户';;
  esac
  if [[ "${BIND_ADDRESS-}" != 127.0.0.1 && "${BIND_ADDRESS-}" != localhost && "${BIND_ADDRESS-}" != ::1 ]]; then
    warn "BIND_ADDRESS=$BIND_ADDRESS 会把明文开发服务暴露给更大的网络范围；请确认这是有意的"
  fi
}

set_env_value() {
  local key=$1 value=$2 tmp
  tmp=$(mktemp "$ROOT/.env.tmp.XXXXXX")
  awk -v k="$key" -v v="$value" 'BEGIN{found=0} $0 ~ "^" k "=" {print k "=" v; found=1; next} {print} END{if(!found) print k "=" v}' "$ENV_FILE" >"$tmp"
  mv "$tmp" "$ENV_FILE"
}

init_env() {
  umask 077
  mkdir -p "$RUNTIME_DIR"
  chmod 0700 "$RUNTIME_DIR"
  if [[ ! -f "$ENV_FILE" ]]; then cp "$ROOT/.env.example" "$ENV_FILE"; log '已从 .env.example 创建 .env'; fi
  local key value
  for key in APP_PASSWORD MYSQL_ROOT_PASSWORD REDIS_ADMIN_PASSWORD POSTGRES_ADMIN_PASSWORD MONGO_ADMIN_PASSWORD CLICKHOUSE_ADMIN_PASSWORD QDRANT_API_KEY MONGO_REPLICA_KEY; do
    value=$(awk -F= -v k="$key" '$1==k {print substr($0,index($0,"=")+1); exit}' "$ENV_FILE")
    if [[ -z "$value" ]]; then
      set_env_value "$key" "$(openssl rand -hex 24)"
    fi
  done
  chmod 0600 "$ENV_FILE"
  # MongoDB 在容器启动时会把该文件复制到数据卷并设置为 mongodb 用户可读。
  set -a; . "$ENV_FILE"; set +a
  local keyfile_tmp="$RUNTIME_DIR/.mongodb-keyfile.tmp.$$"
  printf '%s' "$MONGO_REPLICA_KEY" >"$keyfile_tmp"
  chmod 0400 "$keyfile_tmp"
  mv -f "$keyfile_tmp" "$RUNTIME_DIR/mongodb-keyfile"
}

load_env() {
  [[ -f "$ENV_FILE" ]] || die '.env 不存在，请先运行 make init'
  set -a; . "$ENV_FILE"; set +a
  : "${WAIT_TIMEOUT:=$WAIT_TIMEOUT_DEFAULT}"
  validate_environment
}

docker_check() {
  command -v docker >/dev/null 2>&1 || die '未找到 Docker CLI'
  command -v openssl >/dev/null 2>&1 || die '未找到 openssl'
  command -v curl >/dev/null 2>&1 || die '未找到 curl'
  command -v ruby >/dev/null 2>&1 || die '未找到 Ruby（静态配置校验需要）'
  docker info >/dev/null 2>&1 || die 'Docker daemon 不可用，请启动 Docker Desktop 或 Docker Engine'
  docker compose version >/dev/null 2>&1 || die '未找到 Docker Compose v2 插件'
}

image_for() {
  case "$1" in
    mysql) printf '%s' "$MYSQL_IMAGE";; redis) printf '%s' "$REDIS_IMAGE";; postgres) printf '%s' "$POSTGRES_IMAGE";;
    mongodb) printf '%s' "$MONGO_IMAGE";; clickhouse) printf '%s' "$CLICKHOUSE_IMAGE";;
    kafka) printf '%s' "$KAFKA_IMAGE";; qdrant) printf '%s' "$QDRANT_IMAGE";;
  esac
}

major_for() {
  local tag=${1##*:}; tag=${tag#v}; printf '%s' "${tag%%.*}"
}

verify_versions() {
  local service image major expected
  for service in "${SELECTED[@]}"; do
    image=$(image_for "$service")
    [[ "$image" != *:latest && "$image" != *'@'* ]] || die "$service 必须使用固定 tag，不允许 latest 或 digest"
    major=$(major_for "$image")
    case "$service" in
      mysql) expected=8;; redis) expected=8;; postgres) expected=18;; mongodb) expected=8;;
      clickhouse) expected=26;; kafka) expected=4;; qdrant) expected=1;;
    esac
    [[ "$major" == "$expected" ]] || die "$service 镜像 $image 跨越了允许的大版本 $expected"
    log "版本策略通过：$service -> $image"
  done
}

validate_static() {
  local required
  for required in "$COMPOSE_FILE" "$ROOT/.env.example" \
    "$ROOT/config/mysql/my.cnf" "$ROOT/config/redis/redis.conf" \
    "$ROOT/config/postgres/postgresql.conf" "$ROOT/config/mongodb/mongod.conf" \
    "$ROOT/config/clickhouse/config.d/local.xml" "$ROOT/config/clickhouse/users.d/local.xml" \
    "$ROOT/config/qdrant/config.yaml" "$ROOT/scripts/redis-entrypoint.sh" \
    "$ROOT/scripts/mongodb-entrypoint.sh" "$ROOT/scripts/health/qdrant.sh" \
    "$ROOT/scripts/bootstrap/mysql.sh" "$ROOT/scripts/bootstrap/redis.sh" \
    "$ROOT/scripts/bootstrap/postgres.sh" "$ROOT/scripts/bootstrap/mongodb.sh" \
    "$ROOT/scripts/bootstrap/clickhouse.sh" "$ROOT/scripts/bootstrap/kafka.sh" \
    "$ROOT/scripts/bootstrap/qdrant.sh"; do
    [[ -f "$required" ]] || die "项目文件缺失：$required"
  done
  [[ -f "$RUNTIME_DIR/mongodb-keyfile" ]] || die '运行时 keyfile 缺失，请先运行 make init'
  compose config --quiet
  local file first key
  for key in TZ BIND_ADDRESS WAIT_TIMEOUT MYSQL_IMAGE REDIS_IMAGE POSTGRES_IMAGE MONGO_IMAGE \
    CLICKHOUSE_IMAGE KAFKA_IMAGE QDRANT_IMAGE APP_USER APP_PASSWORD MYSQL_ROOT_PASSWORD \
    REDIS_ADMIN_PASSWORD POSTGRES_ADMIN_USER POSTGRES_ADMIN_PASSWORD MONGO_ADMIN_USER \
    MONGO_ADMIN_PASSWORD MONGO_REPLICA_SET MONGO_REPLICA_KEY CLICKHOUSE_ADMIN_USER \
    CLICKHOUSE_ADMIN_PASSWORD KAFKA_CLUSTER_ID KAFKA_ADVERTISED_HOST KAFKA_NUM_PARTITIONS \
    BOOTSTRAP_TOPIC_PARTITIONS KAFKA_RETENTION_HOURS KAFKA_RETENTION_BYTES KAFKA_SEGMENT_BYTES KAFKA_HEAP_OPTS \
    QDRANT_API_KEY QDRANT_VECTOR_SIZE QDRANT_DISTANCE MYSQL_MEMORY_LIMIT MYSQL_CPUS \
    REDIS_MAXMEMORY REDIS_MEMORY_LIMIT REDIS_CPUS POSTGRES_MEMORY_LIMIT POSTGRES_CPUS \
    MONGO_MEMORY_LIMIT MONGO_CPUS CLICKHOUSE_MEMORY_LIMIT CLICKHOUSE_CPUS KAFKA_MEMORY_LIMIT \
    KAFKA_CPUS QDRANT_MEMORY_LIMIT QDRANT_CPUS; do
    grep -q "^${key}=" "$ROOT/.env.example" || die ".env.example 缺少变量 $key"
  done
  while IFS= read -r -d '' file; do
    first=$(head -n 1 "$file")
    if [[ "$first" == *bash* ]]; then bash -n "$file"; else sh -n "$file"; fi
  done < <(find "$ROOT/scripts" -type f -name '*.sh' -print0)
  while IFS= read -r -d '' file; do ruby -rpsych -e 'Psych.parse_file(ARGV.fetch(0))' "$file"; done < <(find "$ROOT" -type f \( -name '*.yaml' -o -name '*.yml' \) -print0)
  while IFS= read -r -d '' file; do ruby -rrexml/document -e 'REXML::Document.new(File.read(ARGV.fetch(0)))' "$file"; done < <(find "$ROOT/config" -type f -name '*.xml' -print0)
  log '静态配置和脚本语法通过'
}

bootstrap() {
  local service=$1
  case "$service" in
    qdrant) BIND_ADDRESS="$BIND_ADDRESS" QDRANT_API_KEY="$QDRANT_API_KEY" QDRANT_VECTOR_SIZE="$QDRANT_VECTOR_SIZE" QDRANT_DISTANCE="$QDRANT_DISTANCE" "$ROOT/scripts/bootstrap/qdrant.sh";;
    kafka) compose exec -e "BOOTSTRAP_TOPIC_PARTITIONS=$BOOTSTRAP_TOPIC_PARTITIONS" -T kafka bash -s <"$ROOT/scripts/bootstrap/kafka.sh";;
    mysql|clickhouse) compose exec -T "$service" bash -s <"$ROOT/scripts/bootstrap/$service.sh";;
    *) compose exec -T "$service" sh -s <"$ROOT/scripts/bootstrap/$service.sh";;
  esac
}

health_state() {
  local id=$1
  docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$id" 2>/dev/null
}

check_service() {
  local service=$1 id state result
  id=$(compose ps -q "$service" 2>/dev/null || true)
  [[ -n "$id" ]] || return 1
  state=$(health_state "$id")
  [[ "$state" == healthy ]] || return 1
  case "$service" in
    mysql)
      for db in demo test; do
        result=$(compose exec -T mysql sh -ec 'MYSQL_PWD="$APP_PASSWORD" mysql --batch --skip-column-names -h127.0.0.1 -u"$APP_USER" "$1" -e "SELECT 1"' _ "$db")
        [[ "$result" == 1 ]] || return 1
      done;;
    redis)
      compose exec -T redis sh -ec 'REDISCLI_AUTH="$REDIS_ADMIN_PASSWORD" redis-cli -h 127.0.0.1 ACL GETUSER "$APP_USER" | grep -q on && test "$(REDISCLI_AUTH="$REDIS_ADMIN_PASSWORD" redis-cli -h 127.0.0.1 -n 0 GET local-dev-infra:demo:ready)" = 1 && test "$(REDISCLI_AUTH="$REDIS_ADMIN_PASSWORD" redis-cli -h 127.0.0.1 -n 1 GET local-dev-infra:test:ready)" = 1 && test "$(REDISCLI_AUTH="$APP_PASSWORD" redis-cli -h 127.0.0.1 --user "$APP_USER" -n 0 GET local-dev-infra:demo:ready)" = 1';;
    postgres)
      for db in demo test; do
        result=$(compose exec -T postgres sh -ec 'PGPASSWORD="$APP_PASSWORD" psql -h127.0.0.1 -U"$APP_USER" -d"$1" -Atc "SELECT 1"' _ "$db")
        [[ "$result" == 1 ]] || return 1
      done;;
    mongodb)
      compose exec -T mongodb sh -ec 'mongosh --quiet --host 127.0.0.1 -u "$APP_USER" -p "$APP_PASSWORD" --authenticationDatabase demo demo --eval "if (db.runCommand({ping:1}).ok !== 1) quit(2)" >/dev/null && mongosh --quiet --host 127.0.0.1 -u "$MONGO_INITDB_ROOT_USERNAME" -p "$MONGO_INITDB_ROOT_PASSWORD" --authenticationDatabase admin admin --eval "const h=db.runCommand({hello:1}); if (h.isWritablePrimary !== true || h.setName !== process.env.MONGO_REPLICA_SET) quit(2)" >/dev/null';;
    clickhouse)
      for db in demo test; do
        result=$(compose exec -T clickhouse sh -ec 'clickhouse-client --host 127.0.0.1 --user "$APP_USER" --password "$APP_PASSWORD" --database "$1" --format TSVRaw --query "SELECT 1"' _ "$db")
        [[ "$result" == 1 ]] || return 1
      done;;
    kafka)
      for topic in demo-events test-events; do compose exec -T kafka sh -ec '/opt/kafka/bin/kafka-topics.sh --bootstrap-server 127.0.0.1:19092 --describe --topic "$1" >/dev/null' _ "$topic"; done;;
    qdrant)
      local base
      base=$(qdrant_base)
      curl -fsS -H "api-key: $QDRANT_API_KEY" "$base/readyz" >/dev/null
      for collection in demo test; do curl -fsS -H "api-key: $QDRANT_API_KEY" "$base/collections/$collection" | grep -q '"green"'; done;;
  esac
}

wait_ready() {
  local deadline service state
  for service in "${SELECTED[@]}"; do
    deadline=$((SECONDS + WAIT_TIMEOUT))
    while ! check_service "$service" >/dev/null 2>&1; do
      if (( SECONDS >= deadline )); then
        state=$(compose ps -a --format '{{.State}}' "$service" 2>/dev/null || true)
        die "$service 在 ${WAIT_TIMEOUT}s 内未达到应用级就绪（状态：${state:-unknown}）；请运行 make logs SERVICE=$service"
      fi
      sleep 2
    done
    printf '  %-12s ready\n' "$service"
  done
}

start() {
  docker_check; init_env; load_env; verify_versions; validate_static
  compose up --detach --wait --wait-timeout "$WAIT_TIMEOUT" "${SELECTED[@]}"
  local service
  for service in "${SELECTED[@]}"; do log "bootstrap $service"; bootstrap "$service"; done
  wait_ready
  log "Ready: ${SELECTED[*]}"
  log '凭据保存在 .env；未在输出中打印密码'
}

wait_only() { docker_check; load_env; wait_ready; log '严格就绪检查通过'; }

smoke() { docker_check; load_env; "$ROOT/scripts/test/smoke.sh" "${SELECTED[@]}"; }
persistence() { docker_check; load_env; "$ROOT/scripts/test/persistence.sh" "${SELECTED[@]}"; }

reset_service() {
  local service=$1 confirm=${2:-}
  [[ -n "$service" ]] || die 'reset 需要 SERVICE'
  service_ok "$service" || die "未知服务 $service"
  [[ "$confirm" == 1 ]] || die 'reset 是破坏性操作，请传入 CONFIRM=1'
  docker_check; load_env
  compose rm --stop --force "$service" >/dev/null || true
  # 项目名与 compose.yaml 顶层 name 一致；Compose 会优先采用 -p 和 COMPOSE_PROJECT_NAME。
  local project=${COMPOSE_PROJECT_NAME:-local-dev-infra}
  local volume_list=() volume
  while IFS= read -r volume; do
    [[ -n "$volume" ]] && volume_list+=("$volume")
  done < <(docker volume ls -q \
    --filter "label=com.docker.compose.project=$project" \
    --filter "label=com.docker.compose.volume=${service}_data")
  [[ ${#volume_list[@]} -gt 0 ]] || die "未找到 $service 的数据卷（项目 $project，卷 ${service}_data）；可能已被删除"
  docker volume rm "${volume_list[@]}" >/dev/null
  log "$service 数据卷已删除；重新运行 make up SERVICES=$service 初始化空环境"
}

doctor() {
  docker_check
  [[ -f "$COMPOSE_FILE" && -f "$ROOT/.env.example" ]] || die '项目文件不完整'
  log 'Docker、Compose 和项目文件检查通过'
  for port in 3306 6379 5432 27017 8123 9000 9092 6333 6334; do
    if command -v lsof >/dev/null 2>&1 && lsof -nP -iTCP:"$port" -sTCP:LISTEN >/dev/null 2>&1; then warn "端口 $port 已被占用"; else log "端口 $port 可用"; fi
  done
}

summary() {
  printf '%s\n' '服务地址：'
  local service bind_host=${BIND_ADDRESS:-127.0.0.1}
  for service in "${SELECTED[@]}"; do
    case "$service" in
      mysql) printf '%-10s %s:3306       Compose: mysql:3306\n' MySQL "$bind_host";;
      redis) printf '%-10s %s:6379       Compose: redis:6379\n' Redis "$bind_host";;
      postgres) printf '%-10s %s:5432       Compose: postgres:5432\n' PostgreSQL "$bind_host";;
      mongodb) printf '%-10s %s:27017      Compose: mongodb:27017\n' MongoDB "$bind_host";;
      clickhouse) printf '%-10s %s:8123/9000  Compose: clickhouse:8123/9000\n' ClickHouse "$bind_host";;
      kafka) printf '%-10s %s:9092       Compose: kafka:19092\n' Kafka "$bind_host";;
      qdrant) printf '%-10s %s:6333/6334  Compose: qdrant:6333/6334\n' Qdrant "$bind_host";;
    esac
  done
  printf '%s\n' '对象：每个已启动服务对应的 demo/test 数据库、Redis DB、Kafka Topic 或 Qdrant collection。' '凭据：.env（不会打印密码）。'
}

usage() { sed -n '1,30p' "$0"; }

main() {
  local command=${1:-help}; shift || true
  case "$command" in
    init) init_env; log '.env 和运行时文件已准备好' ;;
    up) select_services "$@"; start; summary ;;
    wait) select_services "$@"; wait_only ;;
    test) select_services "$@"; smoke ;;
    persistence) select_services "$@"; persistence ;;
    verify) select_services "$@"; load_env; verify_versions; validate_static ;;
    doctor) doctor ;;
    pull) select_services "$@"; docker_check; init_env; load_env; verify_versions; compose pull "${SELECTED[@]}" ;;
    ps) docker_check; load_env; compose ps --all ;;
    logs) docker_check; load_env; [[ $# -le 1 ]] || die 'logs 只接受一个服务'; compose logs --follow --tail=200 "$@" ;;
    down) docker_check; load_env; compose down ;;
    reset) reset_service "${1:-}" "${CONFIRM:-${2:-}}" ;;
    help|*) usage ;;
  esac
}

main "$@"

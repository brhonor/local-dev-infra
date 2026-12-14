# 连接示例

默认宿主机绑定地址为 `127.0.0.1`。管理密码和应用密码都从 `.env` 读取，下面只展示变量引用，不会把实际密码写进命令历史。

## 前置说明

- 宿主机没有安装数据库客户端时，用 `docker compose exec` 在容器内执行客户端命令；数据库与 Kafka 镜像都自带客户端工具，Qdrant 直接使用 HTTP/gRPC API。
- 宿主机的 `mysql`、`psql`、`mongosh`、`clickhouse-client`、`redis-cli` 只是可选工具，版本过旧可能无法连接新服务（尤其 MySQL 8.4 的认证插件）。
- 在仓库根目录执行以下命令。先在当前 Shell 加载本地配置：

```bash
set -a
. ./.env
set +a
```

## 连接矩阵

| 服务 | 宿主机地址 | Compose 内地址 | 管理账号 | 应用账号 |
| --- | --- | --- | --- | --- |
| MySQL | `127.0.0.1:3306` | `mysql:3306` | `root` / `MYSQL_ROOT_PASSWORD` | `APP_USER` / `APP_PASSWORD` |
| Redis | `127.0.0.1:6379` | `redis:6379` | `default` / `REDIS_ADMIN_PASSWORD` | `APP_USER` / `APP_PASSWORD`（ACL） |
| PostgreSQL | `127.0.0.1:5432` | `postgres:5432` | `POSTGRES_ADMIN_USER` / `POSTGRES_ADMIN_PASSWORD` | `APP_USER` / `APP_PASSWORD` |
| MongoDB | `127.0.0.1:27017` | `mongodb:27017` | `MONGO_ADMIN_USER` / `MONGO_ADMIN_PASSWORD`（`admin` 库） | `APP_USER` / `APP_PASSWORD`（`demo`/`test` 库） |
| ClickHouse | `127.0.0.1:8123`（HTTP）、`9000`（native） | `clickhouse:8123 / 9000` | `CLICKHOUSE_ADMIN_USER` / `CLICKHOUSE_ADMIN_PASSWORD` | `APP_USER` / `APP_PASSWORD` |
| Kafka | `localhost:9092` | `kafka:19092` | 无（PLAINTEXT） | 无（PLAINTEXT） |
| Qdrant | `127.0.0.1:6333`（REST）、`6334`（gRPC） | `qdrant:6333 / 6334` | API key `QDRANT_API_KEY` | 同 API key |

## SQL 数据库

宿主机已安装客户端时：

```bash
MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -h 127.0.0.1 -P 3306 -u root demo
PGPASSWORD="$POSTGRES_ADMIN_PASSWORD" psql -h 127.0.0.1 -p 5432 -U "$POSTGRES_ADMIN_USER" -d demo
```

没有宿主机客户端时，在容器内执行：

```bash
docker compose exec mysql sh -ec 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -u root demo'
docker compose exec postgres sh -ec 'PGPASSWORD="$POSTGRES_PASSWORD" psql -U "$POSTGRES_USER" -d demo'
```

应用账号使用 `APP_USER`/`APP_PASSWORD` 连接 `demo` 或 `test`。MySQL 8.4 默认使用 `caching_sha2_password` 并禁用 `mysql_native_password`，5.7 时代的客户端或驱动需要升级；升级不可行时见 [故障排查](troubleshooting.md#mysql-认证失败)。

## MongoDB

管理员连接 `admin` 库：

```bash
mongosh "mongodb://$MONGO_ADMIN_USER:$MONGO_ADMIN_PASSWORD@127.0.0.1:27017/admin?authSource=admin&replicaSet=$MONGO_REPLICA_SET&directConnection=true"
```

应用账号连接 `demo` 库：

```bash
mongosh "mongodb://$APP_USER:$APP_PASSWORD@127.0.0.1:27017/demo?authSource=demo&replicaSet=$MONGO_REPLICA_SET&directConnection=true"
```

容器内可用服务名直连：

```bash
docker compose exec mongodb mongosh --host mongodb --username "$MONGO_INITDB_ROOT_USERNAME" \
  --password "$MONGO_INITDB_ROOT_PASSWORD" --authenticationDatabase admin
```

### MongoDB Compass

Compass 运行在宿主机时使用 `127.0.0.1:27017`，不要使用 Compose 网络内部地址 `mongodb:27017`。由于单节点副本集对外公布的成员地址是 `mongodb:27017`，宿主机客户端必须加 `directConnection=true`，避免 Compass 自动发现并连接宿主机无法解析的容器名。

管理员：

```text
mongodb://<MONGO_ADMIN_USER>:<MONGO_ADMIN_PASSWORD>@127.0.0.1:27017/admin?authSource=admin&replicaSet=<MONGO_REPLICA_SET>&directConnection=true
```

应用账号：

```text
mongodb://<APP_USER>:<APP_PASSWORD>@127.0.0.1:27017/demo?authSource=demo&replicaSet=<MONGO_REPLICA_SET>&directConnection=true
```

连接 `test` 库时，把 URI 中的 `demo` 同时替换为 `test`，并把 `authSource=demo` 改为 `authSource=test`。默认值为 `MONGO_ADMIN_USER=root`、`MONGO_REPLICA_SET=devrs`。实际密码从本地 `.env` 读取，不要写入文档、命令历史或提交到 Git。

## Redis

```bash
REDISCLI_AUTH="$APP_PASSWORD" redis-cli -h 127.0.0.1 -p 6379 --user "$APP_USER" ping
REDISCLI_AUTH="$REDIS_ADMIN_PASSWORD" redis-cli -h 127.0.0.1 -p 6379 ping
```

DB 0 对应 `demo`，DB 1 对应 `test`（`-n 0` / `-n 1`）。管理账号是 `default` 用户，对应 `REDIS_ADMIN_PASSWORD`；该密码保存在 `/data/users.acl`，不是通过 `requirepass` 注入。容器内连接：

```bash
docker compose exec redis sh -ec 'REDISCLI_AUTH="$APP_PASSWORD" redis-cli --user "$APP_USER" ping'
```

## ClickHouse

宿主机 native 客户端：

```bash
clickhouse-client --host 127.0.0.1 --port 9000 --user "$CLICKHOUSE_ADMIN_USER" \
  --password "$CLICKHOUSE_ADMIN_PASSWORD" --database demo
```

HTTP 接口（适合没有客户端的场景）：

```bash
curl -sS 'http://127.0.0.1:8123/?database=demo' \
  -H "X-ClickHouse-User: $APP_USER" -H "X-ClickHouse-Key: $APP_PASSWORD" \
  --data-binary 'SELECT 1'
```

容器内执行：

```bash
docker compose exec clickhouse sh -ec 'clickhouse-client --user "$APP_USER" --password "$APP_PASSWORD" --database demo --query "SELECT 1"'
```

## Kafka

- 宿主机客户端：`localhost:9092`；远程主机使用 `${KAFKA_ADVERTISED_HOST}:9092`（该主机名/IP 必须可解析且可访问，并同步调整 `BIND_ADDRESS`）。
- Compose 网络客户端：`kafka:19092`。
- `kafka:19093`：KRaft controller quorum 专用地址，不用于生产者或消费者。
- 默认 Topic：`demo-events`、`test-events`，分区数由 `BOOTSTRAP_TOPIC_PARTITIONS` 控制。
- 本地模式使用 PLAINTEXT，没有 TLS 或 SASL，不要将未认证端口暴露到不可信网络。

客户端只需设置 `bootstrap.servers`，broker 会返回 advertised 地址：

```properties
# 宿主机上的 Java 客户端
bootstrap.servers=localhost:9092
# 同一 Compose 网络内的客户端
# bootstrap.servers=kafka:19092
```

容器内命令行验证：

```bash
docker compose exec kafka /opt/kafka/bin/kafka-topics.sh --bootstrap-server kafka:19092 --list
```

`KAFKA_NUM_PARTITIONS` 是 Broker 对“未显式指定分区数的新 Topic”的默认值；`BOOTSTRAP_TOPIC_PARTITIONS` 只控制默认 Topic 的 bootstrap 创建与校验。项目关闭自动建 Topic，访问不存在的 Topic 不会触发创建。

## Qdrant

```bash
curl -H "api-key: $QDRANT_API_KEY" http://127.0.0.1:6333/collections/demo
curl -H "api-key: $QDRANT_API_KEY" http://127.0.0.1:6333/readyz
```

gRPC 使用 `6334`，同样需要在 metadata 中携带 `api-key`。默认 collection 为 `demo` 和 `test`，向量维度与距离类型来自 `QDRANT_VECTOR_SIZE`、`QDRANT_DISTANCE`；这两项只影响新建 collection，已有 collection 不会被自动迁移。

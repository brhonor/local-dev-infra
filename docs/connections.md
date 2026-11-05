# 连接示例

默认宿主机绑定地址为 `127.0.0.1`。管理密码和应用密码都从 `.env` 读取，下面只展示变量引用，不会把实际密码写进命令历史。

在当前 Shell 中加载本地配置：

```bash
set -a
. ./.env
set +a
```

## SQL 数据库

```bash
MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -h 127.0.0.1 -P 3306 -u root demo
PGPASSWORD="$POSTGRES_ADMIN_PASSWORD" psql -h 127.0.0.1 -p 5432 -U "$POSTGRES_ADMIN_USER" -d demo
mongosh "mongodb://$MONGO_ADMIN_USER:$MONGO_ADMIN_PASSWORD@127.0.0.1:27017/admin?replicaSet=$MONGO_REPLICA_SET"
clickhouse-client --host 127.0.0.1 --port 9000 --user "$CLICKHOUSE_ADMIN_USER" --password "$CLICKHOUSE_ADMIN_PASSWORD" --database demo
```

应用账号使用 `APP_USER`/`APP_PASSWORD`，数据库名为 `demo` 或 `test`。MongoDB 应在连接串中指定目标数据库和 replica set。

## Redis

```bash
REDISCLI_AUTH="$APP_PASSWORD" redis-cli -h 127.0.0.1 -p 6379 --user "$APP_USER" ping
```

Redis DB 0 对应 demo，DB 1 对应 test。管理账号是 default 用户，对应 `REDIS_ADMIN_PASSWORD`。

## Kafka

- 宿主机客户端：`localhost:9092`
- Compose 网络客户端：`kafka:19092`
- 默认 Topic：`demo-events`、`test-events`
- 本地模式使用 PLAINTEXT，没有 TLS 或 SASL。

## Qdrant

```bash
curl -H "api-key: $QDRANT_API_KEY" http://127.0.0.1:6333/collections/demo
```

默认 collection 为 `demo` 和 `test`。collection 的向量维度和距离类型来自 `QDRANT_VECTOR_SIZE`、`QDRANT_DISTANCE`。

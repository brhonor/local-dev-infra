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

## MongoDB Compass

Compass 运行在宿主机上时，使用宿主机映射地址 `127.0.0.1:27017`，不要使用 Compose 网络内部地址 `mongodb:27017`。由于本项目的单节点 replica set 对外公布的成员地址是 `mongodb:27017`，宿主机客户端还需要添加 `directConnection=true`，避免 Compass 自动发现并连接一个宿主机无法解析的 Docker 容器名。

管理员账号连接 `admin` 数据库：

```text
mongodb://<MONGO_ADMIN_USER>:<MONGO_ADMIN_PASSWORD>@127.0.0.1:27017/admin?authSource=admin&replicaSet=<MONGO_REPLICA_SET>&directConnection=true
```

应用账号连接 `demo` 数据库：

```text
mongodb://<APP_USER>:<APP_PASSWORD>@127.0.0.1:27017/demo?authSource=demo&replicaSet=<MONGO_REPLICA_SET>&directConnection=true
```

应用账号连接 `test` 数据库时，将 URI 中的 `demo` 同时替换为 `test`，并将 `authSource=demo` 替换为 `authSource=test`。项目默认值为 `MONGO_ADMIN_USER=root`、`MONGO_REPLICA_SET=devrs`；实际密码从本地 `.env` 读取，不要将密码写入文档、命令历史或提交到 Git。Compass 的 Advanced Connection Options 也可以分别设置 Replica Set Name 为 `devrs`，并开启 Direct Connection。

## Redis

```bash
REDISCLI_AUTH="$APP_PASSWORD" redis-cli -h 127.0.0.1 -p 6379 --user "$APP_USER" ping
```

Redis DB 0 对应 demo，DB 1 对应 test。管理账号是 default 用户，对应 `REDIS_ADMIN_PASSWORD`。

## Kafka

- 宿主机客户端：`localhost:9092`；远程宿主机客户端使用 `.env` 中 `KAFKA_ADVERTISED_HOST:9092`（该主机名/IP 必须可解析且可访问）
- Compose 网络客户端：`kafka:19092`
- `kafka:19093`：KRaft controller quorum 专用地址，不用于生产者或消费者
- 默认 Topic：`demo-events`、`test-events`
- 本地模式使用 PLAINTEXT，没有 TLS 或 SASL；不要将未认证端口暴露到不可信网络
- Kafka 4.4 使用单节点 KRaft combined mode，同一进程同时承担 broker 和 controller

Topic 分区由两类参数控制：`KAFKA_NUM_PARTITIONS` 是 Broker 对未显式指定分区数的新 Topic 的默认值；`BOOTSTRAP_TOPIC_PARTITIONS` 仅控制默认 Topic 的 bootstrap 创建和校验。项目关闭自动建 Topic，客户端访问不存在的 Topic 不会触发自动创建。

## Qdrant

```bash
curl -H "api-key: $QDRANT_API_KEY" http://127.0.0.1:6333/collections/demo
```

默认 collection 为 `demo` 和 `test`。collection 的向量维度和距离类型来自 `QDRANT_VECTOR_SIZE`、`QDRANT_DISTANCE`。

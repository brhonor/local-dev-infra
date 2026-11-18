# 故障排查

## Compose 无法展开

先执行 `make init` 生成 `.env`，再执行 `make verify`。如果提示必填变量为空，检查 `.env` 中是否保留了空白密钥或误删了配置项。

## 容器健康检查失败

```bash
make ps
make logs SERVICE=<服务名>
```

重点检查端口占用、内存限制、镜像启动日志，以及已有 volume 是否由旧密码或旧版本初始化。

## Kafka 容器健康检查或 bootstrap 失败

先检查 Kafka 日志和就绪状态：

```bash
make logs SERVICE=kafka
make wait SERVICES=kafka
```

如果提示 `demo-events` 或 `test-events` 的实际分区数与期望值不一致，说明 `BOOTSTRAP_TOPIC_PARTITIONS` 已变化或现有 Topic 与配置不一致。bootstrap 不会自动扩容、缩减或删除 Topic；请先确认是否需要手动迁移/扩容，或在确认数据可以丢弃后执行：

```bash
make reset SERVICE=kafka CONFIRM=1
make up SERVICES=kafka
```

如果宿主机客户端无法连接，确认客户端使用 `localhost:9092`，远程访问时确认 `KAFKA_ADVERTISED_HOST` 可解析且 `BIND_ADDRESS` 允许绑定；Compose 网络内的客户端应使用 `kafka:19092`，不要使用 controller 地址 `kafka:19093`。本项目使用无认证 PLAINTEXT，排障后不要将端口暴露到不可信网络。

## Redis 应用账号不可用

确认 `redis_data` volume 可写，并重新执行：

```bash
make up SERVICES=redis
make wait SERVICES=redis
```

ACL 文件位于 Redis 数据 volume 的 `/data/users.acl`，重启后应继续存在。

## Qdrant 启动时提示向量配置不匹配

这是保护性检查：现有 collection 的向量维度或距离类型与 `.env` 不一致。选择迁移现有 collection，或确认数据可丢弃后执行：

```bash
make reset SERVICE=qdrant CONFIRM=1
make up SERVICES=qdrant
```

## MongoDB Compass 报 `getaddrinfo ENOTFOUND mongodb`

这是宿主机客户端无法解析 Docker Compose 内部服务名导致的。副本集初始化时使用 `mongodb:27017` 作为成员地址；这个地址只在 Compose 网络内可用，MongoDB Compass 运行在宿主机上时不能直接解析 `mongodb`。

Compass 应使用宿主机映射地址 `127.0.0.1:27017`，并在 URI 中添加 `directConnection=true`，避免 Compass 自动发现副本集成员：

```text
mongodb://<MONGO_ADMIN_USER>:<MONGO_ADMIN_PASSWORD>@127.0.0.1:27017/admin?authSource=admin&replicaSet=<MONGO_REPLICA_SET>&directConnection=true
```

如果使用应用账号连接 `demo`，使用：

```text
mongodb://<APP_USER>:<APP_PASSWORD>@127.0.0.1:27017/demo?authSource=demo&replicaSet=<MONGO_REPLICA_SET>&directConnection=true
```

不要把 URI 的 Host 写成 `mongodb:27017`，也不要把 replica set 成员地址改成 `127.0.0.1`：前者对宿主机不可解析，后者会导致 Compose 网络内的其他服务无法访问 MongoDB。启动和检查服务：

```bash
make up SERVICES=mongodb
make wait SERVICES=mongodb
```

## MongoDB replica set 无法成为 primary

确认 `.runtime/mongodb-keyfile` 存在且权限为 `0400`，并且没有在保留旧 volume 的情况下随意修改 `MONGO_REPLICA_SET`。检查：

```bash
make logs SERVICE=mongodb
make wait SERVICES=mongodb
```

## 端口冲突或意外暴露

`make doctor` 会检查默认端口。默认端口只绑定回环地址；如果修改 `BIND_ADDRESS`，请确认当前网络可信，并理解所有服务仍然没有 TLS。

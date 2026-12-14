# 故障排查

## 命令因缺少依赖失败

`scripts/devctl.sh` 在启动前检查 Docker CLI、daemon、Compose v2、`openssl`、`curl` 和 `ruby`。缺少 ruby 时会提示“静态配置校验需要”，因为 `make verify`/`make up` 用 ruby 解析 YAML 与 XML，Qdrant bootstrap 也用 ruby 解析 JSON。

- 没有 `make`：直接运行 `./scripts/devctl.sh <命令>`。
- 没有 ruby：安装 ruby 后重试；无法安装时只能做静态阅读，不能执行 `make verify`/`make up`。
- Docker daemon 未启动：先启动 Docker Desktop 或 Docker Engine。

## Compose 无法展开

先执行 `make init` 生成 `.env`，再执行 `make verify`。如果提示必填变量为空，检查 `.env` 中是否保留了空白密钥或误删了配置项。`compose.yaml` 使用 `${VAR:?message}` 语法，缺失变量会直接报出变量名。

## 容器健康检查失败

```bash
make ps
make logs SERVICE=<服务名>
```

重点检查端口占用、内存限制、镜像启动日志，以及已有 volume 是否由旧密码或旧版本初始化。容器反复重启且日志只有 `Killed` 时，通常是 `mem_limit` 小于引擎实际占用，见下文“容器被 OOM Kill”。

## 端口冲突或意外暴露

`make doctor` 会检查 3306、6379、5432、27017、8123、9000、9092、6333、6334。默认只绑定回环地址；如果修改 `BIND_ADDRESS`，请确认当前网络可信，并理解所有服务都没有 TLS。

## MySQL 认证失败

常见报错：

- `Authentication plugin 'caching_sha2_password' cannot be loaded`：客户端或驱动过旧，不支持 8.4 默认认证插件。升级客户端/驱动即可。
- `Plugin 'mysql_native_password' is not loaded`：8.4 默认禁用了该插件。仅为本地兼容旧客户端时，可在 `config/mysql/my.cnf` 的 `[mysqld]` 中显式设置 `mysql-native-password=ON`，但这会降低安全性，不建议在共享环境使用。
- 应用账号密码错误：bootstrap 每次 `make up` 都会把账号密码更新为 `.env` 中的当前值；确认已重新执行 `make up SERVICES=mysql`。

管理密码只在空数据卷首次初始化时写入。已有卷上修改 `.env` 不会改变库内密码；确认数据可丢弃时执行 `make reset SERVICE=mysql CONFIRM=1` 后重建。

## Kafka 健康检查或 bootstrap 失败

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

保留 `kafka_data` 卷时，更换 `KAFKA_CLUSTER_ID`、`KAFKA_NODE_ID` 或 quorum 模式会导致元数据不匹配；只能回退配置或重置该卷。

## Redis 应用账号不可用

确认 `redis_data` 卷可写，并重新执行：

```bash
make up SERVICES=redis
make wait SERVICES=redis
```

ACL 文件位于 Redis 数据卷的 `/data/users.acl`。入口脚本每次启动都会重写 default 用户密码，并保留 APP_USER 规则；如果手动删除了该文件，重启容器会重建。注意 `requirepass` 与 `aclfile` 不兼容，密码只能通过 ACL 文件生效，不要期待启动参数里的 `--requirepass` 起作用。

数据看起来“丢失”时，先确认是否触发了 `maxmemory` 淘汰：`REDIS_MAXMEMORY` 默认 384 MiB，`maxmemory-policy` 为 `allkeys-lru`。执行 `INFO memory` 查看 `used_memory` 与 `evicted_keys`；需要保留的数据不要只放 Redis。

## Qdrant 配置未生效

镜像默认 `RUN_MODE=production`，在 `config/config.yaml` 之后还会加载 `config/production.yaml`。自定义文件建议挂载到 `/qdrant/config/production.yaml`；挂到 `config/config.yaml` 时，同名键会被镜像自带的 `production.yaml` 覆盖。

确认挂载路径：

```bash
docker compose config | grep -A3 qdrant
make logs SERVICE=qdrant
```

Qdrant 会在启动时校验配置，未知字段或类型错误会直接退出并打印键名，按提示修正即可。

## 启动时提示向量配置不匹配

这是保护性检查：现有 collection 的向量维度或距离类型与 `.env` 不一致。选择迁移现有 collection，或确认数据可丢弃后执行：

```bash
make reset SERVICE=qdrant CONFIRM=1
make up SERVICES=qdrant
```

## Qdrant 写入被拒绝

- 未配置 `storage.quotas` 时不启用内存/磁盘写入配额；如果自行启用了配额，达到阈值后写入会被拒绝，`latest_error` 与日志会给出原因。
- 检查磁盘空间：数据卷所在分区写满时，Qdrant 会拒绝写入并可能停止接受更新。
- 检查请求体是否超过 `service.max_request_size_mb`（默认 32 MB）。

## MongoDB Compass 报 `getaddrinfo ENOTFOUND mongodb`

宿主机客户端无法解析 Docker Compose 内部服务名。副本集初始化时使用 `mongodb:27017` 作为成员地址，该地址只在 Compose 网络内可用。

Compass 应使用宿主机映射地址 `127.0.0.1:27017`，并在 URI 中添加 `directConnection=true`，避免自动发现副本集成员：

```text
mongodb://<MONGO_ADMIN_USER>:<MONGO_ADMIN_PASSWORD>@127.0.0.1:27017/admin?authSource=admin&replicaSet=<MONGO_REPLICA_SET>&directConnection=true
```

应用账号连接 `demo`：

```text
mongodb://<APP_USER>:<APP_PASSWORD>@127.0.0.1:27017/demo?authSource=demo&replicaSet=<MONGO_REPLICA_SET>&directConnection=true
```

不要把 URI 的 Host 写成 `mongodb:27017`，也不要把副本集成员地址改成 `127.0.0.1`：前者对宿主机不可解析，后者会导致 Compose 网络内的其他服务无法访问 MongoDB。

## MongoDB replica set 无法成为 primary

确认 `.runtime/mongodb-keyfile` 存在且权限为 `0400`，并且没有在保留旧卷的情况下修改 `MONGO_REPLICA_SET` 或 `MONGO_REPLICA_KEY`。检查：

```bash
make logs SERVICE=mongodb
make wait SERVICES=mongodb
```

副本集名称与 keyfile 都写入数据目录元数据；二者不一致时只能回退配置或重置卷。

## PostgreSQL 初始化失败或数据目录异常

PostgreSQL 18 的官方镜像把 `PGDATA` 改为 `/var/lib/postgresql/18/docker`，卷挂载点是 `/var/lib/postgresql`，与 17 及更早版本不同。用旧版本数据卷挂载到 18 会启动失败；需要保留数据时使用官方升级流程，否则 `make reset SERVICE=postgres CONFIRM=1` 后重建。

初始化参数（编码、locale、认证方式、校验和）只在空数据卷首次生效；修改 `POSTGRES_INITDB_ARGS` 不会改变已初始化的集群。

## ClickHouse 查询被内存限制中止

- 单查询上限由 `users.d/local.xml` 的 `max_memory_usage`（512 MiB）控制，超过会报 `Memory limit exceeded`。可以降低单查询数据量、增加 `max_bytes_before_external_group_by`，或在确认容器有余量时调大该值。
- 服务端总上限约为容器的 85%（1280 MiB × 0.85 ≈ 1088 MiB）。并发大查询会叠加占用，必要时限制并发或调大 `CLICKHOUSE_MEMORY_LIMIT`。
- 容器被 OOM Kill 时优先调低 `max_server_memory_usage_to_ram_ratio` 或单查询上限，而不是继续加内存。

## 容器被 OOM Kill

`docker inspect` 显示 `OOMKilled=true`，或日志在启动后突然中断，通常说明引擎缓存超过了 `mem_limit`。处理顺序：

1. 调低对应引擎的缓存参数（MySQL buffer pool、Redis maxmemory、PG shared_buffers、Mongo cacheSizeGB、ClickHouse 内存比例、Kafka heap）。
2. 或调大 `.env` 中的 `*_MEMORY_LIMIT`，并确认宿主机还有余量。
3. 不要只做其中一半：容器上限与引擎缓存必须同步调整。

资源预算总览见 [配置说明](configuration.md#资源预算与容器上限)。

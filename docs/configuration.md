# 配置说明

配置分为三层：`.env` 控制本机绑定、镜像和资源；`compose.yaml` 控制拓扑、卷、健康检查；`config/` 控制服务引擎参数。每个配置文件都包含中文注释。

配置加载顺序是：`make init` 生成 `.env`，Compose 读取 `.env`，容器内的引擎读取 `config/`，最后由 `scripts/devctl.sh` 执行应用账号和 demo/test 对象 bootstrap。`make verify` 只读取并校验现有文件，不会创建或修改 `.env` 和 `.runtime`。

## 凭据生命周期

`make init` 只补齐空白密钥，不覆盖已有非空值。管理密码通常在空数据卷首次初始化时写入；应用密码由每次 bootstrap 更新。保留数据卷时必须同时保存匹配的 `.env` 和 `.runtime`。

Redis 的 default 用户是管理用户，bootstrap 创建 `APP_USER` ACL 用户。Qdrant 只有 API key，Kafka 本地模式没有用户认证。

### 环境变量映射

`.env` 使用带有 `ADMIN` 的名称区分管理凭据，Compose 再映射为各官方镜像识别的变量：

| `.env` 变量 | 容器变量 | 用途 |
| --- | --- | --- |
| `POSTGRES_ADMIN_USER` | `POSTGRES_USER` | PostgreSQL 初始化管理用户 |
| `POSTGRES_ADMIN_PASSWORD` | `POSTGRES_PASSWORD` | PostgreSQL 初始化管理密码 |
| `MONGO_ADMIN_USER` | `MONGO_INITDB_ROOT_USERNAME` | MongoDB root 用户 |
| `MONGO_ADMIN_PASSWORD` | `MONGO_INITDB_ROOT_PASSWORD` | MongoDB root 密码 |
| `CLICKHOUSE_ADMIN_USER` | `CLICKHOUSE_USER` | ClickHouse 管理用户 |
| `CLICKHOUSE_ADMIN_PASSWORD` | `CLICKHOUSE_PASSWORD` | ClickHouse 管理密码 |

`APP_USER`/`APP_PASSWORD` 是五个数据库或 ACL 用户共用的应用账号。应用账号不能复用 `root`、`postgres`、`default` 或其他管理账号。

## 资源调优

调大服务配置中的缓存、连接数、查询内存或 Kafka heap 时，必须同步评估 Compose `mem_limit`。Redis `maxmemory` 应低于容器限制；MongoDB WiredTiger cache 之外还需要连接、聚合和文件系统缓存。

当前基础预算如下，配置文件中的固定值以此为依据：

| 服务 | 容器内存 | 主要引擎预算 |
| --- | ---: | --- |
| MySQL | 768 MiB | InnoDB buffer pool 256 MiB，redo 256 MiB |
| Redis | 512 MiB | `maxmemory` 384 MiB，剩余空间给 AOF/RDB |
| PostgreSQL | 768 MiB | `shared_buffers` 256 MiB，`effective_cache_size` 512 MiB |
| MongoDB | 768 MiB | WiredTiger cache 0.3 GiB，仍需为连接和文件系统缓存留空间 |
| ClickHouse | 1280 MiB | 服务内存比例 85%，单查询上限 512 MiB |
| Kafka | 896 MiB | JVM heap 256–512 MiB |
| Qdrant | 768 MiB | HNSW 索引线程 2，payload 默认落盘 |

如果宿主机资源较小，应同时降低 Compose `mem_limit` 和对应引擎缓存；只降低容器限制可能导致 OOM。

## 结构参数

`KAFKA_TOPIC_PARTITIONS` 只用于创建新 Topic，不能自动缩减已有 Topic。`QDRANT_VECTOR_SIZE` 和 `QDRANT_DISTANCE` 只用于新 collection，已有 collection 不会被自动迁移。修改前应使用 `make reset` 或自行迁移数据。

Qdrant bootstrap 现在会检查已有 `demo`/`test` collection 的向量维度和距离类型；不匹配时会停止并要求迁移或重置。MongoDB replica set 名称只由 `MONGO_REPLICA_SET` 控制。

### 日志位置

- MySQL 慢查询日志：`/var/lib/mysql/slow.log`，随 `mysql_data` volume 持久化。
- Redis、PostgreSQL、MongoDB、ClickHouse、Kafka、Qdrant：写入标准输出，由 Compose `json-file` 日志轮转。
- 查看日志：`make logs SERVICE=mysql`，或替换为其他服务名。

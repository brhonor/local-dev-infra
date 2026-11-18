# 配置说明

配置分为三层：`.env` 控制本机绑定、镜像、资源和可调参数；`compose.yaml` 控制拓扑、卷、健康检查及镜像环境变量映射；`config/` 保存需要挂载的引擎配置。Kafka 使用官方镜像支持的环境变量方式，不单独挂载 `server.properties`。每个配置文件都包含中文注释。

配置加载顺序是：`make init` 生成 `.env`，Compose 读取 `.env`，容器通过挂载文件或镜像环境变量加载引擎配置，最后由 `scripts/devctl.sh` 执行应用账号和 demo/test 对象 bootstrap。`make verify` 只读取并校验现有文件，不会创建或修改 `.env` 和 `.runtime`。

## 凭据生命周期

`make init` 只补齐空白密钥，不覆盖已有非空值。管理密码通常在空数据卷首次初始化时写入；应用密码由每次 bootstrap 更新。保留数据卷时必须同时保存匹配的 `.env` 和 `.runtime`。

Redis 的 default 用户是管理用户，bootstrap 创建 `APP_USER` ACL 用户。Qdrant 只有 API key，Kafka 本地模式没有用户认证。

## Kafka 4.x / KRaft

Kafka 4.4 使用 KRaft，不依赖 ZooKeeper。本项目采用单节点 combined mode：同一个进程同时承担 broker 和 controller，使用静态 controller quorum `1@kafka:19093`；这是适合本地开发的简化配置，不具备生产环境的控制器隔离和故障容错能力。

| Listener | 用途 | 客户端地址 |
| --- | --- | --- |
| `INTERNAL` | Compose 网络内的客户端和 broker 内部通信 | `kafka:19092` |
| `EXTERNAL` | 宿主机客户端 | `${KAFKA_ADVERTISED_HOST}:9092`，默认 `localhost:9092` |
| `CONTROLLER` | KRaft 元数据 quorum | `kafka:19093`，不作为普通客户端地址 |

`KAFKA_ADVERTISED_HOST` 必须是宿主机客户端能够解析和访问的主机名或 IP；远程客户端不能使用 `localhost`。项目关闭 Topic 自动创建，Topic 由 bootstrap 显式创建。普通 Topic 默认复制因子、消费位移 Topic 与事务日志 Topic 的复制因子，以及事务日志最小 ISR 都设为 `1`，只为单节点启动服务，不能提供节点故障后的数据冗余。

静态 quorum 使用 `controller.quorum.voters`；Kafka 4.4 也支持使用 `controller.quorum.bootstrap.servers` 的动态 quorum，但两者不是可直接互换的别名。动态 quorum 还涉及 `kraft.version` 和存储初始化；本项目保留已验证的静态模式，不在已有卷上直接切换。`CLUSTER_ID` 是官方镜像的存储初始化参数，`node.id=1` 对应静态 quorum 成员 `1`；保留数据卷时不要随意更换 Cluster ID、节点 ID 或 quorum 模式。

详见官方 [Kafka 4.4 KRaft 文档](https://kafka.apache.org/44/operations/kraft/)、[Broker 参数参考](https://kafka.apache.org/44/configuration/broker-configs/) 和 [Docker 镜像说明](https://kafka.apache.org/44/getting-started/docker/)。

## 环境变量映射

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

如果宿主机资源较小，应同时降低 Compose `mem_limit` 和对应引擎缓存；只降低容器限制可能导致 OOM。Kafka 的 `KAFKA_HEAP_OPTS` 只控制 JVM heap，不能把全部容器内存分配给 heap：原生内存、页缓存以及在容器内运行的 Kafka CLI 工具都需要余量。

Kafka 日志保留时间默认 `168` 小时，`KAFKA_RETENTION_BYTES=1073741824` 是每个分区的 `1 GiB` 保留阈值，不是单个 Topic 或整个 Kafka 服务的磁盘硬上限。时间或大小任一条件满足时可触发清理；实际按日志 segment 异步删除，活跃 segment 不会立即删除，因此磁盘占用可能暂时超过阈值。`KAFKA_SEGMENT_BYTES=134217728` 表示单个 segment 大小为 `128 MiB`。这些是 Broker 默认值，Topic 级配置可以覆盖；KRaft 元数据和内部 Topic 也会占用磁盘空间。

## 结构参数

- `KAFKA_NUM_PARTITIONS`：Broker 创建未显式指定分区数的新 Topic 时使用的默认值，通过 Compose 传入 Kafka 服务。
- `BOOTSTRAP_TOPIC_PARTITIONS`：只用于创建和校验 `demo-events`、`test-events`，仅在执行 bootstrap 时由 `docker compose exec -e` 注入，不进入 Kafka 服务的长期环境变量。

两者默认均为 `3`，可以独立调整。修改任一参数都不会自动迁移已有 Topic，Kafka 也不支持缩减已有 Topic 的分区。Kafka bootstrap 发现已有 Topic 的实际分区数与 `BOOTSTRAP_TOPIC_PARTITIONS` 不一致时会停止，错误信息会显示 Topic、实际值和期望值；必须由用户明确处理扩容、迁移或重置，不会自动修改已有 Topic 或删除数据。

`QDRANT_VECTOR_SIZE` 和 `QDRANT_DISTANCE` 只用于新 collection，已有 collection 不会被自动迁移。修改前应使用 `make reset` 或自行迁移数据。

Qdrant bootstrap 现在会检查已有 `demo`/`test` collection 的向量维度和距离类型；不匹配时会停止并要求迁移或重置。MongoDB replica set 名称只由 `MONGO_REPLICA_SET` 控制。

### 日志位置

- MySQL 慢查询日志：`/var/lib/mysql/slow.log`，随 `mysql_data` volume 持久化。
- Redis、PostgreSQL、MongoDB、ClickHouse、Kafka、Qdrant：写入标准输出，由 Compose `json-file` 日志轮转。
- 查看日志：`make logs SERVICE=mysql`，或替换为其他服务名。

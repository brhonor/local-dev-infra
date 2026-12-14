# 配置说明

## 配置分层与加载顺序

配置分为三层，职责不重叠：

| 层 | 位置 | 负责内容 | 是否入库 |
| --- | --- | --- | --- |
| 本机参数 | `.env`（由 `.env.example` 生成） | 绑定地址、镜像标签、资源上限、密码、Kafka 可调参数 | 模板入库，`.env` 不入库 |
| 编排 | `compose.yaml` | 服务拓扑、卷、健康检查、环境变量映射 | 是 |
| 引擎 | `config/<引擎>/` | 需要挂载进容器的引擎配置文件 | 是 |

加载顺序：`make init` 生成 `.env` → Compose 读取 `.env` 并展开变量 → 容器通过只读挂载或环境变量加载引擎配置 → `scripts/devctl.sh` 在健康检查通过后执行 bootstrap，创建应用账号与 demo/test 对象。

`make verify` 只读取并校验已有文件（含 `.env` 与 `.runtime/mongodb-keyfile`），不会创建或修改它们；首次使用请先执行 `make init`。

挂载点与加载方式：

| 服务 | 挂载路径 | 加载方式 |
| --- | --- | --- |
| MySQL | `/etc/mysql/conf.d/90-local-dev.cnf` | 镜像的 `/etc/my.cnf` 通过 `!includedir` 追加 |
| Redis | `/usr/local/etc/redis/redis.conf` | `redis-server` 启动参数指定；compose 追加 `--maxmemory` |
| PostgreSQL | `/etc/postgresql/postgresql.conf` | `postgres -c config_file=...` |
| MongoDB | `/etc/mongod.conf` | `mongod --config ...`，`--replSet` 来自环境变量 |
| ClickHouse | `/etc/clickhouse-server/config.d/local.xml`、`users.d/local.xml` | 官方镜像自动合并 `config.d`/`users.d` |
| Kafka | 无配置文件 | 官方镜像把 `KAFKA_*` 环境变量映射为 broker 配置 |
| Qdrant | `/qdrant/config/production.yaml` | 镜像默认 `RUN_MODE=production`，环境变量优先级最高 |

## 凭据生命周期

- `make init` 只补齐空白密钥，不覆盖已有非空值；`.env` 权限为 `0600`。
- 管理密码通常在空数据卷首次初始化时写入：MySQL root、PostgreSQL 超级用户、MongoDB root、ClickHouse 管理用户、Redis default 用户。
- 应用密码由每次 bootstrap 更新，因此可轮换；轮换后重新 `make up` 即可。
- 保留数据卷时必须同时保留匹配的 `.env` 与 `.runtime/mongodb-keyfile`。丢失 keyfile 会导致 MongoDB 副本集无法重新握手。
- Qdrant 只有 API key；Kafka 本地模式没有认证。

## 环境变量映射

`.env` 用 `ADMIN` 后缀区分管理凭据，Compose 再映射为镜像识别的变量：

| `.env` 变量 | 容器变量 | 用途 |
| --- | --- | --- |
| `POSTGRES_ADMIN_USER` / `POSTGRES_ADMIN_PASSWORD` | `POSTGRES_USER` / `POSTGRES_PASSWORD` | PostgreSQL 初始化管理用户 |
| `MONGO_ADMIN_USER` / `MONGO_ADMIN_PASSWORD` | `MONGO_INITDB_ROOT_USERNAME` / `MONGO_INITDB_ROOT_PASSWORD` | MongoDB root 用户 |
| `CLICKHOUSE_ADMIN_USER` / `CLICKHOUSE_ADMIN_PASSWORD` | `CLICKHOUSE_USER` / `CLICKHOUSE_PASSWORD` | ClickHouse 管理用户 |
| `MYSQL_ROOT_PASSWORD` | 同名 | MySQL root 密码 |
| `REDIS_ADMIN_PASSWORD` | 同名 | Redis default 用户密码（写入 ACL 文件） |
| `APP_USER` / `APP_PASSWORD` | 同名 | 五个数据库/ACL 共用的应用账号 |

`APP_USER` 必须是合法标识符（字母或下划线开头，只含字母、数字、下划线），不能复用 `root`、`postgres`、`default` 或配置中的管理用户名；`REDIS_ADMIN_PASSWORD` 不能包含空白字符，因为 ACL 文件按单个 token 解析。除 Kafka 与 Qdrant 外，`APP_*` 不被镜像直接消费，只供 bootstrap 通过 `compose exec` 使用。

## 资源预算与容器上限

| 服务 | 容器内存（默认） | 引擎侧主要预算 | 说明 |
| --- | ---: | --- | --- |
| MySQL | 768 MiB | buffer pool 256 MiB（内存）；redo 256 MiB（磁盘） | 其余为连接、排序、临时表、系统开销 |
| Redis | 512 MiB | `maxmemory` 384 MiB | 差额给 AOF 重写缓冲、RDB fork 与内存碎片 |
| PostgreSQL | 768 MiB | `shared_buffers` 256 MiB | `effective_cache_size` 只是优化器估算，不分配内存 |
| MongoDB | 768 MiB | WiredTiger cache 0.3 GiB | 其余给连接、聚合与文件系统页缓存 |
| ClickHouse | 1280 MiB | 服务上限 ≈1088 MiB（0.85），单查询 512 MiB | 后台 merge 与进程本身需要余量 |
| Kafka | 896 MiB | JVM heap 256–512 MiB | 原生内存、页缓存、容器内 CLI 都需要余量 |
| Qdrant | 768 MiB | 无固定缓存，按 memory 分级 | 向量与索引可放页缓存或常驻内存 |

合计 5760 MiB。调整时遵循两条规则：

1. 只调大引擎缓存而不调大 `mem_limit`，容器会被 OOM Kill；
2. 只调小 `mem_limit` 而不调小缓存，同样会 OOM，且可能表现为引擎启动失败而非明确报错。

## MySQL 8.4

配置位于 [`config/mysql/my.cnf`](../config/mysql/my.cnf)，容器上限 `MYSQL_MEMORY_LIMIT=768m`。

| 参数 | 值 | 作用与取值影响 |
| --- | --- | --- |
| `character-set-server` / `collation-server` | `utf8mb4` / `utf8mb4_0900_ai_ci` | 完整的 4 字节字符集与 8.4 默认排序规则；bootstrap 建库沿用 |
| `authentication-policy` | `caching_sha2_password` | 8.4 默认认证插件；`mysql_native_password` 在 8.4 默认被禁用 |
| `skip-name-resolve` | `ON` | 跳过反向 DNS，降低连接延迟；账号 Host 必须写 IP 或 `%` |
| `max-connections` | `100` | 并发连接上限；每连接线程另有内存开销 |
| `innodb-flush-log-at-trx-commit` | `1` | 每次提交刷写并同步 redo，崩溃恢复窗口最小，写吞吐下降 |
| `sync-binlog` | `1` | 每次提交同步 binlog，避免复制/CDC 丢事件 |
| `innodb-file-per-table` | `ON` | 8.0 起默认值；每表独立表空间，便于回收空间 |
| `innodb-buffer-pool-size` | `256M` | 主要内存开销，约为容器的 1/3 |
| `innodb-redo-log-capacity` | `256M` | **磁盘**上的 redo 总容量，不是内存；调大减少 checkpoint 频率、延长恢复 |
| `slow-query-log` / `long-query-time` | `ON` / `1` | 记录超过 1 秒的语句 |
| `log-output` / `slow-query-log-file` | `FILE` / `/var/lib/mysql/slow.log` | 慢日志写入数据卷，`make reset` 时一并删除 |
| `log-error-verbosity` | `2` | 1=仅错误，2=错误+警告，3=再加备注；2 能暴露弃用警告 |

## Redis 8.8

配置位于 [`config/redis/redis.conf`](../config/redis/redis.conf)；`maxmemory` 由 Compose 用 `.env` 的 `REDIS_MAXMEMORY` 注入。

| 参数 | 值 | 作用与取值影响 |
| --- | --- | --- |
| `bind` | `0.0.0.0` | 容器内监听全部网卡；实际暴露范围由 `BIND_ADDRESS` 端口映射决定 |
| `protected-mode` | `yes` | 仅在“无密码且非回环监听”时生效；本项目有 ACL 密码，因此不是安全边界 |
| `aclfile` | `/data/users.acl` | 应用用户与 default 用户密码都持久化在这里；Redis 官方说明启用 `aclfile` 后 `requirepass` 会被忽略 |
| `appendonly` / `appendfsync` | `yes` / `everysec` | AOF 每秒刷盘，最多丢失约 1 秒写入 |
| `no-appendfsync-on-rewrite` | `no` | 重写期间不推迟 fsync，避免写延迟尖刺 |
| `auto-aof-rewrite-*` | `100` / `64mb` | AOF 增长 100% 且超过 64 MiB 时重写 |
| `save` | `900 1` / `300 10` / `60 10000` | RDB 快照触发条件，与 AOF 并存 |
| `rdbcompression` / `rdbchecksum` | `yes` / `yes` | 压缩并校验快照，略微增加 CPU 开销 |
| `maxmemory`（环境变量） | `384mb` | 数据可用内存，必须明显低于容器上限 |
| `maxmemory-policy` | `allkeys-lru` | 达到上限后淘汰任意 key；需要“写满即报错”时改 `noeviction` |
| `slowlog-*` / `latency-monitor-threshold` | `10ms` / `256` / `100ms` | 慢命令与延迟事件记录 |
| `loglevel` / `logfile` | `notice` / `""` | 输出到 stdout，由 Docker 收集与轮转 |
| `dir` | `/data` | AOF、RDB、ACL 文件所在的数据卷 |

## PostgreSQL 18

配置位于 [`config/postgres/postgresql.conf`](../config/postgres/postgresql.conf)；`PGDATA` 为 `/var/lib/postgresql/18/docker`，卷挂载在 `/var/lib/postgresql`（18 起的变化）。

| 参数 | 值 | 作用与取值影响 |
| --- | --- | --- |
| `listen_addresses` | `*` | 容器内监听全部网卡，暴露范围由端口映射决定 |
| `max_connections` | `100` | 每连接是独立进程，另有排序/哈希内存 |
| `password_encryption` | `scram-sha-256` | 与 `--auth-host=scram-sha-256` 一致，新建/改密均使用 SCRAM |
| `shared_buffers` | `256MB` | 共享缓冲池，容器内固定内存大头 |
| `effective_cache_size` | `512MB` | 仅用于优化器估算，不分配内存；过小会让优化器偏向全表扫描 |
| `work_mem` | `4MB` | 每个查询节点的上限，按并发连接重复分配 |
| `maintenance_work_mem` | `64MB` | VACUUM、CREATE INDEX 等维护操作上限 |
| `wal_compression` | `on` | 压缩 WAL，减少写入量、增加少量 CPU |
| `checkpoint_completion_target` | `0.9` | 检查点在目标间隔的 90% 内摊平，避免 I/O 毛刺 |
| `random_page_cost` | `1.1` | 本地 SSD 随机读接近顺序读，让优化器更愿意走索引 |
| `logging_collector` / `log_destination` | `off` / `stderr` | 日志走 stderr，由 Compose 轮转 |
| `log_min_duration_statement` | `1000` | 只记录超过 1 秒的语句；排障时临时改 `0` |
| `io_method`（18 新增，未显式设置） | `worker` | 异步 I/O 方式；`io_uring` 需内核与构建支持，容器内保持默认 |

初始化参数在 compose 中通过 `POSTGRES_INITDB_ARGS` 传入，只在空数据卷首次初始化时生效：`--data-checksums`（18 已默认开启，显式写出便于理解）、UTF8 编码、`C.UTF-8` locale、主机连接强制 SCRAM、本地 socket 信任。

## MongoDB 8.3

配置位于 [`config/mongodb/mongod.conf`](../config/mongodb/mongod.conf)，以单节点副本集方式启动。

| 参数 | 值 | 作用与取值影响 |
| --- | --- | --- |
| `storage.dbPath` | `/data/db` | 数据卷挂载点 |
| `storage.wiredTiger.engineConfig.cacheSizeGB` | `0.3` | WiredTiger 缓存上限；官方建议 `(内存-1GiB)/2` 且不低于 0.25，768 MiB 容器取最低档 |
| `collectionConfig.blockCompressor` | `snappy` | 压缩率高、CPU 开销低；写多可换 `zstd` |
| `indexConfig.prefixCompression` | `true` | 缩小索引体积，8.x 默认开启 |
| `net.bindIpAll` / `port` | `true` / `27017` | 容器内监听全部网卡 |
| `security.authorization` | `enabled` | 启用鉴权；副本集模式必须同时配置 keyFile |
| `security.keyFile` | `/data/db/.keyfile` | 由入口脚本从 `.runtime/mongodb-keyfile` 复制并设为 `0400` |
| `operationProfiling.mode` / `slowOpThresholdMs` | `slowOp` / `100` | 只记录超过 100 ms 的操作，避免全量 profile 写满磁盘 |

## ClickHouse 26.9

服务端配置位于 [`config/clickhouse/config.d/local.xml`](../config/clickhouse/config.d/local.xml)，用户与查询限制位于 [`users.d/local.xml`](../config/clickhouse/users.d/local.xml)，容器上限 1280 MiB。

| 参数 | 值 | 作用与取值影响 |
| --- | --- | --- |
| `max_server_memory_usage_to_ram_ratio` | `0.85` | 服务端上限 = 容器可用内存 × 0.85 ≈ 1088 MiB；在 cgroup 内按容器限制计算 |
| `backups.allowed_path` | `/var/lib/clickhouse/backups/` | 允许 BACKUP/RESTORE 的本地目录，位于数据卷内 |
| `logger.level` / `console` | `information` / `true` | 日志级别与输出到 stdout |
| profile `max_memory_usage` | `512 MiB` | **单条查询**上限；并发查询分别计算，可能叠加超过服务上限 |
| profile `max_execution_time` | `60` | 单条查询最长 60 秒，`0` 为不限制 |
| profile `max_threads` | `4` | 单查询线程上限；容器 CPU 上限 1.5，这是上限而非目标值 |
| profile `use_uncompressed_cache` | `0` | 未压缩缓存默认关闭；短查询密集时可开启，但会增加内存占用 |

## Kafka 4.4 / KRaft

Kafka 不挂载 `server.properties`，全部参数通过 compose 环境变量传入：镜像会把 `KAFKA_*` 映射为 broker 配置，而 `KAFKA_HEAP_OPTS` 等 JVM 选项由启动脚本消费、不写入 `server.properties`。Kafka 4.4 使用 KRaft，不依赖 ZooKeeper。

| Listener | 用途 | 客户端地址 |
| --- | --- | --- |
| `INTERNAL` | Compose 网络内的客户端与 broker 间通信 | `kafka:19092` |
| `EXTERNAL` | 宿主机客户端 | `${KAFKA_ADVERTISED_HOST}:9092`，默认 `localhost:9092` |
| `CONTROLLER` | KRaft 元数据 quorum | `kafka:19093`，不是普通客户端地址 |

本项目采用单节点 combined mode：同一进程同时承担 broker 与 controller，静态 quorum 为 `1@kafka:19093`。普通 Topic 默认复制因子、消费位移 Topic、事务日志 Topic 的复制因子与最小 ISR 都设为 `1`；4.x 新增的 share group 内部状态 Topic 也显式设为 1，否则其默认复制因子 3 在单节点上会创建失败。这些设置只为单节点能启动服务，不提供故障容错。

`KAFKA_ADVERTISED_HOST` 必须是客户端能解析并访问的主机名或 IP；远程客户端不能使用 `localhost`。项目关闭 Topic 自动创建，Topic 由 bootstrap 显式创建并校验分区数。

保留与结构参数：

| 参数 | 默认 | 作用与影响 |
| --- | ---: | --- |
| `KAFKA_LOG_RETENTION_HOURS` | `168` | 保留 168 小时 |
| `KAFKA_LOG_RETENTION_BYTES` | `1073741824` | **每个分区** 1 GiB 保留阈值，不是 Topic 或服务总磁盘上限 |
| `KAFKA_LOG_SEGMENT_BYTES` | `134217728` | 单个 segment 128 MiB，决定清理与滚动粒度 |
| `KAFKA_NUM_PARTITIONS` | `3` | Broker 对未显式指定分区数的新 Topic 的默认值 |
| `BOOTSTRAP_TOPIC_PARTITIONS` | `3` | 只控制 `demo-events`/`test-events` 的创建与校验，通过 `compose exec -e` 注入 |

时间或大小任一条件满足即可触发清理，实际按 segment 异步删除，活跃 segment 不会立即释放，因此磁盘占用可能短暂超过阈值；KRaft 元数据与内部 Topic 也占用磁盘。

静态 quorum 使用 `controller.quorum.voters`；4.x 也支持 `controller.quorum.bootstrap.servers` 动态 quorum，但两者不是可互换的别名，动态 quorum 还涉及 `kraft.version` 与存储初始化。本项目保留已验证的静态模式，不在已有卷上直接切换。`CLUSTER_ID` 是存储初始化参数，`node.id=1` 对应静态 quorum 成员 `1`；保留数据卷时不要更换 Cluster ID、节点 ID 或 quorum 模式。

详见官方 [Kafka 4.4 KRaft 文档](https://kafka.apache.org/44/operations/kraft/)、[Broker 参数参考](https://kafka.apache.org/44/configuration/broker-configs/) 和 [Docker 镜像说明](https://kafka.apache.org/44/getting-started/docker/)。

## Qdrant v1.20

配置位于 [`config/qdrant/config.yaml`](../config/qdrant/config.yaml)，挂载为 `/qdrant/config/production.yaml`。镜像默认 `RUN_MODE=production`，加载顺序为：内置默认 < `config/config.yaml` < `config/production.yaml` < `config/local.yaml` < `--config-path` < 环境变量。

| 参数 | 值 | 作用与取值影响 |
| --- | --- | --- |
| `log_level` | `INFO` | 日志级别；`DEBUG` 会显著增加输出量 |
| `storage.storage_path` | `/qdrant/storage` | 数据卷挂载点 |
| `storage.snapshots_path` | `/qdrant/storage/snapshots` | 快照放进数据卷，容器重建不丢失 |
| `storage.payload.memory` | `cold` | payload 按需从磁盘读取；等价于旧 `on_disk_payload: true`。`cached` 预热页缓存，`pinned` 常驻内存 |
| `storage.wal.wal_capacity_mb` | `32` | 单个 WAL segment 大小 |
| `storage.optimizers.default_segment_number` | `2` | 优化器目标 segment 数，建议取搜索线程数的因数 |
| `storage.optimizers.indexing_threshold` | `10000` | 段内向量超过约 10 MB 后建索引；`0` 禁用索引。1.15 起去掉 `_kb` 后缀，旧名仍兼容 |
| `storage.optimizers.flush_interval_sec` | `5` | 强制 flush 间隔 |
| `storage.hnsw_index.m` / `ef_construct` | `16` / `100` | 图边数与构建候选数；越大召回越高、内存与构建时间越大 |
| `storage.hnsw_index.full_scan_threshold` | `10000` | 低于该大小时优先全量扫描 |
| `storage.hnsw_index.max_indexing_threads` | `2` | 后台建索引线程上限 |
| `storage.hnsw_index.memory` | `cached` | HNSW 图预热页缓存；等价于旧 `on_disk: false`。`pinned` 常驻内存，`cold` 按需读取 |
| `service.*` | `6333`/`6334`/CORS/无 TLS | REST 与 gRPC 端口、CORS、TLS 与请求体上限 |
| `cluster.enabled` | `false` | 单节点，不启用分布式 |
| `telemetry_disabled` | `true` | 关闭匿名统计上报 |

早期版本用 `memmap_threshold(_kb)` 控制段何时转 memmap，该参数自 1.15 起废弃；1.20 由 `memory` 分级（payload、HNSW、向量）决定存放层级，因此本项目不再设置。`storage.quotas` 未配置，即不启用内存/磁盘写入配额；如需按节点资源拒绝写入，可在该段显式启用并设置百分比阈值。

`QDRANT_VECTOR_SIZE`、`QDRANT_DISTANCE` 只用于新建 collection。Qdrant bootstrap 会校验已有 `demo`/`test` collection 的向量维度、距离类型和 `green` 状态；不匹配时停止并提示迁移或 `make reset`。

## 日志位置

- MySQL 慢查询日志：`/var/lib/mysql/slow.log`，随 `mysql_data` 卷持久化。
- MySQL、Redis、PostgreSQL、MongoDB、ClickHouse、Kafka、Qdrant 的运行日志：标准输出/错误，由 Compose `json-file` 驱动（`max-size: 10m`、`max-file: 3`）轮转。
- 查看日志：`make logs SERVICE=mysql`，或替换为其他服务名。

## 修改配置后如何生效

| 修改内容 | 生效方式 |
| --- | --- |
| `config/` 下的引擎配置文件 | `docker compose restart <服务>`（进程重启后重新读取），或 `make down && make up` |
| `.env` 中的环境变量、镜像标签、`mem_limit` | `make up`（Compose 检测到配置变化会重建容器） |
| `compose.yaml` 中的拓扑、挂载、健康检查 | `make up` |
| 密码、`MONGO_REPLICA_SET`、`KAFKA_CLUSTER_ID`、Qdrant 向量参数 | 需评估是否与已有数据卷兼容；必要时 `make reset SERVICE=... CONFIRM=1` 后重建 |

`make up` 不会因为“挂载文件内容变化”而重启容器，因此只改 `config/` 时请显式重启对应服务。

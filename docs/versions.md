# 版本与升级策略

## 固定版本

| 服务 | 镜像 | 主版本约束 | 标签粒度 | 配置文件 | 版本相关要点 |
| --- | --- | --- | --- | --- | --- |
| MySQL | `mysql:8.4.13` | 8 | 补丁级 | `config/mysql/my.cnf` | 8.4 默认禁用 `mysql_native_password`；`default-authentication-plugin` 已被 `authentication_policy` 取代 |
| Redis | `redis:8.8.4` | 8 | 补丁级 | `config/redis/redis.conf` | ACL 优先；启用 `aclfile` 时 `requirepass` 被忽略 |
| PostgreSQL | `postgres:18.6` | 18 | 补丁级 | `config/postgres/postgresql.conf` | 18 默认启用数据页校验和；`PGDATA` 改为 `/var/lib/postgresql/18/docker`；新增 `io_method` |
| MongoDB | `mongo:8.3.13` | 8 | 补丁级 | `config/mongodb/mongod.conf` | 单节点副本集 + keyFile；WiredTiger 缓存与 FCV 相关 |
| ClickHouse | `clickhouse/clickhouse-server:26.9` | 26 | 次版本级 | `config/clickhouse/*.xml` | 服务端内存比例按 cgroup 计算；`use_uncompressed_cache` 默认 0 |
| Kafka | `apache/kafka:4.4.0` | 4 | 补丁级 | compose 环境变量 | 4.x 仅支持 KRaft；新增 share group 内部 Topic |
| Qdrant | `qdrant/qdrant:v1.20` | 1 | 次版本级 | `config/qdrant/config.yaml` | 1.19+ 用 `memory` 分级取代 `on_disk`；配置键去掉 `_kb` 后缀；只读 `production.yaml` |

ClickHouse 与 Qdrant 使用“年.月 / 次版本”标签，会在补丁间浮动；需要完全可复现时改为具体补丁号。其余服务已固定到补丁级。所有镜像标签都集中在 `.env.example`（复制为 `.env`）。

## 版本校验机制

`scripts/devctl.sh verify_versions` 对选中的每个服务执行两项检查：

1. 镜像标签不能是 `latest`，也不能包含 `@digest`；
2. 从标签中取出主版本（去掉可选的 `v` 前缀），必须等于允许值：MySQL 8、Redis 8、PostgreSQL 18、MongoDB 8、ClickHouse 26、Kafka 4、Qdrant 1。

因此允许在同一主版本内升级补丁或次版本，但跨主版本必须在 `scripts/devctl.sh` 中显式修改期望值。`make verify` 与 `make up` 都会执行该检查。

## 各引擎版本要点

### MySQL 8.4

- `mysql_native_password` 默认禁用，新账号使用 `caching_sha2_password`；旧客户端需要升级。
- `default_authentication_plugin` 已移除，使用 `authentication_policy`。
- `innodb_redo_log_capacity` 控制的是磁盘上的 redo 总容量（默认 100 MiB），不是内存。
- 8.4 同时调整了若干 InnoDB 默认值；本项目只在需要时显式声明关键项，其余依赖官方默认，升级前请对照 8.4 release notes。

### Redis 8.x

- 认证以 ACL 为核心；`requirepass` 只是 default 用户的兼容层，且在配置 `aclfile` 时被忽略。
- 本项目的管理员密码写入 `/data/users.acl`，应用用户也由 bootstrap 写入该文件。
- Redis 8 的配置指令向后兼容性较好，但新增模块/命令可能改变默认行为；升级前查看 release notes。

### PostgreSQL 18

- `initdb` 默认启用数据页校验和；新选项 `--no-data-checksums` 可关闭。本项目保留显式的 `--data-checksums`，用于说明该行为。
- 官方镜像的 `PGDATA` 与 `VOLUME` 已改为版本化路径（`/var/lib/postgresql/18/docker`、`/var/lib/postgresql`），不能直接挂载 17 及更早版本的数据目录。
- 18 新增异步 I/O 参数 `io_method`（`worker` 默认、`io_uring`、`sync`）；容器内保持默认，除非确认内核与构建支持 io_uring。
- 用 `pg_upgrade` 从无校验和集群升级时，需要选择匹配的校验和设置，不能混用。

### MongoDB 8.x

- 本项目固定使用单节点副本集 + keyFile；副本集名称与 keyfile 都写入数据目录元数据，不能对已有卷随意修改。
- `cacheSizeGB` 应按容器内存设置；8.x 的 WiredTiger 默认压缩与索引前缀压缩保持开启。
- 跨 8.x 次版本升级前确认 FCV（Feature Compatibility Version）与驱动兼容性；降级不保证可行。

### ClickHouse 26.9

- `max_server_memory_usage_to_ram_ratio` 在 cgroup 内按容器可用内存计算，并会在运行时随可用内存动态调整上限；调低它可给系统进程留出余量。
- `use_uncompressed_cache` 仍存在但默认 0；只有短查询密集且内存充足时才建议开启。
- `max_memory_usage` 是单查询限制，不是服务总量；并发查询需要自行约束。
- ClickHouse 每年多个主版本，配置项增删较快；升级前用 `make verify` 检查 XML 结构，再查看启动日志中的未知/弃用参数警告。

### Kafka 4.4

- 4.x 只支持 KRaft，ZooKeeper 已移除；本项目使用单节点 combined mode 与静态 quorum。
- 4.x 引入 share group（KIP-932），其内部状态 Topic 默认复制因子为 3；单节点必须像本项目一样显式设为 1，否则首次使用 share group 时内部 Topic 创建失败。
- 静态 quorum（`controller.quorum.voters`）与动态 quorum（`controller.quorum.bootstrap.servers`）不是别名关系；动态模式还涉及 `kraft.version` 与存储初始化，不能在已有卷上直接切换。
- Kafka 要求 Broker 版本不低于格式化存储目录的 `kafka-storage` 工具版本，指定旧 `--release-version` 也不改变这一要求，详见官方 [4.4 升级说明](https://kafka.apache.org/44/getting-started/upgrade/)。同一主版本内也不保证可以回退。

### Qdrant v1.20

- 1.19 引入 `memory` 分级（`cold` / `cached` / `pinned`）取代 `on_disk`、`on_disk_payload` 布尔开关；旧字段仍兼容但已废弃。本项目已改用新写法。
- 配置键逐步去掉 `_kb` 后缀（`indexing_threshold`、`full_scan_threshold`），旧名作为 alias 兼容；`memmap_threshold` 自 1.15 起废弃，由 memory 分级决定存放层级。
- 镜像默认 `RUN_MODE=production`，会在 `config/config.yaml` 之后加载 `config/production.yaml`；自定义配置挂到后者才能稳定压过镜像内置值。
- Qdrant 会在启动时校验配置，字段名或类型错误会直接退出并打印具体键名。

## 升级流程

1. 记录当前 `.env`、镜像标签、卷名称与 `.runtime/mongodb-keyfile`。
2. 对需要升级的服务导出或快照数据；数据库类服务不要在无备份的情况下跨版本升级。
3. 只修改一个服务的镜像标签，执行 `make verify` 确认主版本未被误改。
4. 执行 `make up SERVICES=<服务名>`、`make test` 与 `make persistence`。
5. 检查应用日志、弃用警告与数据兼容性后，再升级下一个服务。

## 回退与可复现性

- 数据库升级通常不可逆：新版本可能已改写数据文件或元数据。回退前必须确认官方文档支持，或恢复升级前的数据快照。
- Kafka、MongoDB、PostgreSQL 的存储格式与元数据尤其敏感，不能靠“改回旧标签”完成回退。
- 当前策略优先保证学习环境的可读性，因此使用固定 tag。若需要供应链级可复现性，可进一步同时锁定 tag 与 digest；`make verify` 目前会拒绝 digest，改动前需同步调整校验逻辑。

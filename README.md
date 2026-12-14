# local-dev-infra

面向本地开发、集成测试和学习的七服务 Docker Compose 环境：MySQL、Redis、PostgreSQL、MongoDB、ClickHouse、Kafka 和 Qdrant。

仓库只包含基础设施：七个长期运行的服务、只读挂载的引擎配置，以及由宿主机执行的幂等 bootstrap。不含业务应用代码、SDK、CI/CD 或生产部署编排，也不会创建 `*-init` 一次性容器。

## 环境要求

| 依赖 | 用途 | 是否必需 |
| --- | --- | --- |
| Docker Engine / Docker Desktop（daemon 运行中） | 运行全部容器 | 必需 |
| Docker Compose v2 插件 | `docker compose` 子命令 | 必需 |
| bash、openssl | 控制脚本、生成密钥 | 必需 |
| curl | Qdrant 就绪检查与 bootstrap | 必需 |
| ruby | 静态校验 YAML/XML、解析 Qdrant JSON | 必需 |
| make | 命令包装（可直接运行 `./scripts/devctl.sh`） | 可选 |
| lsof | `make doctor` 检查端口占用 | 可选 |

容器内存上限合计 **5760 MiB（约 5.6 GiB）**，建议给 Docker 至少 6–7 GiB 可用内存。

## 快速开始

```bash
make doctor
make init
make up
```

- `make init` 从 `.env.example` 生成 `.env`，补齐空白密钥，权限设为 `0600`，并生成 `.runtime/mongodb-keyfile`。
- `make up` 启动服务、等待 Docker healthcheck、执行 bootstrap、再做应用级就绪检查，最后输出连接摘要。
- 密码只保存在 `.env` 中，任何命令都不会打印明文。

只启动部分服务：

```bash
make up SERVICES="mysql redis"
make up SERVICES=mysql
```

## 服务与版本

| 服务 | 固定镜像 | 大版本约束 | 宿主机端口 | Compose 地址 | 配置文件 | demo/test 对象 |
| --- | --- | --- | ---: | --- | --- | --- |
| MySQL | `mysql:8.4.13` | 8 | 3306 | `mysql:3306` | `config/mysql/my.cnf` | 数据库 `demo`、`test` |
| Redis | `redis:8.8.4` | 8 | 6379 | `redis:6379` | `config/redis/redis.conf` | 逻辑 DB 0、1 |
| PostgreSQL | `postgres:18.6` | 18 | 5432 | `postgres:5432` | `config/postgres/postgresql.conf` | 数据库 `demo`、`test` |
| MongoDB | `mongo:8.3.13` | 8 | 27017 | `mongodb:27017` | `config/mongodb/mongod.conf` | 数据库 `demo`、`test`，单节点副本集 |
| ClickHouse | `clickhouse/clickhouse-server:26.9` | 26 | 8123 / 9000 | `clickhouse:8123 / 9000` | `config/clickhouse/*.xml` | 数据库 `demo`、`test` |
| Kafka | `apache/kafka:4.4.0` | 4 | 9092 | `kafka:19092` | compose 环境变量（不挂载 `server.properties`） | Topic `demo-events`、`test-events` |
| Qdrant | `qdrant/qdrant:v1.20` | 1 | 6333 / 6334 | `qdrant:6333 / 6334` | `config/qdrant/config.yaml` | collection `demo`、`test` |

所有端口默认只绑定 `127.0.0.1`。Kafka 宿主机客户端使用 `localhost:9092`，Compose 网络客户端使用 `kafka:19092`，`kafka:19093` 只用于 KRaft controller quorum。Kafka 4.4 采用单节点 KRaft combined mode 与本地 PLAINTEXT，只适合开发与集成测试。

版本策略、版本相关参数变化和升级步骤见 [版本与升级](docs/versions.md)。

## 目录结构

```text
compose.yaml              七个服务的拓扑、资源上限、健康检查与配置挂载
.env.example              唯一受版本管理的配置模板（make init 生成 .env）
config/                   按引擎划分的配置文件，全部只读挂载
  mysql/ redis/ postgres/ mongodb/ clickhouse/ qdrant/
scripts/
  devctl.sh               唯一控制入口：init/up/wait/test/persistence/verify/…
  bootstrap/              各服务的幂等初始化脚本
  health/                 Qdrant 就绪检查
  test/                   smoke 与持久化测试
docs/                     架构、配置、连接、操作、排障、版本六份文档
```

## 常用命令

| 命令 | 作用 | 是否破坏数据 |
| --- | --- | --- |
| `make doctor` | 检查 Docker、依赖、项目文件与默认端口占用 | 否 |
| `make init` | 生成 `.env` 与 `.runtime/mongodb-keyfile` | 否 |
| `make up [SERVICES="…"]` | 启动并 bootstrap 指定服务（默认全部） | 否 |
| `make wait [SERVICES="…"]` | 只检查已有服务的严格就绪状态，不启动、不 bootstrap | 否 |
| `make test [SERVICES="…"]` | 临时 CRUD / 消息 / 向量测试，退出时清理 | 否，除非测试失败残留 |
| `make persistence [SERVICES="…"]` | 重启服务并验证数据仍在 | 否 |
| `make verify [SERVICES="…"]` | 展开 Compose、校验脚本语法、YAML/XML、变量格式与镜像主版本 | 否 |
| `make pull [SERVICES="…"]` | 拉取 `.env` 中配置的镜像 | 否 |
| `make ps` / `make logs SERVICE=mysql` | 查看状态 / 跟踪日志 | 否 |
| `make down` | 停止并删除容器与网络，**保留** named volume | 否 |
| `make reset SERVICE=mysql CONFIRM=1` | 删除指定服务的数据卷 | 是，不可恢复 |

## 账号模型

MySQL、PostgreSQL、MongoDB、ClickHouse 和 Redis ACL 使用 `.env` 中同一套 `APP_USER`/`APP_PASSWORD`，每个服务的管理密码单独生成。Qdrant 使用 API key；Kafka 使用本地 PLAINTEXT，没有传统用户名模型。应用账号不能复用管理账号，`make verify` 会拒绝这类配置。

## 资源预算

| 服务 | 容器内存 | 主要内存项 | 配置文件 |
| --- | ---: | --- | --- |
| MySQL | 768 MiB | InnoDB buffer pool 256 MiB | `my.cnf` |
| Redis | 512 MiB | `maxmemory` 384 MiB，其余给 AOF/RDB 与碎片 | `redis.conf` + compose 参数 |
| PostgreSQL | 768 MiB | `shared_buffers` 256 MiB | `postgresql.conf` |
| MongoDB | 768 MiB | WiredTiger cache 0.3 GiB | `mongod.conf` |
| ClickHouse | 1280 MiB | 服务上限约为容器的 85%（≈1088 MiB），单查询 512 MiB | `config.d` + `users.d` |
| Kafka | 896 MiB | JVM heap 256–512 MiB，其余给原生内存与页缓存 | compose 环境变量 |
| Qdrant | 768 MiB | 无固定缓存，向量按 memory 分级放置 | `config.yaml` |

只调大引擎缓存而不调大 `mem_limit` 会导致容器 OOM；只调小 `mem_limit` 而不调小缓存同样会 OOM。逐项说明见 [配置说明](docs/configuration.md)。

## 持久化边界

数据写入 Compose named volume：MySQL 使用 InnoDB 强提交，Redis 使用 AOF + RDB，PostgreSQL 使用 WAL，MongoDB 使用 WiredTiger，Kafka 保存分区日志与 KRaft 元数据，ClickHouse 与 Qdrant 使用各自的数据目录。Docker 重启、容器重建和 `make down` 都不会删除这些卷；只有 `make reset` 会。

## 文档

- [架构说明](docs/architecture.md)：组件职责、启动状态机、配置注入路径、网络与持久化边界
- [配置说明](docs/configuration.md)：三层配置、每个引擎的参数作用与资源预算
- [连接示例](docs/connections.md)：各引擎连接串、容器内客户端与宿主机客户端差异
- [日常操作](docs/operations.md)：启停、校验、配置生效方式、常见变更
- [故障排查](docs/troubleshooting.md)：按症状定位启动、认证、内存与配置问题
- [版本与升级](docs/versions.md)：固定版本、版本校验机制、各引擎升级注意事项

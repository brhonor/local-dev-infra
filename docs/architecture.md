# 架构说明

## 设计边界

- 仓库只提供本地开发与集成测试所需的基础设施，不含业务应用、SDK、CI/CD 与生产编排。
- 只有七个长期服务，没有 `*-init` 一次性容器；初始化由宿主机 `scripts/devctl.sh` 在健康检查通过后执行，避免一次性容器产生匿名卷和额外生命周期。
- 所有引擎配置以只读方式挂载，凭据只存在于本机 `.env`，不写入镜像或配置文件。
- 默认只绑定回环地址，所有服务均未启用 TLS（Qdrant 仅 API key，Kafka 为 PLAINTEXT），不适用于公网部署。

## 运行拓扑

```mermaid
flowchart LR
  Host[宿主机 CLI / 应用] --> Controller[devctl.sh]
  Controller --> Compose[docker compose]
  Compose --> Services[七个长期服务]
  Services --> Volumes[七个 named volume]
  Controller --> Bootstrap[健康后执行的幂等 bootstrap]
  Bootstrap --> Services
  Env[.env] --> Compose
  Conf[config/ 只读配置] --> Services
```

## 启动与就绪状态机

`make up` 的实际顺序：

1. 检查 Docker CLI、daemon、Compose v2 与 `openssl`/`curl`/`ruby`。
2. `init_env`：生成或补齐 `.env`，写出 `.runtime/mongodb-keyfile`。
3. `load_env` + `validate_environment`：校验必填变量、标识符、内存/CPU 格式与密码约束。
4. `verify_versions`：拒绝 `latest`、digest 与跨大版本镜像标签。
5. `validate_static`：展开 Compose，检查脚本语法、YAML/XML、`.env.example` 变量完整性。
6. `docker compose up --detach --wait`：等待 Docker healthcheck 全部通过。
7. 逐个服务执行 bootstrap：创建 demo/test 对象、应用账号与权限。
8. `wait_ready`：再做应用级检查（真实登录、查询、Topic、collection 状态）。
9. 输出连接摘要，不打印密码。

`make wait` 只执行依赖检查和 `.env` 校验，然后直接做应用级就绪检查；它不会启动服务、不会生成密钥，也不会执行 bootstrap，适合确认“容器已启动但初始化是否完成”。

## 配置注入路径

| 来源 | 生效方式 | 典型内容 |
| --- | --- | --- |
| `.env` | Compose 变量展开 → 容器环境变量 | 镜像标签、端口绑定、资源上限、密码、Kafka 参数 |
| `compose.yaml` | 拓扑、卷、健康检查、环境变量映射 | `mem_limit`、`cpus`、healthcheck、listener 配置 |
| `config/<引擎>/` | 只读 bind mount 到镜像约定路径 | `my.cnf`、`redis.conf`、`postgresql.conf`、`mongod.conf`、ClickHouse XML、Qdrant YAML |
| `scripts/bootstrap/` | 通过 `docker compose exec` 传入容器执行 | 建库、建用户、授权、Topic、collection |
| `.runtime/mongodb-keyfile` | 只读挂载到 `/run/local-runtime`，由入口脚本复制进数据卷 | 副本集内部认证密钥 |

挂载路径的细节见 [配置说明](configuration.md)；凭据变量的映射关系也在该文档中。

## 网络与端口

- 七个服务接入同一个 bridge 网络 `devnet`，服务名即 DNS 名。
- 宿主机端口统一由 `BIND_ADDRESS` 控制，默认 `127.0.0.1`。
- Kafka 有三类 listener：`INTERNAL`（`kafka:19092`，Compose 网络客户端）、`EXTERNAL`（`${KAFKA_ADVERTISED_HOST}:9092`，宿主机客户端）、`CONTROLLER`（`kafka:19093`，仅 KRaft 元数据 quorum）。
- ClickHouse 暴露 HTTP 8123 与 native 9000；Qdrant 暴露 REST 6333 与 gRPC 6334。

## 持久化

每个服务使用独立 named volume，卷名固定为 `<服务名>_data`，并由 Compose 标签 `com.docker.compose.project=local-dev-infra` 关联，`make reset` 依赖这些标签定位卷。

| 服务 | 卷挂载点 | 持久化内容 |
| --- | --- | --- |
| MySQL | `/var/lib/mysql` | 数据、binlog、慢查询日志 |
| Redis | `/data` | AOF、RDB、`users.acl` |
| PostgreSQL | `/var/lib/postgresql` | 数据目录（`/var/lib/postgresql/18/docker`） |
| MongoDB | `/data/db` | 数据、副本集元数据、keyfile 副本 |
| ClickHouse | `/var/lib/clickhouse` | 数据、元数据、备份目录 |
| Kafka | `/var/lib/kafka/data` | 分区日志与 KRaft 元数据 |
| Qdrant | `/qdrant/storage` | collection、WAL、快照 |

`make down` 只删除容器与网络；数据卷仅由 `make reset SERVICE=... CONFIRM=1` 删除。MongoDB keyfile 的“源”在宿主 `.runtime`，每次启动都会重新复制到数据卷并设为 `0400`。

## Kafka 运行模式

Kafka 4.4 使用 KRaft 单节点 combined mode：同一进程同时承担 broker 和 controller，`1@kafka:19093` 是静态 controller quorum。该模式没有控制器隔离和故障容错，只适合本地开发与集成测试。

静态 quorum 使用 `controller.quorum.voters`；4.x 也支持 `controller.quorum.bootstrap.servers` 的动态 quorum，但涉及 `kraft.version` 与存储初始化，不能与静态模式直接互换。保留已有 `kafka_data` 卷时，不要更换 Cluster ID、节点 ID 或 quorum 模式。

## 认证与信任边界

- MySQL、PostgreSQL、MongoDB、ClickHouse 与 Redis ACL 共用 `APP_USER`/`APP_PASSWORD`；各服务管理密码独立生成。
- Redis 的 default 用户是管理用户，密码由入口脚本写入 ACL 文件；`requirepass` 与 `aclfile` 不兼容，因此不通过启动参数注入。
- MongoDB 的副本集名称只从 `MONGO_REPLICA_SET` 传入启动参数，避免配置文件与环境变量漂移。
- Qdrant 只有 API key；Kafka 本地模式没有认证。把 `BIND_ADDRESS` 改为非回环地址前，必须同时评估未启用 TLS/SASL 的暴露风险。

## 资源预算

容器内存上限合计 5760 MiB。总览与每项引擎预算见 [配置说明 · 资源预算](configuration.md#资源预算与容器上限)。核心原则：引擎缓存必须小于容器上限，并为主要由连接、排序、页缓存和后台任务组成的额外开销留出空间。

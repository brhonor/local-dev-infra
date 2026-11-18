# 架构说明

## 运行拓扑

```mermaid
flowchart LR
  Host[宿主机 CLI / 应用] --> Controller[devctl.sh]
  Controller --> Compose[docker compose]
  Compose --> Services[七个长期服务]
  Services --> Volumes[七个 named volume]
  Controller --> Bootstrap[健康后执行的幂等 bootstrap]
  Bootstrap --> Services
```

项目只运行七个长期容器，不运行 `*-init` 容器。bootstrap 由宿主机控制器执行，避免一次性工具容器产生匿名卷和额外生命周期。

## 启动状态机

`make up` 依次完成：创建 `.env`、生成 MongoDB runtime keyfile、校验镜像主版本、启动选定服务、等待 Docker healthcheck、执行服务 bootstrap、执行应用级就绪检查、输出连接摘要。

`make wait` 不启动服务，也不执行 bootstrap，只验证已有容器和初始化对象。

## 持久化

每个服务使用独立 named volume。`make down` 只删除容器和网络；数据卷仅由明确的 `make reset SERVICE=... CONFIRM=1` 删除。MongoDB keyfile 从 `.env` 生成到 `.runtime`，每次启动复制到数据卷并设置为 mongod 用户可读。

## Kafka 运行模式

Kafka 使用 4.4 KRaft 单节点 combined mode：同一进程同时承担 broker 和 controller，`1@kafka:19093` 是静态 controller quorum。`kafka:19092` 只供 Compose 网络内客户端使用，宿主机客户端使用 `localhost:9092`；`19093` 只用于 KRaft 元数据通信。该模式适合本地开发和集成测试，不提供多节点故障容错，也不应直接用于生产部署。

## 认证

关系数据库、MongoDB、ClickHouse 和 Redis ACL 使用统一应用账号。管理账号密码分别生成。Qdrant 采用 API key，Kafka 采用本地无认证 PLAINTEXT；默认绑定回环地址，不适合公网部署。将 `BIND_ADDRESS` 改为非回环地址前，必须同时评估未启用 TLS/SASL 的暴露风险。

Redis 的 default 用户密码通过启动参数注入，应用用户规则保存在 `/data/users.acl`。MongoDB 的 replica set 名称只从 `MONGO_REPLICA_SET` 传入启动参数，避免配置文件和环境变量发生漂移。

# local-dev-infra

面向本地开发、集成测试和学习的七服务 Docker Compose 环境：MySQL、Redis、PostgreSQL、MongoDB、ClickHouse、Kafka 和 Qdrant。

本项目从零设计，不复用其他项目的代码或初始化容器。长期运行的只有七个服务；`scripts/devctl.sh` 在健康检查通过后执行幂等 bootstrap。

## 快速开始

```bash
make doctor
make init
make up
```

成功后会显示连接地址和 `demo`/`test` 对象。密码只保存在权限为 `0600` 的 `.env` 中，不会打印。

只启动部分服务：

```bash
make up SERVICES="mysql redis"
make up SERVICES=mysql
```

## 服务与对象

| 服务 | 镜像 | 宿主机端口 | Compose 地址 | demo/test 对象 |
| --- | --- | ---: | --- | --- |
| MySQL | mysql:8.4.13 | 3306 | mysql:3306 | 数据库 |
| Redis | redis:8.8.4 | 6379 | redis:6379 | 逻辑 DB 0/1 |
| PostgreSQL | postgres:18.6 | 5432 | postgres:5432 | 数据库 |
| MongoDB | mongo:8.3.13 | 27017 | mongodb:27017 | 数据库，单节点 replica set |
| ClickHouse | clickhouse/clickhouse-server:26.9 | 8123/9000 | clickhouse:8123/9000 | 数据库 |
| Kafka | apache/kafka:4.4.0 | 9092 | kafka:19092 | Topic |
| Qdrant | qdrant/qdrant:v1.20 | 6333/6334 | qdrant:6333/6334 | collection |

所有端口默认只绑定 `127.0.0.1`。Kafka 宿主机客户端使用 `localhost:9092`，Compose 网络客户端使用 `kafka:19092`；`kafka:19093` 仅用于 KRaft controller quorum。Kafka 4.4 使用单节点 KRaft combined mode 和本地 PLAINTEXT，只适合开发与集成测试。

## 常用命令

```bash
make wait SERVICES="mysql postgres"
make test
make persistence
make verify
make ps
make logs SERVICE=mysql
make down
make reset SERVICE=mysql CONFIRM=1
```

`make down` 保留 named volume。`make reset` 会删除指定服务的数据卷，只适合确认数据可以丢弃的学习环境。

## 账号模型

MySQL、PostgreSQL、MongoDB、ClickHouse 和 Redis ACL 使用 `.env` 中相同的 `APP_USER`/`APP_PASSWORD`。每个服务的管理密码单独生成。Qdrant 使用 API key，Kafka 使用本地 PLAINTEXT；这两个服务没有传统的普通用户名模型。

## 持久化边界

数据写入 Compose named volume。MySQL 使用 InnoDB 强提交，Redis 使用 AOF/RDB，PostgreSQL 使用 WAL，MongoDB 使用 WiredTiger，Kafka 保存 Topic 分区日志和 KRaft 元数据，ClickHouse 和 Qdrant 使用各自的数据目录。Docker 重启、容器重建和 `make down` 不会删除这些卷。

## 文档

- [架构说明](docs/architecture.md)
- [配置说明](docs/configuration.md)
- [连接示例](docs/connections.md)
- [日常操作](docs/operations.md)
- [故障排查](docs/troubleshooting.md)
- [版本与升级](docs/versions.md)

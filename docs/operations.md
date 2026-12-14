# 日常操作

## 首次启动

```bash
make doctor
make init
make up
```

`make doctor` 检查 Docker、依赖与默认端口；`make init` 生成 `.env` 与 `.runtime/mongodb-keyfile`；`make up` 启动、等待健康检查、执行 bootstrap 并做应用级就绪检查。

指定服务：`make up SERVICES="mysql redis"`。只启动子集时，未启动的服务不会被检查和 bootstrap。

## 日常启停与查看

| 操作 | 命令 | 说明 |
| --- | --- | --- |
| 查看状态 | `make ps` | 等价于 `docker compose ps --all` |
| 跟踪日志 | `make logs SERVICE=mysql` | 跟随输出，显示最近 200 行 |
| 停止并保留数据 | `make down` | 删除容器与网络，保留 named volume |
| 重新启动 | `make up` | 幂等；会重新执行 bootstrap |
| 拉取镜像 | `make pull [SERVICES="…"]` | 只拉取 `.env` 中的固定标签 |

`make down` 之后再次 `make up` 时，bootstrap 会重新创建或校验 demo/test 对象，应用密码会被更新为 `.env` 中的当前值。

## 校验与就绪

```bash
make verify
make wait SERVICES="mysql postgres"
```

- `make verify` 需要已存在的 `.env` 和 `.runtime/mongodb-keyfile`，只做静态检查：Compose 展开、脚本语法、YAML/XML 格式、变量格式、`.env.example` 完整性、镜像主版本。它不会生成密钥，也不会启动服务。
- `make wait` 不启动服务、不执行 bootstrap，只检查已有容器是否 healthy，以及 demo/test 对象和应用账号是否可用。
- `WAIT_TIMEOUT` 按服务分别计时；超时后执行 `make logs SERVICE=<服务名>` 查看原因。

## 配置变更如何生效

| 变更 | 生效命令 | 注意事项 |
| --- | --- | --- |
| 修改 `config/` 下的引擎配置 | `docker compose restart <服务>` 或 `make down && make up` | 仅 `make up` 不会因挂载文件内容变化而重启容器 |
| 修改 `.env` 的密码、资源或镜像 | `make up` | Compose 检测到配置变化会重建容器 |
| 修改 `compose.yaml` | `make up` | 拓扑或挂载变化会重建容器 |
| 修改 `.env` 后只想校验 | `make verify` | 需要 `.runtime/mongodb-keyfile` 已存在 |

## 测试

```bash
make test
make persistence
```

- `make test` 为每个选定服务创建带唯一后缀的临时数据，退出时清理；不会使用或删除用户已有对象。Kafka、Qdrant 的临时 Topic/collection 也会删除。
- `make persistence` 重启选定服务并验证数据仍然存在；不对数据做删除。
- `make test` 依赖宿主机 `curl`（Qdrant）和容器内客户端；不需要宿主机安装数据库客户端。

## 停止与重置

```bash
make down
make reset SERVICE=mysql CONFIRM=1
make up SERVICES=mysql
```

`make reset` 是唯一会删除数据的命令：它按 Compose 项目标签定位 `<服务名>_data` 卷并删除。执行前确认该服务的数据可以丢弃；删除后需要重新 `make up SERVICES=<服务名>` 初始化空环境。

## 常见变更速查

- **轮换应用密码**：修改 `.env` 的 `APP_PASSWORD` 后 `make up`，bootstrap 会更新五个数据库/ACL 中的应用账号。
- **轮换管理密码**：MySQL、PostgreSQL、MongoDB 的管理密码只在空数据卷首次初始化时写入；已有卷上修改 `.env` 不会改变库内密码。Redis default 用户密码由入口脚本每次启动重写，重启即生效；ClickHouse 管理用户由镜像入口根据 `CLICKHOUSE_USER`/`CLICKHOUSE_PASSWORD` 创建，行为取决于镜像首次初始化逻辑，无法确认时可在确认数据可丢弃后重置该服务卷。
- **修改 Qdrant 向量维度或距离**：迁移现有 collection，或 `make reset SERVICE=qdrant CONFIRM=1` 后重建。
- **修改 Kafka Broker 默认分区数**：调整 `KAFKA_NUM_PARTITIONS`，只影响之后创建且未显式指定分区数的新 Topic。
- **修改项目 Topic 分区数**：调整 `BOOTSTRAP_TOPIC_PARTITIONS`；已有 Topic 分区数不匹配时 bootstrap 会失败，不会自动扩容、缩减或删除数据。
- **检查端口占用**：`make doctor`。
- **只重启某个服务**：`docker compose restart <服务>`；重启不会重新执行 bootstrap，需要时再运行 `make up SERVICES=<服务>`。

## 安全注意

- 不要把 `.env`、`.runtime/mongodb-keyfile` 或命令输出中的凭据提交到版本库。
- 默认所有服务只绑定回环地址，且没有 TLS；把 `BIND_ADDRESS` 改为 `0.0.0.0` 会把明文端口暴露给整个网络。
- 不要在仓库配置文件中写入真实凭据；`.env` 是唯一保存密码的位置。

# Kafka 参数职责拆分方案

## Context

当前项目将 `KAFKA_TOPIC_PARTITIONS` 同时映射到 Broker 的 `KAFKA_NUM_PARTITIONS` 和 bootstrap 参数，并把自定义 `KAFKA_TOPIC_PARTITIONS` 注入 Kafka 服务环境。两者实际职责不同：前者是 Broker 默认分区数，后者是项目 Topic 的显式分区规划。自定义变量使用 `KAFKA_` 前缀还会进入官方镜像的配置命名空间。

用户已明确：直接实现最终目标，不考虑新旧版本兼容。保留当前 Compose 环境变量配置方式，不新增 Kafka 配置文件。

## 目标设计

- `KAFKA_NUM_PARTITIONS=3`：Broker 的 `num.partitions` 默认值，通过 Compose 传入 Kafka 服务；只影响未显式指定分区数的新 Topic。
- `BOOTSTRAP_TOPIC_PARTITIONS=3`：项目初始化参数，只用于创建与校验 `demo-events`、`test-events`；可以与 Broker 默认值不同。
- bootstrap 参数仅在 `docker compose exec -e BOOTSTRAP_TOPIC_PARTITIONS=...` 执行 Kafka 初始化脚本时显式传入，不留在 Kafka 服务的长期环境中。
- 完全删除当前有效配置与代码中的 `KAFKA_TOPIC_PARTITIONS`，不实现别名、自动迁移、兼容分支或回退。
- 保持 KRaft、listeners、存储、保留策略、资源预算及 Topic 默认分区数量不变。

## 实施步骤

1. 更新 `.env.example` 的 Kafka 段：用上述两个独立变量替换旧变量，添加简短中文注释，区分 Broker 默认值与项目 Topic 参数。
2. 本机 `.env` 若存在，同步编辑其 Kafka 分区配置为最终变量名，保留既有数值、凭据和其他设置；只读取相关非敏感行，不打印凭据。不在程序中添加任何迁移逻辑。
3. 更新 `compose.yaml`：`KAFKA_NUM_PARTITIONS` 读取同名 `.env` 变量；删除自定义 `KAFKA_TOPIC_PARTITIONS`；不把 `BOOTSTRAP_TOPIC_PARTITIONS` 加入服务 `environment`。
4. 更新 `scripts/devctl.sh`：
   - 在 `validate_environment()` 必填清单与正整数校验中加入两个新变量，移除旧变量；复用现有 `require_nonempty()` 和 `validate_positive_integer()`。
   - 在 `validate_static()` 的模板变量清单中同步替换。
   - 在 `bootstrap()` 为 Kafka 单列分支，沿用 `compose exec -T kafka bash -s`，仅为此次 exec 传入 `BOOTSTRAP_TOPIC_PARTITIONS`。MySQL/ClickHouse 分支保持原行为。
5. 更新 `scripts/bootstrap/kafka.sh`：使用新的 bootstrap 参数；保持 `--create --if-not-exists` 和严格分区数校验；分区不符时明确报告 Topic、实际值、期望值，不自动 alter、重建或删数据。
6. 更新现有 `docs/configuration.md`：说明两个独立变量、参数传递边界以及修改默认值不会迁移已有 Topic；保留数据保护说明。不额外创建用户文档。

## 范围与边界

主要修改 `.env.example`、`compose.yaml`、`scripts/devctl.sh`、`scripts/bootstrap/kafka.sh`、`docs/configuration.md`，以及存在时的本机 `.env`。

不重命名其他 Kafka 配置，不改镜像版本，不引入配置模板或新的抽象，不扩展到其他服务。当前 smoke/persistence 脚本显式创建单分区临时 Topic，其行为无需改变。

已有 Topic 分区数不匹配时只失败并提示；不执行 `make reset`、删除卷或自动增减分区。

## 验证

- 对修改脚本运行 `bash -n`；全局搜索确认有效配置和代码不再引用旧变量，规划文档中的历史描述除外。
- 运行 `make verify SERVICES=kafka`，确认环境校验、Compose 展开、Shell/YAML/XML 校验通过。避免输出包含凭据的完整 Compose 配置。
- 使用临时目录中的 mock 测试（不保留到项目）：确认 bootstrap 使用其独立参数，非法值失败，已有 Topic 数量不匹配时明确失败，且不会调用 alter/delete。
- 检查 Compose 的 Kafka environment 只有 `KAFKA_NUM_PARTITIONS`，没有旧变量和 bootstrap 参数；检查 bootstrap 的 exec 命令只在初始化时传参。
- Docker 可用时，在隔离测试环境使用不同分区数（Broker=2、bootstrap=3），验证默认创建 Topic 为 2 分区、demo/test 为 3 分区；重复初始化保持幂等，不匹配时安全失败。隔离测试只清理本次创建的资源，不修改现有 Kafka 数据。
- Docker 或指定镜像不可用时如实报告阻塞，不改镜像或重置数据来强行通过。

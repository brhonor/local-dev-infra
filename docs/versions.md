# 版本与升级策略

初始镜像固定为：

| 服务 | 镜像 |
| --- | --- |
| MySQL | mysql:8.4.13 |
| Redis | redis:8.8.4 |
| PostgreSQL | postgres:18.6 |
| MongoDB | mongo:8.3.13 |
| ClickHouse | clickhouse/clickhouse-server:26.9 |
| Kafka | apache/kafka:4.4.0 |
| Qdrant | qdrant/qdrant:v1.20 |

镜像值位于 `.env`，但 `make verify` 会拒绝 `latest`、digest 和跨大版本标签。允许在同一大版本内更新补丁或小版本；数据库升级前应先确认官方 release notes 和数据目录兼容性。Kafka 升级前还应确认 KRaft 元数据、存储目录格式和配置兼容性；同一大版本内也不保证可以回退。Kafka 4.4 要求 Broker 版本不低于格式化存储目录的 `kafka-storage` 工具版本，即使指定旧的 `--release-version` 也不改变这一要求，详见官方 [4.4 升级说明](https://kafka.apache.org/44/getting-started/upgrade/)。保留 `kafka_data` 卷时不要未经兼容性验证直接降级。项目不自动替换镜像，也不自动降级。

升级建议流程：

1. 记录当前 `.env`、镜像标签和 volume 名称。
2. 对需要升级的服务导出或快照数据。
3. 只修改一个服务的镜像标签，执行 `make verify`。
4. 执行 `make up SERVICES=<服务名>`、`make test` 和 `make persistence`。
5. 检查应用日志和兼容性后，再升级下一个服务。

当前策略优先保证学习环境的可读性，因此使用固定 tag。若需要供应链级别的可复现性，可以在后续增加 tag 与 digest 的双重锁定，并保留可读的版本说明。

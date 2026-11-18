# 日常操作

首次使用：

```bash
make doctor
make init
make up
```

指定服务：`make up SERVICES="mysql redis"`。查看状态使用 `make ps`，查看日志使用 `make logs SERVICE=mysql`。

`make test` 会为每个选定服务创建唯一临时数据并在退出时清理；`make persistence` 会重启选定服务并验证数据仍存在。两者都不会使用或删除用户已有对象。

`make verify` 需要已经存在的 `.env`，只执行 Compose 展开、脚本语法、配置格式、变量格式和挂载文件检查，不会生成密钥。第一次使用请先执行 `make init`。

`make wait` 按服务分别使用 `WAIT_TIMEOUT` 秒，检查 Docker healthcheck 和 demo/test 对象。超时后运行 `make logs SERVICE=<服务名>` 查看最近日志。

Redis 的 `APP_USER` ACL 保存于 `redis_data` volume。重启后可以直接使用应用账号连接，不需要再次执行 bootstrap；`make up` 仍会幂等更新密码和权限。

停止环境使用 `make down`，该命令保留数据卷。只有确认可以丢弃数据时，才执行 `make reset SERVICE=mysql CONFIRM=1`。

不要把 `.env`、`.runtime/mongodb-keyfile` 或命令输出中的凭据提交到版本库。默认服务没有 TLS，不能把 `BIND_ADDRESS` 改成公网地址后直接使用。

常见操作：

- 修改数据库密码后保留旧 volume：先确认旧账号是否仍由对应镜像初始化逻辑管理；必要时执行 bootstrap 或重置 volume。
- 修改 Qdrant 向量维度或距离：迁移现有 collection，或执行 `make reset SERVICE=qdrant CONFIRM=1`。
- 修改 Kafka Broker 默认分区数：调整 `KAFKA_NUM_PARTITIONS`，只影响之后创建且未显式指定分区数的新 Topic。
- 修改项目 Topic 分区数：调整 `BOOTSTRAP_TOPIC_PARTITIONS`，只用于 `demo-events`/`test-events` 的创建和校验；已有 Topic 分区数不匹配时 bootstrap 会失败，不会自动扩容、缩减或删除数据。
- 检查端口占用：`make doctor`。
- 停止并保留数据：`make down`；删除单个服务数据：`make reset SERVICE=mysql CONFIRM=1`。

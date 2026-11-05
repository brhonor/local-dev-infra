# 故障排查

## Compose 无法展开

先执行 `make init` 生成 `.env`，再执行 `make verify`。如果提示必填变量为空，检查 `.env` 中是否保留了空白密钥或误删了配置项。

## 容器健康检查失败

```bash
make ps
make logs SERVICE=<服务名>
```

重点检查端口占用、内存限制、镜像启动日志，以及已有 volume 是否由旧密码或旧版本初始化。

## Redis 应用账号不可用

确认 `redis_data` volume 可写，并重新执行：

```bash
make up SERVICES=redis
make wait SERVICES=redis
```

ACL 文件位于 Redis 数据 volume 的 `/data/users.acl`，重启后应继续存在。

## Qdrant 启动时提示向量配置不匹配

这是保护性检查：现有 collection 的向量维度或距离类型与 `.env` 不一致。选择迁移现有 collection，或确认数据可丢弃后执行：

```bash
make reset SERVICE=qdrant CONFIRM=1
make up SERVICES=qdrant
```

## MongoDB replica set 无法成为 primary

确认 `.runtime/mongodb-keyfile` 存在且权限为 `0400`，并且没有在保留旧 volume 的情况下随意修改 `MONGO_REPLICA_SET`。检查：

```bash
make logs SERVICE=mongodb
make wait SERVICES=mongodb
```

## 端口冲突或意外暴露

`make doctor` 会检查默认端口。默认端口只绑定回环地址；如果修改 `BIND_ADDRESS`，请确认当前网络可信，并理解所有服务仍然没有 TLS。

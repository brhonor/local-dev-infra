SHELL := /usr/bin/env bash
.DEFAULT_GOAL := help

.PHONY: help init up wait test persistence verify doctor pull ps logs down reset

help:
	@printf '%s\n' 'local-dev-infra 命令：' \
		'  make init                         创建 .env 和运行时密钥' \
		'  make up [SERVICES="mysql redis"] 启动并初始化服务' \
		'  make wait [SERVICES="mysql"]     只检查已有服务的严格就绪状态' \
		'  make test                         执行临时 CRUD / 消息 / 向量测试' \
		'  make persistence                   重启并验证持久化' \
		'  make verify                       校验配置和镜像主版本' \
		'  make doctor                       检查 Docker、文件和端口' \
		'  make pull                         拉取 .env 中配置的固定镜像' \
		'  make ps                           查看容器状态' \
		'  make logs SERVICE=mysql           跟踪指定服务日志' \
		'  make down                         停止并删除容器，保留数据卷' \
		'  make reset SERVICE=mysql CONFIRM=1 删除指定服务数据卷'

init:
	@./scripts/devctl.sh init
up:
	@./scripts/devctl.sh up $(SERVICES)
wait:
	@./scripts/devctl.sh wait $(SERVICES)
test:
	@./scripts/devctl.sh test $(SERVICES)
persistence:
	@./scripts/devctl.sh persistence $(SERVICES)
verify:
	@./scripts/devctl.sh verify $(SERVICES)
doctor:
	@./scripts/devctl.sh doctor
pull:
	@./scripts/devctl.sh pull $(SERVICES)
ps:
	@./scripts/devctl.sh ps
logs:
	@./scripts/devctl.sh logs $(SERVICE)
down:
	@./scripts/devctl.sh down
reset:
	@./scripts/devctl.sh reset $(SERVICE) $(CONFIRM)

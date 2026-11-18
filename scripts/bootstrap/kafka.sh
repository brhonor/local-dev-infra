#!/bin/bash
set -Eeuo pipefail

# 由 devctl.sh 通过 exec -e 临时注入，不作为 Broker 配置。
[[ "$BOOTSTRAP_TOPIC_PARTITIONS" =~ ^[1-9][0-9]*$ ]] || { echo 'BOOTSTRAP_TOPIC_PARTITIONS 必须是正整数' >&2; exit 2; }
for topic in demo-events test-events; do
  /opt/kafka/bin/kafka-topics.sh --bootstrap-server kafka:19092 --create --if-not-exists \
    --topic "$topic" --partitions "$BOOTSTRAP_TOPIC_PARTITIONS" --replication-factor 1 >/dev/null
  # 已有 Topic 只校验分区数，不自动扩容或删除重建。
  count=$(/opt/kafka/bin/kafka-topics.sh --bootstrap-server kafka:19092 --describe --topic "$topic" | awk -F'PartitionCount: ' 'NF > 1 {split($2,a," "); print a[1]; exit}')
  [[ "$count" == "$BOOTSTRAP_TOPIC_PARTITIONS" ]] || {
    echo "$topic 分区数为 $count，期望为 $BOOTSTRAP_TOPIC_PARTITIONS；不会自动修改或删除已有 Topic" >&2
    exit 1
  }
done
echo 'Kafka bootstrap 完成'

#!/bin/bash
set -Eeuo pipefail

[[ "$KAFKA_TOPIC_PARTITIONS" =~ ^[1-9][0-9]*$ ]] || { echo 'KAFKA_TOPIC_PARTITIONS must be positive' >&2; exit 2; }
for topic in demo-events test-events; do
  /opt/kafka/bin/kafka-topics.sh --bootstrap-server kafka:19092 --create --if-not-exists \
    --topic "$topic" --partitions "$KAFKA_TOPIC_PARTITIONS" --replication-factor 1 >/dev/null
  count=$(/opt/kafka/bin/kafka-topics.sh --bootstrap-server kafka:19092 --describe --topic "$topic" | awk -F'PartitionCount: ' 'NF > 1 {split($2,a," "); print a[1]; exit}')
  [[ "$count" == "$KAFKA_TOPIC_PARTITIONS" ]] || { echo "$topic has unexpected partitions" >&2; exit 1; }
done
echo 'kafka bootstrap complete'

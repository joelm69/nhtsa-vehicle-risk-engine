#!/usr/bin/env bash
# Starts the Kafka broker on the nhtsa-kafka VM. Run it ON the VM, after `sudo tailscale up`.
# Kafka listens only on the VM's Tailscale address, never on the public one.
set -euo pipefail

TAILNET_IP=$(tailscale ip -4)

# Host network: if Docker starts before Tailscale after a reboot, Kafka fails and --restart tries again.
sudo docker run -d --name kafka --network host --restart unless-stopped \
  -v kafka_data:/var/lib/kafka/data \
  -e KAFKA_NODE_ID=1 \
  -e KAFKA_PROCESS_ROLES=broker,controller \
  -e KAFKA_LISTENERS="PLAINTEXT://${TAILNET_IP}:9092,CONTROLLER://127.0.0.1:9093" \
  -e KAFKA_ADVERTISED_LISTENERS="PLAINTEXT://${TAILNET_IP}:9092" \
  -e KAFKA_LISTENER_SECURITY_PROTOCOL_MAP=PLAINTEXT:PLAINTEXT,CONTROLLER:PLAINTEXT \
  -e KAFKA_CONTROLLER_LISTENER_NAMES=CONTROLLER \
  -e KAFKA_CONTROLLER_QUORUM_VOTERS=1@127.0.0.1:9093 \
  -e KAFKA_OFFSETS_TOPIC_REPLICATION_FACTOR=1 \
  -e KAFKA_TRANSACTION_STATE_LOG_REPLICATION_FACTOR=1 \
  -e KAFKA_TRANSACTION_STATE_LOG_MIN_ISR=1 \
  -e KAFKA_LOG_DIRS=/var/lib/kafka/data \
  -e KAFKA_HEAP_OPTS="-Xms256m -Xmx384m" \
  apache/kafka:4.3.1

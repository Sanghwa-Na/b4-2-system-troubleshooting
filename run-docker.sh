#!/bin/bash
# ================================================================
# Docker 실행 헬퍼 스크립트
# 사용법: ./run-docker.sh <test-case>
# ================================================================

set -euo pipefail

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

case "${1:-}" in
    build)
        echo -e "${GREEN}Building Docker image...${NC}"
        docker compose build
        ;;
    oom-100)
        echo -e "${GREEN}Running OOM Test (MEMORY_LIMIT=100)...${NC}"
        docker compose run --rm oom-test-100
        ;;
    oom-300)
        echo -e "${GREEN}Running OOM Test (MEMORY_LIMIT=300)...${NC}"
        docker compose run --rm oom-test-300
        ;;
    cpu-10)
        echo -e "${GREEN}Running CPU Spike Test (CPU_MAX_OCCUPY=10)...${NC}"
        docker compose run --rm cpu-test-10
        ;;
    cpu-30)
        echo -e "${GREEN}Running CPU Spike Test (CPU_MAX_OCCUPY=30)...${NC}"
        docker compose run --rm cpu-test-30
        ;;
    deadlock)
        echo -e "${YELLOW}Running Deadlock Test (MULTI_THREAD_ENABLE=1)...${NC}"
        echo -e "${YELLOW}Will hang - press Ctrl+C to stop${NC}"
        docker compose run --rm deadlock-test
        ;;
    no-deadlock)
        echo -e "${GREEN}Running No-Deadlock Test (MULTI_THREAD_ENABLE=0)...${NC}"
        docker compose run --rm no-deadlock-test
        ;;
    shell)
        echo -e "${GREEN}Starting interactive shell...${NC}"
        docker compose run --rm agent-leak-app
        ;;
    monitor)
        echo -e "${GREEN}Starting monitor container...${NC}"
        docker compose run --rm monitor
        ;;
    logs)
        echo -e "${GREEN}Showing logs...${NC}"
        docker compose logs -f "${2:-agent-leak-app}"
        ;;
    down)
        echo -e "${YELLOW}Stopping and removing containers...${NC}"
        docker compose down
        docker compose rm -f
        ;;
    *)
        cat << USAGE
Usage: $0 <command>

Commands:
  build           Build Docker image
  oom-100         Run OOM test (MEMORY_LIMIT=100) - 장애 재현
  oom-300         Run OOM test (MEMORY_LIMIT=300) - 조치 검증
  cpu-10          Run CPU Spike test (CPU_MAX_OCCUPY=10) - 빈번한 쿨다운
  cpu-30          Run CPU Spike test (CPU_MAX_OCCUPY=30) - 안정적
  deadlock        Run Deadlock test (MULTI_THREAD_ENABLE=1) - Hang 발생
  no-deadlock     Run No-Deadlock test (MULTI_THREAD_ENABLE=0) - 정상
  shell           Interactive shell in container
  monitor         Monitor container (for ./monitor.sh)
  logs [service]  Show logs (default: agent-leak-app)
  down            Stop and remove all containers

Examples:
  $0 build
  $0 oom-100
  $0 cpu-30
  $0 deadlock
  $0 shell
USAGE
        exit 1
        ;;
esac

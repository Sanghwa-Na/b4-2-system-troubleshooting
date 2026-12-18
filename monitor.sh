#!/bin/bash
# ================================================================
# monitor.sh - agent-leak-app 시스템 관제 스크립트
# 사용법: ./monitor.sh <PID> [interval_sec] [output_csv]
# 예시:   ./monitor.sh 12345 1 monitor_log.csv
# ================================================================

set -euo pipefail

PID="${1:-}"
INTERVAL="${2:-1}"

# 시나리오 이름 결정 (우선순위: 환경변수 > 컨테이너 호스트명 > unknown)
SCENARIO="${MONITOR_SCENARIO:-}"
if [[ -z "$SCENARIO" ]]; then
    hostname=$(cat /etc/hostname 2>/dev/null || echo "")
    if [[ "$hostname" =~ ^(oom|cpu|deadlock|no-deadlock)-test ]]; then
        SCENARIO="${BASH_REMATCH[1]}"
    elif [[ "$hostname" == "monitor" ]]; then
        SCENARIO="monitor"
    else
        SCENARIO="unknown"
    fi
fi

# 3번째 인자 없으면 자동 경로 결정 (시나리오별 파일명)
if [[ -n "${3:-}" ]]; then
    OUTPUT="$3"
elif [[ -d "/app/monitor" && -w "/app/monitor" ]]; then
    # 도커 환경: 마운트된 볼륨에 저장 (시나리오명_날짜.csv)
    OUTPUT="/app/monitor/${SCENARIO}_$(date +%Y%m%d_%H%M%S).csv"
else
    # 로컬 실행: 현재 디렉토리
    OUTPUT="${SCENARIO}_$(date +%Y%m%d_%H%M%S).csv"
fi

# 색상 정의
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

usage() {
    cat << EOF
Usage: $0 <PID> [interval_sec] [output_csv]

Arguments:
  PID            모니터링할 프로세스 ID (필수)
  interval_sec   수집 간격(초), 기본값: 1
  output_csv     출력 CSV 파일명, 기본값: monitor_YYYYMMDD_HHMMSS.csv

Examples:
  $0 12345                    # 1초 간격, 기본 파일명
  $0 12345 2                  # 2초 간격
  $0 12345 1 my_log.csv       # 사용자 지정 파일명

Output CSV columns:
  timestamp,pid,rss_kb,rss_mb,cpu_percent,state,command
EOF
    exit 1
}

# 인자 검증
if [[ -z "$PID" ]]; then
    echo -e "${RED}Error: PID is required${NC}"
    usage
fi

if ! kill -0 "$PID" 2>/dev/null; then
    echo -e "${RED}Error: Process $PID does not exist${NC}"
    exit 1
fi

# CSV 헤더 작성
echo "timestamp,pid,rss_kb,rss_mb,cpu_percent,state,command" > "$OUTPUT"

echo -e "${GREEN}[Monitor] Starting monitoring for PID: $PID${NC}"
echo -e "${GREEN}[Monitor] Interval: ${INTERVAL}s, Output: $OUTPUT${NC}"
echo -e "${YELLOW}[Monitor] Press Ctrl+C to stop${NC}"

# 시그널 핸들러
cleanup() {
    echo -e "\n${GREEN}[Monitor] Stopping...${NC}"
    echo -e "${GREEN}[Monitor] Data saved to: $OUTPUT${NC}"

    # 요약 통계 출력
    if [[ -f "$OUTPUT" && $(wc -l < "$OUTPUT") -gt 1 ]]; then
        echo -e "\n${BLUE}=== Monitoring Summary ===${NC}"
        tail -n +2 "$OUTPUT" | awk -F, '
            {
                count++
                sum_mem+=$4
                sum_cpu+=$5
                if ($4 > max_mem) max_mem=$4
                if ($5 > max_cpu) max_cpu=$5
                if (min_mem=="" || $4 < min_mem) min_mem=$4
                if (min_cpu=="" || $5 < min_cpu) min_cpu=$5
            }
            END {
                printf "Samples: %d\n", count
                printf "Memory: Min=%.2f MB, Max=%.2f MB, Avg=%.2f MB\n", min_mem, max_mem, sum_mem/count
                printf "CPU:    Min=%.2f%%, Max=%.2f%%, Avg=%.2f%%\n", min_cpu, max_cpu, sum_cpu/count
            }
        '
    fi
    exit 0
}
trap cleanup INT TERM

# 메인 모니터링 루프
PREV_TIME=0
PREV_UTIME=0
PREV_STIME=0

while kill -0 "$PID" 2>/dev/null; do
    TIMESTAMP=$(date '+%Y-%m-%d %H:%M:%S')

    # /proc/<pid>/stat에서 정보 읽기 (ps보다 빠르고 상세), 커널이 제공하는 프로세스 상태 저장파일 여기서 파싱해서 csv로 저장
    # ps -o rss 은 사람 보는 용도 저거는 단순 파일 읽기 용도 
    if [[ -r "/proc/$PID/stat" ]]; then
        STAT_LINE=$(cat "/proc/$PID/stat" 2>/dev/null)
        # stat 필드 파싱 (man proc 참조)
        # pid(1) comm(2) state(3) ppid(4) ... utime(14) stime(15) ... rss(24)
        COMM=$(echo "$STAT_LINE" | awk '{print $2}' | tr -d '()')
        STATE=$(echo "$STAT_LINE" | awk '{print $3}')
        UTIME=$(echo "$STAT_LINE" | awk '{print $14}')
        STIME=$(echo "$STAT_LINE" | awk '{print $15}')
        RSS_PAGES=$(echo "$STAT_LINE" | awk '{print $24}') #rss 실제 물리 메모리를 차지하고있는

        # RSS를 KB로 변환 (페이지 크기 = 4KB)
        RSS_KB=$((RSS_PAGES * 4))
        RSS_MB=$(echo "scale=2; $RSS_KB / 1024" | bc)

        # CPU 사용률 계산 (간이 계산: 이전 샘플 대비 증가량 / 간격)
        if [[ $PREV_TIME -gt 0 ]]; then
            TOTAL_TIME=$((UTIME + STIME))
            PREV_TOTAL=$((PREV_UTIME + PREV_STIME))
            DELTA_TIME=$((TOTAL_TIME - PREV_TOTAL))
            # clock ticks per second (보통 100)
            CLK_TCK=$(getconf CLK_TCK 2>/dev/null || echo 100) # 클럭 틱 조회하고 없으면 100지정 
            CPU_PCT=$(echo "scale=2; $DELTA_TIME * 100 / ($CLK_TCK * $INTERVAL)" | bc)
        else
            CPU_PCT="0.00"
        fi

        PREV_TIME=$(date +%s)
        PREV_UTIME=$UTIME
        PREV_STIME=$STIME
    else
        # fallback to ps
        PS_OUT=$(ps -o pid,rss,pcpu,state,comm -p "$PID" --no-headers 2>/dev/null || true)
        if [[ -z "$PS_OUT" ]]; then
            break
        fi
        RSS_KB=$(echo "$PS_OUT" | awk '{print $2}')
        RSS_MB=$(echo "scale=2; $RSS_KB / 1024" | bc)
        CPU_PCT=$(echo "$PS_OUT" | awk '{print $3}')
        STATE=$(echo "$PS_OUT" | awk '{print $4}')
        COMM=$(echo "$PS_OUT" | awk '{print $5}')
    fi

    # CSV 기록
    echo "$TIMESTAMP,$PID,$RSS_KB,$RSS_MB,$CPU_PCT,$STATE,$COMM" >> "$OUTPUT"
    sync  # Mac(Docker Desktop) 버퍼링 방지: 강제 디스크 플러시

    # 실시간 콘솔 출력 (간단 버전)
    printf "\r${BLUE}[%s]${NC} PID:%-6s Mem:%-7s MB CPU:%-6s%% State:%-2s" \
        "$TIMESTAMP" "$PID" "$RSS_MB" "$CPU_PCT" "$STATE"

    sleep "$INTERVAL"
done

echo -e "\n${RED}[Monitor] Process $PID terminated${NC}"
cleanup
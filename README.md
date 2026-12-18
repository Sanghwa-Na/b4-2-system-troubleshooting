# b4-2-system-troubleshooting

시스템 장애 분석 실습: OOM Crash, CPU Spike, Deadlock 세 가지 장애 유형을 Docker 환경에서 재현하고 근본 원인을 분석해 GitHub Issue 형태의 기술 리포트로 정리.

## 빠른 시작

```bash
cd ~/dev/codyssey/b4-2

# 1. 이미지 빌드 (최초 1회)
./run-docker.sh build

# 2. 장애 시나리오 실행
./run-docker.sh oom-100      # OOM Crash 재현 (MEMORY_LIMIT=100)
./run-docker.sh oom-300      # OOM 복구 검증 (MEMORY_LIMIT=300)
./run-docker.sh cpu-10       # CPU Spike (CPU_MAX_OCCUPY=10%)
./run-docker.sh cpu-30       # CPU 안정 (CPU_MAX_OCCUPY=30%)
./run-docker.sh deadlock     # Deadlock 재현 (MULTI_THREAD_ENABLE=1, Ctrl+C로 중단)
./run-docker.sh no-deadlock  # Deadlock 회피 (MULTI_THREAD_ENABLE=0)

# 3. 결과 확인
ls logs/           # 테스트 로그 생성됨 (agent_app.log)
ls logs/monitor/   # 시나리오별 모니터링 CSV 자동 생성
cat reports/01-oom-crash-report.md
cat reports/02-cpu-spike-report.md
cat reports/03-deadlock-report.md
```

## 실행 명령어

```bash
./run-docker.sh <command>

Commands:
  build           Docker 이미지 빌드
  oom-100         OOM Crash 재현 (장애)
  oom-300         OOM 복구 검증 (조치)
  cpu-10          CPU Spike (10% - 빈번한 쿨다운)
  cpu-30          CPU 안정 (30% - 정상)
  deadlock        Deadlock 재현 (Hang 발생, Ctrl+C)
  no-deadlock     Deadlock 회피 (정상 동작)
  shell           컨테이너 내부 쉘 진입
  monitor         모니터 컨테이너 실행 (수동 모니터링용)
  logs [svc]      로그 실시간 확인
  down            컨테이너 정리
```

## 프로젝트 구조

```
b4-2/
├── agent-leak-app          # 테스트 대상 바이너리
├── Dockerfile              # Ubuntu 26.04, non-root(agentuser)
├── docker-compose.yml      # 8개 서비스 정의
├── monitor.sh              # 시스템 관제 스크립트 (/proc 파싱, CSV 출력)
├── run-docker.sh           # 테스트 실행 헬퍼
├── agent_home/             # 실행 필수 디렉터리 (컨테이너와 공유)
│   ├── api_keys/secret.key # agent_api_key_test
│   ├── upload_files/
│   └── logs/               # 앱 로그 (agent_app.log)
├── logs/                   # 호스트 공유 로그 디렉터리
│   └── monitor/            # 시나리오별 모니터링 CSV (자동 생성)
└── reports/                # GitHub Issue 형태 기술 리포트
    ├── 01-oom-crash-report.md
    ├── 02-cpu-spike-report.md
    └── 03-deadlock-report.md
```

## 장애 분석 요약

| 시나리오 | 설정 | 현상 | 원인 | 조치 |
|----------|------|------|------|------|
| **OOM Crash** | `MEMORY_LIMIT=100` | 12초 후 Self-terminate | MemoryGuard 임계값 미달 | `MEMORY_LIMIT=300`으로 상향 → 캐시 플러시로 복구 |
| **CPU Spike** | `CPU_MAX_OCCUPY=10` | 빈번한 쿨다운 (15초 주기) | Watchdog 임계값 초과 | `CPU_MAX_OCCUPY=30/50`으로 상향 → 쿨다운 빈도 감소 |
| **Deadlock** | `MULTI_THREAD_ENABLE=1` | Hang (BLOCKED 무한 대기) | 4 Coffman 조건 모두 충족 | `MULTI_THREAD_ENABLE=0` → 순차 실행으로 회피 |

## 모니터링 스크립트

```bash
# 컨테이너 내부에서 사용 (자동 파일명/경로 지원)
./monitor.sh <PID> [interval_sec] [output.csv]

# PID 자동 조회 후 실행 예시
docker exec -it cpu-test-30 bash
./monitor.sh $(pgrep -f agent-leak-app) 1
# → logs/monitor/cpu-30_YYYYMMDD_HHMMSS.csv 자동 생성 (호스트 동기화)

# 수동 파일명 지정
./monitor.sh 1234 1 /app/monitor/custom_name.csv

# 출력 컬럼: timestamp,pid,rss_kb,rss_mb,cpu_percent,state,command
# Ctrl+C 시 요약 통계 출력 (min/max/avg/count)
```

### 자동 파일명 규칙
| 환경변수 `MONITOR_SCENARIO` | 생성 파일명 예시 |
|----------------------------|------------------|
| `cpu-30` | `cpu-30_20261218_143000.csv` |
| `oom-100` | `oom-100_20261218_143000.csv` |
| `deadlock` | `deadlock_20261218_143000.csv` |
| 미설정 시 | 컨테이너 호스트명 기반 추론 |

> **Mac/Docker Desktop 사용 시**: `stdbuf -oL -eL`로 언버퍼링 실행, `sync`로 강제 플러시 적용됨

## 환경 변수

| 변수 | 기본값 | 설명 |
|------|--------|------|
| `AGENT_HOME` | `/app/agent_home` | 작업 디렉터리 |
| `AGENT_PORT` | `15034` | 리스닝 포트 |
| `MEMORY_LIMIT` | `100~512` | 메모리 제한 (MB) |
| `CPU_MAX_OCCUPY` | `10~100` | CPU 제한 (%) |
| `MULTI_THREAD_ENABLE` | `0/1` | 멀티스레드 활성화 |
| `MONITOR_SCENARIO` | (자동) | 모니터링 파일명 접두사 (예: `cpu-30`, `oom-100`) |

## Mac / Docker Desktop 호환성

| 이슈 | 원인 | 적용된 해결 |
|------|------|-------------|
| 실시간 로그 저장 안 됨 | virtiofs/gRPC FUSE 버퍼링 | `stdbuf -oL -eL` (언버퍼링) + `sync` (강제 플러시) |
| 앱 로그 지연 | stdout 버퍼링 | `stdbuf`로 줄 버퍼링 강제 |
| 모니터 CSV 지연 | 파일 쓰기 버퍼링 | `monitor.sh`에 `sync` 추가 |

> **권장**: Mac에서 실시간 확인 필요 시 컨테이너 내부 `tail -f` 사용
```bash
docker exec -it cpu-test-30 tail -f /app/agent_home/logs/agent_app.log
docker exec -it cpu-test-30 tail -f /app/monitor/cpu-30_*.csv
```

## 요구 사항

- Docker / Docker Compose
- Ubuntu 26.04 호스트 (또는 호환 Linux)
- sudo 권한 (Docker 소켓 접근)


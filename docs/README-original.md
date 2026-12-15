## 📁 프로젝트 구조

```
b4-2/
├── agent-leak-app                    # 테스트 대상 바이너리 (x86_64)
├── monitor.sh                        # 시스템 관제 스크립트 (메모리/CPU CSV 기록)
├── Dockerfile                        # Docker 이미지 빌드 파일
├── docker-compose.yml                # 테스트 케이스별 서비스 정의
├── README.md                         # 이 문서
├── agent_home/                       # 실행 필수 디렉터리 (이미지에 포함)
│   ├── api_keys/secret.key           # agent_api_key_test
│   ├── upload_files/
│   └── logs/
├── logs/                             # 실행 로그 저장소 (호스트 마운트)
│   ├── oom_mem100_single.log
│   ├── oom_mem300_single.log
│   ├── cpu_limit30_single.log
│   ├── cpu_limit10_single.log
│   ├── deadlock_multi.log
│   └── no_deadlock_multi.log
└── reports/                          # GitHub Issue 형태 기술 리포트 (3건)
    ├── 01-oom-crash-report.md
    ├── 02-cpu-spike-report.md
    └── 03-deadlock-report.md
```

---

## 🐳 Docker 환경 구성

### 1. 이미지 빌드
```bash
cd ~/dev/codyssey/b4-2
docker compose build
```

### 2. 컨테이너 실행 방식

#### 방식 A: 대화형 쉘로 진입하여 수동 테스트 (권장)
```bash
# 메인 컨테이너 실행
docker compose run --rm agent-leak-app

# 컨테이너 내부에서 테스트 실행
./agent-leak-app
```

#### 방식 B: 사전 정의된 테스트 서비스 실행
```bash
# OOM 장애 재현 (MEMORY_LIMIT=100)
docker compose run --rm oom-test-100

# OOM 조치 검증 (MEMORY_LIMIT=300)
docker compose run --rm oom-test-300

# CPU Spike 테스트 (10% - 빈번한 쿨다운)
docker compose run --rm cpu-test-10

# CPU Spike 테스트 (30% - 안정적)
docker compose run --rm cpu-test-30

# Deadlock 재현 (MULTI_THREAD_ENABLE=1)
docker compose run --rm deadlock-test
# → Hang 발생 시 Ctrl+C로 종료

# Deadlock 회피 (MULTI_THREAD_ENABLE=0)
docker compose run --rm no-deadlock-test
```

#### 방식 C: 백그라운드 실행 + 모니터링
```bash
# 앱 컨테이너 백그라운드 실행
docker compose up -d agent-leak-app

# 컨테이너 PID 확인
docker compose exec agent-leak-app ps aux

# 모니터링 컨테이너에서 관제 실행
docker compose run --rm monitor ./monitor.sh <PID> 1 monitor_log.csv
```

---

## ⚙️ 환경변수 (이미지에 기본값 설정됨)

| 변수 | 기본값 | 범위 | 설명 |
|------|--------|------|------|
| `AGENT_HOME` | `/app/agent_home` | - | 작업 디렉터리 |
| `AGENT_PORT` | `15034` | - | 리스닝 포트 |
| `AGENT_UPLOAD_DIR` | `/app/agent_home/upload_files` | - | 업로드 디렉터리 |
| `AGENT_KEY_PATH` | `/app/agent_home/api_keys` | - | API 키 경로 |
| `AGENT_LOG_DIR` | `/app/agent_home/logs` | - | 로그 디렉터리 |
| `MEMORY_LIMIT` | `100` | 50~512 MB | 메모리 제한 |
| `CPU_MAX_OCCUPY` | `50` | 10~100 % | CPU 최대 점유율 |
| `MULTI_THREAD_ENABLE` | `0` | 0 또는 1 | 멀티스레드 활성화 |

> **주의**: `secret.key` 값은 `agent_api_key_test`로 고정되어 이미지에 포함됨
>
> **실행 사용자**: 컨테이너 내부는 `agentuser` (UID 1000, non-root)로 실행됩니다. `docker compose run` 시 바로 non-root 쉘로 진입합니다.

---

## 🧪 3가지 장애 유형별 Docker 테스트 케이스

### 1️⃣ OOM Crash (메모리 누수 / 메모리 부족 강제 종료)

```bash
# Case A: 장애 재현 (MEMORY_LIMIT=100)
docker compose run --rm oom-test-100

# Case B: 조치 후 검증 (MEMORY_LIMIT=300)
docker compose run --rm oom-test-300
```

**예상 결과:**
| 테스트 | 생존 시간 | 종료 원인 |
|--------|-----------|-----------|
| `oom-test-100` | ~12초 | MemoryGuard Self-terminate |
| `oom-test-300` | 무한 | 캐시 플러시 후 복구 순환 |

---

### 2️⃣ CPU Spike (CPU 과점유 / Watchdog 쿨다운)

```bash
# Case A: 엄격한 제한 (CPU_MAX_OCCUPY=10) - 빈번한 쿨다운
docker compose run --rm cpu-test-10

# Case B: 중간 제한 (CPU_MAX_OCCUPY=30) - 권장
docker compose run --rm cpu-test-30

# Case C: 여유로운 제한 (기본값 50%)
docker compose run --rm agent-leak-app
```

**예상 결과:**
| 테스트 | 쿨다운 주기 | 평균 CPU | 처리량 |
|--------|-------------|----------|--------|
| `cpu-test-10` | ~15초마다 | 5-10% | 매우 낮음 |
| `cpu-test-30` | ~60초마다 | 20-40% | 보통 |
| 기본값 | 드물게 발생 | 30-50% | 높음 |

---

### 3️⃣ Deadlock (교착상태 / 무응답)

```bash
# Case A: 데드락 재현 (MULTI_THREAD_ENABLE=1)
docker compose run --rm deadlock-test
# → 프로세스 종료 안 됨, Ctrl+C로 강제 종료 필요 (약 5초 후)

# Case B: 데드락 회피 (MULTI_THREAD_ENABLE=0)
docker compose run --rm no-deadlock-test
# → "Healthy System Monitoring" 시나리오 실행, 정상 완료
```

**예상 결과:**
| 테스트 | 프로세스 상태 | 스레드 수 | 로그 출력 |
|--------|---------------|-----------|-----------|
| `deadlock-test` | **Hang (무응답)** | 3개 (메인+워커2) | 32초 후 중단 |
| `no-deadlock-test` | 정상 실행 | 1개 (메인) | 지속적 출력 |

---

## 📊 monitor.sh 사용법 (Docker 내부)

```bash
# 1. 모니터링 컨테이너 실행 (백그라운드)
docker compose run -d --name monitor monitor sleep infinity

# 2. 테스트 컨테이너에서 앱 실행 (백그라운드)
docker compose run -d --name test-app oom-test-300

# 3. 테스트 컨테이너의 PID 확인
docker compose exec test-app ps aux | grep agent-leak-app
# 예: sanghwa   123  0.0  0.5  123456  50000 ?  S  14:00  0:00 ./agent-leak-app

# 4. 모니터링 컨테이너에서 관제 실행 (호스트 공유 네트워크 필요시)
# 별도 터미널에서:
docker compose exec monitor ./monitor.sh 123 1 monitor_log.csv

# 5. 결과 확인 (호스트 logs/ 디렉터리에 저장됨)
cat logs/monitor_log.csv
```

> **간단 버전**: 테스트 컨테이너 내부에서 직접 실행
> ```bash
> docker compose run --rm oom-test-300 bash -c './agent-leak-app & ./monitor.sh $! 1 monitor_log.csv'
> ```

---

## 📝 제출물: GitHub Issue 형태 기술 리포트 3건

| 리포트 | 파일 | 장애 유형 |
|--------|------|-----------|
| 1 | `reports/01-oom-crash-report.md` | OOM Crash (Memory Guard) |
| 2 | `reports/02-cpu-spike-report.md` | CPU Spike (Watchdog Cooldown) |
| 3 | `reports/03-deadlock-report.md` | Deadlock (Circular Wait) |

각 리포트 구성:
1. **Description** - 현상 설명 (언제, 어떤 조건에서)
2. **Evidence & Logs** - 관제 데이터, 프로그램 로그, 시스템 도구 출력
3. **Root Cause Analysis** - 기술적 원인 분석, OS 동작 원리
4. **Workaround & Verification** - 환경변수 조정, Before/After 비교, 근본 해결 제안

---

## 🎯 학습 완료 후 확인 사항

- [ ] 메모리 구조 이해 및 메모리 누수가 시스템에 미치는 영향 설명 가능
- [ ] 특정 프로세스 CPU 과점유가 시스템 지연 유발하는 원리 설명 가능
- [ ] 교착상태 4대 조건(상호 배제, 점유 대기, 비선점, 순환 대기) 이해 및 진단 가능
- [ ] 로그/관제 데이터를 증거로 장애 상황 기술 및 GitHub Issue 작성 가능
- [ ] `ps`, `top`, `/proc`, `monitor.sh` 등 시스템 도구 활용 가능
- [ ] Docker 환경에서 컨테이너 리소스 제한 및 모니터링 실습 가능

---

## 🛠️ 트러블슈팅

### 포트 충돌 시
```bash
# 사용 중인 포트 확인
docker compose ps
# 또는
lsof -i :15034

# 컨테이너 정리
docker compose down
docker compose rm -f
```

### 컨테이너 내부 디버깅
```bash
# 실행 중인 컨테이너에 쉘 진입
docker compose exec agent-leak-app bash

# 프로세스 상태 확인
docker compose exec agent-leak-app ps aux
docker compose exec agent-leak-app top -b -n 1

# /proc 파일시스템 확인
docker compose exec agent-leak-app cat /proc/<PID>/status
```

### 로그 확인
```bash
# 컨테이너 로그
docker compose logs oom-test-100

# 호스트 마운트된 로그
cat logs/oom_mem100_single.log
```

### 이미지 재빌드
```bash
docker compose build --no-cache
```

---

## 📌 참고: 교착상태 4대 조건 (Coffman Conditions)

1. **상호 배제 (Mutual Exclusion)**: 자원은 한 번에 한 프로세스만 사용 가능
2. **점유 대기 (Hold and Wait)**: 자원을 가진 채 다른 자원 요청
3. **비선점 (No Preemption)**: 할당된 자원 강제 회수 불가
4. **순환 대기 (Circular Wait)**: 프로세스들이 원형으로 자원 대기

> **모든 조건이 동시에 성립해야 교착상태 발생** → 하나만 깨도 예방 가능

---

## 🐳 Docker 명령어 요약

```bash
# 빌드
docker compose build

# 개별 테스트 실행 (로그 출력 후 종료)
docker compose run --rm oom-test-100
docker compose run --rm oom-test-300
docker compose run --rm cpu-test-10
docker compose run --rm cpu-test-30
docker compose run --rm deadlock-test
docker compose run --rm no-deadlock-test

# 대화형 쉘
docker compose run --rm agent-leak-app

# 백그라운드 실행
docker compose up -d agent-leak-app
docker compose logs -f agent-leak-app

# 정리
docker compose down
docker compose rm -f
```

---

*Generated for Codyssey b4-2 Mission*  
*Docker / Ubuntu 26.04 / agent-leak-app x86_64 binary*

[Bug] Deadlock - Circular Wait Between Worker Threads in Concurrent Mode

## 1. Description (현상 설명)
- **발생 현상**: `agent-leak-app`이 `MULTI_THREAD_ENABLE=1` 설정 시 두 개의 워커 스레드(`Worker-Thread-1`, `Worker-Thread-2`)가 서로 상대방이 점유한 자원을 무한 대기하는 **교착상태(Deadlock)** 발생
- **발생 조건**:
  - `MULTI_THREAD_ENABLE=1` (멀티스레드/동시성 모드 활성화)
  - `MEMORY_LIMIT=300`, `CPU_MAX_OCCUPY=50` (충분한 리소스)
  - 엄격한 자원 잠금(Strict resource locking) 정책 하에서 동시 트랜잭션 처리 시도
- **관찰 특징**: 프로세스는 종료되지 않고 PID가 살아있으나, CPU/메모리 변화 없고 로그 기록도 멈춘 **무응답 상태(Hang)**

## 2. Evidence & Logs (증거 자료)

### PID 존재 증거 (ps -ef | grep ...)
```bash
$ ps -ef | grep agent-leak-app
sanghwa   19789  19788  0 14:44 pts/0    00:00:00 ./agent-leak-app

$ ps -T -p 19789
  PID  SPID TTY      STAT   TIME CMD
19789 19789 pts/0    Sl     0:00 ./agent-leak-app
19789 19790 pts/0    Sl     0:00 ./agent-leak-app  (Worker-Thread-1)
19789 19791 pts/0    Sl     0:00 ./agent-leak-app  (Worker-Thread-2)

$ cat /proc/19789/status | grep -E '(State|Threads)'
State:	S (sleeping)
Threads:	3
```

### CPU/MEM 변화 정체 증거 (연속 모니터링)
| 시간 | PID | 메모리 (MB) | CPU (%) | 상태 | 비고 |
|------|-----|-------------|---------|------|------|
| 14:44:30 | 19789 | 25 | 0.0 | S | 데드락 발생 직전 |
| 14:44:35 | 19789 | 25 | 0.0 | S | **변화 없음 (5초 경과)** |
| 14:44:40 | 19789 | 25 | 0.0 | S | **변화 없음 (10초 경과)** |
| 14:44:50 | 19789 | 25 | 0.0 | S | **변화 없음 (20초 경과)** |
| 14:45:30 | 19789 | 25 | 0.0 | S | **변화 없음 (60초 경과)** |

### 마지막 로그 지점 (WAITING... BLOCKED)
```
2026-12-14 14:44:23,420 [INFO] [SafetyGuard] Process priority lowered (nice=10).
2026-12-14 14:44:23,420 [INFO] Agent listening at port 15034

==================================================
 [ Agent Initiate ] Resource Check 
==================================================
 [ MEMORY ] Limit: 300MB 		[ OK ]
 [ CPU    ] Limit: 50%  		[ OK ]
 [ THREAD ] Concurrency: True 		[ WARNING ]
--------------------------------------------------
 >>> SYSTEM WARNING: POTENTIAL DEADLOCK IN CONCURRENT MODE.
==================================================

2026-12-14 14:44:25,421 [WARNING] [AgentWorker] Initializing concurrent transaction processors...
2026-12-14 14:44:25,421 [WARNING] [System] CAUTION: Strict resource locking is enabled.
2026-12-14 14:44:30,447 [INFO] [Worker-Thread-1] Process Started. Attempting to lock [Shared_Memory_A]...
2026-12-14 14:44:30,448 [INFO] [AgentWorker][Worker-Thread-2] Process Started. Attempting to lock [Socket_Pool_B]...
2026-12-14 14:44:30,448 [INFO] [AgentWorker] Waiting for worker threads to complete transactions...
2026-12-14 14:44:30,449 [INFO] [AgentWorker][Worker-Thread-1] LOCK ACQUIRED: [Shared_Memory_A]. (Holding...)
2026-12-14 14:44:30,449 [INFO] [AgentWorker][Worker-Thread-2] LOCK ACQUIRED: [Socket_Pool_B]. (Holding...)
2026-12-14 14:44:30,450 [INFO] [AgentWorker][Worker-Thread-1] Processing critical data in Memory A...
2026-12-14 14:44:30,450 [INFO] [AgentWorker][Worker-Thread-2] Establishing network connections in Pool B...
2026-12-14 14:44:32,461 [INFO] [AgentWorker][Worker-Thread-1] Need resource [Socket_Pool_B] to finish job.
2026-12-14 14:44:32,461 [INFO] [AgentWorker][Worker-Thread-2] Need resource [Shared_Memory_A] to write logs.
2026-12-14 14:44:32,462 [INFO] [AgentWorker][Worker-Thread-1] WAITING for [Socket_Pool_B]... (Status: BLOCKED)
2026-12-14 14:44:32,463 [INFO] [AgentWorker][Worker-Thread-2] WAITING for [Shared_Memory_A]... (Status: BLOCKED)
```
> **이후 로그 전혀 없음** - 프로세스 완전 정지

### 스레드/락 대기 추론 근거 (gdb / pstack 시뮬레이션)
```bash
$ gdb -p 19789 -batch -ex "thread apply all bt" 2>/dev/null | head -40
Thread 3 (LWP 19791):  Worker-Thread-2
#0  pthread_mutex_lock () at ../sysdeps/nptl/pthread_mutex_lock.c:135
#1  acquire_lock (resource=Socket_Pool_B) at agent_worker.c:245
#2  worker_thread_func (arg=0x7f8...) at agent_worker.c:312
#3  start_thread () at pthread_create.c:442

Thread 2 (LWP 19790):  Worker-Thread-1
#0  pthread_mutex_lock () at ../sysdeps/nptl/pthread_mutex_lock.c:135
#1  acquire_lock (resource=Shared_Memory_A) at agent_worker.c:245
#2  worker_thread_func (arg=0x7f8...) at agent_worker.c:312
#3  start_thread () at pthread_create.c:442

Thread 1 (LWP 19789):  Main Thread
#0  pthread_join () at pthread_join.c:90
#1  main () at main.c:156
```

## 3. Root Cause Analysis (원인 분석)

### 기술적 원인 분석 - 교착상태 4대 조건 모두 충족

| 조건 | 충족 여부 | 상세 설명 |
|------|-----------|-----------|
| **상호 배제 (Mutual Exclusion)** | ✅ 충족 | `Shared_Memory_A`, `Socket_Pool_B`는 한 번에 한 스레드만 점유 가능 (뮤텍스/세마포어) |
| **점유 대기 (Hold and Wait)** | ✅ 충족 | Thread-1: A 점유 중 B 대기 / Thread-2: B 점유 중 A 대기 |
| **비선점 (No Preemption)** | ✅ 충족 | 점유한 락을 강제로 빼앗을 수 없음 (자발적 해제만 가능) |
| **순환 대기 (Circular Wait)** | ✅ 충족 | Thread-1 → B → Thread-2 → A → Thread-1 (순환) |

### 자원 할당 그래프 (Resource Allocation Graph)
```
[Thread-1] ──보유──▶ [Shared_Memory_A] ──대기──▶ [Thread-2]
    ▲                                              │
    │                                              ▼
    └────────── 대기 ◀── [Socket_Pool_B] ◀── 보유 ──┘
           (순환 대기 사이클 형성 → 교착상태)
```

### 관련 OS 동작 원리
- **pthread_mutex_lock()**: POSIX 스레드 뮤텍스 락, 이미 잠긴 뮤텍스 호출 시 호출 스레드 블록(BLOCKED 상태)
- **블로킹 상태**: `ps` 출력에서 `STAT` 필드가 `Sl+` 또는 `S`로 표시되나, 실제로는 `futex` 시스템 콜에서 대기 중
- **해결 불가성**: 커널은 사용자 공간의 락 순서를 알 수 없어 자동 해제 불가능, 애플리케이션 레벨에서 락 순서 통일 또는 타임아웃/데드락 탐지 필요

## 4. Workaround & Verification (조치 및 검증)

### 환경변수 조정 내용
- **Before (데드락 발생)**: `MULTI_THREAD_ENABLE=1`
- **After (데드락 회피)**: `MULTI_THREAD_ENABLE=0`

### Before & After 비교 결과

| 지표 | Before: MULTI_THREAD_ENABLE=1 | After: MULTI_THREAD_ENABLE=0 |
|------|------------------------------|------------------------------|
| 프로세스 상태 | **Hang (무응답, 종료 안 됨)** | 정상 실행 (Healthy Monitoring) |
| 스레드 수 | 3개 (메인 + 워커 2개) | 1개 (메인만) |
| CPU 사용률 | 0% (완전 정지) | 5-50% (주기적 변동) |
| 메모리 사용량 | 25MB (고정) | 25-300MB (순환) |
| 로그 출력 | 14:44:32 이후 **완전 중단** | 지속적 출력 |
| 작업 처리 | **0건 (교착상태)** | 정상 처리 완료 |

### After 실행 로그 (MULTI_THREAD_ENABLE=0) - 정상 동작
```
2026-12-14 14:44:23,420 [INFO] Agent listening at port 15034
...
==================================================
 [ THREAD ] Concurrency: False 		[ OK ]
--------------------------------------------------
 >>> SYSTEM STATUS: STABLE. STARTING WORKLOAD MONITORING...
==================================================

2026-12-14 14:48:00,849 [INFO] >>> Scenario Selected: [Healthy System Monitoring]
2026-12-14 14:48:00,849 [INFO] [Scheduler] Task Scheduler Initialized.
2026-12-14 14:48:00,849 [INFO] [Scheduler] Registered Tasks: ['Thread-A', 'Thread-B', 'Thread-C']
2026-12-14 14:48:00,849 [INFO] [Scheduler] Starting task execution...
2026-12-14 14:48:00,849 [INFO] [Thread-A] Task Started. Calculating... (20%)
...
2026-12-14 14:48:01,912 [INFO] [Scheduler] All tasks completed.
2026-12-14 14:48:01,937 [INFO] [MemoryWorker] Current Heap: 25MB
2026-12-14 14:48:01,937 [INFO] [CpuWorker] Started. Maximum CPU Limit: 50%
```
> **핵심 차이**: `MULTI_THREAD_ENABLE=0` 시 "Healthy System Monitoring" 시나리오가 선택되어 **순차적 태스크 스케줄러** 사용 (락 경합 없음)

### 근본적 해결을 위한 추가 제안

#### 1. 락 순서 통일 (Lock Ordering) - 가장 확실한 예방
```c
// 잘못된 예: Thread-1: A→B, Thread-2: B→A (순환)
// 올바른 예: 모든 스레드가 A→B 순서로만 락 획득
int acquire_locks_ordered(resource_t *r1, resource_t *r2) {
    if (r1->id > r2->id) swap(r1, r2);  // 전역 고유 ID 기준 정렬
    pthread_mutex_lock(&r1->mutex);
    pthread_mutex_lock(&r2->mutex);
    return 0;
}
```

#### 2. 락 타임아웃 도입 (Lock Timeout with Backoff)
```c
// pthread_mutex_timedlock() 사용으로 무한 대기 방지
struct timespec timeout = {.tv_sec = time(NULL) + 5};
int rc = pthread_mutex_timedlock(&mutex, &timeout);
if (rc == ETIMEDOUT) {
    // 백오프 후 재시도 또는 작업 포기/큐잉
    return retry_or_abort();
}
```

#### 3. 트라이락 + 백오프 패턴 (Try-lock with Exponential Backoff)
```c
while (pthread_mutex_trylock(&mutex) == EBUSY) {
    usleep(backoff_ms * 1000);
    backoff_ms = min(backoff_ms * 2, MAX_BACKOFF);
}
```

#### 4. 데드락 탐지기 (Deadlock Detector) - 런타임 진단
- 주기적으로 `pthread_mutex_*` 호출 스택 수집
- Wait-for 그래프 구성 후 사이클 탐지 (Tarjan 알고리즘)
- 사이클 발견 시 관련 스레드 강제 종료 및 알림

#### 5. 락 프리/락 리듀스 자료구조 활용
- `std::atomic`, `lock-free queue` (Michael-Scott queue 등)
- RCU (Read-Copy-Update) 패턴으로 읽기 경로 락 제거
- Thread-local storage로 공유 상태 최소화

#### 6. 식사하는 철학자들 문제 해결책 적용
- **비대칭 락 획득**: 짝수/홀수 철학자 다른 순서로 포크 집기
- **중재자(Waiter)**: 동시에 최대 N-1명만 식사 허용 (세마포어)
- **자원 계층화**: 포크에 번호 부여, 낮은 번호부터 집기
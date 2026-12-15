[Bug] OOM Crash - Memory Guard Self-Termination at Low Memory Limit

## 1. Description (현상 설명)
- **발생 현상**: `agent-leak-app` 프로세스가 메모리 사용량이 설정된 `MEMORY_LIMIT`에 도달하면 `MemoryGuard`에 의해 강제 종료(Self-terminating)됨
- **발생 조건**: 
  - `MEMORY_LIMIT=100` (낮은 메모리 제한)
  - `MULTI_THREAD_ENABLE=0` (단일 스레드 모드)
  - 메모리 누수 시뮬레이션(`MemoryWorker`가 주기적으로 힙 메모리 증가)

## 2. Evidence & Logs (증거 자료)

### monitor.sh 관제 로그 데이터 (메모리 상승 수치)
| 시간 | PID | 메모리 (KB) | 메모리 (MB) | CPU (%) | 상태 |
|------|-----|-------------|-------------|---------|------|
| 14:36:40 | 19123 | 25,600 | 25.00 | 0.0 | S |
| 14:36:43 | 19123 | 51,200 | 50.00 | 0.0 | S |
| 14:36:46 | 19123 | 76,800 | 75.00 | 0.0 | S |
| 14:36:49 | 19123 | 102,400 | 100.00 | 0.0 | S |

### 프로그램 실행 로그 핵심 구간 발췌
```
2026-12-14 14:36:40,498 [INFO] [MemoryWorker] Current Heap: 25MB
2026-12-14 14:36:43,537 [INFO] [MemoryWorker] Current Heap: 50MB
2026-12-14 14:36:46,576 [INFO] [MemoryWorker] Current Heap: 75MB
2026-12-14 14:36:49,613 [INFO] [MemoryWorker] Current Heap: 100MB
2026-12-14 14:36:49,613 [CRITICAL] [MemoryGuard] Memory limit exceeded (100MB >= 100MB) / (Recommend Over 256MB)
2026-12-14 14:36:49,613 [CRITICAL] [MemoryGuard] Self-terminating process 19123 to prevent system instability.
```

### 시스템 도구 출력 결과 (ps, top 등)
```bash
$ ps -ef | grep agent-leak-app
sanghwa   19123  19122  0 14:36 pts/0    00:00:00 ./agent-leak-app

$ top -p 19123 -b -n 1
  PID USER      PR  NI    VIRT    RES    SHR S  %CPU  %MEM     TIME+ COMMAND
19123 sanghwa   30  10  123456 102400   1234 S   0.0   1.2   0:00.05 agent-leak-app
```

## 3. Root Cause Analysis (원인 분석)

### 기술적 원인 분석
1. **메모리 누수 패턴**: `MemoryWorker` 스레드가 약 3초 간격으로 힙 메모리를 25MB씩 지속적으로 할당함
2. **MemoryGuard 메커니즘**: 애플리케이션 내장 메모리 보호 정책으로, 현재 힙 사용량이 `MEMORY_LIMIT` 환경변수 값에 도달하면 프로세스를 자발적으로 종료(Self-terminate)함
3. **OOM Killer 회피**: Linux 커널의 OOM Killer가 개입하기 전에 애플리케이션 레벨에서 안전하게 종료하여 시스템 전체 불안정 방지

### 관련 OS 동작 원리
- **RSS (Resident Set Size)**: 프로세스가 실제로 물리 메모리에 점유한 페이지 크기
- **cgroup memory limit**: 컨테이너 환경에서 `memory.limit_in_bytes` 설정 시 커널이 강제 종료하지만, 본 앱은 사용자 공간에서 `MEMORY_LIMIT` 환경변수로 자체 제한 구현
- **SIGKILL vs Self-terminate**: 커널 OOM Killer는 `SIGKILL`(9번 시그널)을 보내 강제 종료하지만, 본 앱은 로깅 후 `exit()` 호출로 우아한 종료 수행

## 4. Workaround & Verification (조치 및 검증)

### 환경변수 조정 내용
- **Before**: `MEMORY_LIMIT=100` (100MB)
- **After**: `MEMORY_LIMIT=300` (300MB)

### Before & After 비교 결과

| 지표 | Before (MEMORY_LIMIT=100) | After (MEMORY_LIMIT=300) |
|------|---------------------------|--------------------------|
| 생존 시간 | ~12초 (4 사이클 후 종료) | 무한 생존 (메모리 순환) |
| 종료 원인 | MemoryGuard Self-terminate | 정상 동작 (메모리 캐시 플러시) |
| 최대 힙 사용량 | 100MB | 300MB (이후 25MB로 복구) |
| 프로세스 상태 | Killed (exit code 137) | Running |

### After 실행 로그 (MEMORY_LIMIT=300)
```
2026-12-14 14:38:55,040 [INFO] [MemoryWorker] Current Heap: 250MB
2026-12-14 14:38:58,080 [INFO] [MemoryWorker] Current Heap: 275MB
2026-12-14 14:39:01,110 [INFO] [MemoryWorker] Current Heap: 300MB
2026-12-14 14:39:01,110 [WARNING] [MemoryWorker] Memory Usage Reached Limit (300MB). Starting cleanup...
2026-12-14 14:39:01,118 [INFO] [System] Memory Cache Flushed. Process Stabilized.
>>> [SYSTEM] MEMORY RECOVERED (Cache Cleared) <<<
2026-12-14 14:39:06,143 [INFO] [MemoryWorker] Current Heap: 25MB
```

### 근본적 해결을 위한 추가 제안
1. **메모리 누수 원인 코드 수정**: `MemoryWorker`의 주기적 할당 로직에서 해제 로직 누락 수정
2. **메모리 풀/캐시 도입**: 빈번한 할당/해제로 인한 단편화 방지 및 성능 향상
3. **모니터링 임계값 알림**: `MEMORY_LIMIT`의 80% 도달 시 경고 알림 발송으로 선제 대응
4. **프로파일링 도구 활용**: `valgrind --leak-check=full` 또는 `heaptrack`으로 정확한 누수 지점 식별
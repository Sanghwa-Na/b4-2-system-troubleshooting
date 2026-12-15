[Bug] CPU Spike - Watchdog Cooldown Triggered by CPU Limit Exceeded

## 1. Description (현상 설명)
- **발생 현상**: `agent-leak-app` 프로세스의 CPU 사용률이 설정된 `CPU_MAX_OCCUPY` 임계값에 도달하면 `Watchdog` 메커니즘이 작동하여 CPU 부하를 강제로 낮추는 쿨다운(Cooldown) 모드 진입
- **발생 조건**:
  - `CPU_MAX_OCCUPY=30` (30% CPU 제한)
  - `MEMORY_LIMIT=300` (충분한 메모리)
  - `MULTI_THREAD_ENABLE=0` (단일 스레드 모드)
  - `CpuWorker`가 주기적으로 CPU 부하를 증가시키는 워크로드 시뮬레이션

## 2. Evidence & Logs (증거 자료)

### 관제 데이터 (CPU 사용률 급상승 구간)
| 시간 | PID | 메모리 (MB) | CPU (%) | 상태 | 비고 |
|------|-----|-------------|---------|------|------|
| 14:39:41 | 19456 | 25 | 5.00 | S | 초기 상태 |
| 14:39:51 | 19456 | 100 | 25.84 | S | 임계값 접근 |
| 14:39:54 | 19456 | 125 | 26.57 | S | 임계값 근접 |
| 14:39:56 | 19456 | 150 | **30.00** | S | **Peak reached - 쿨다운 시작** |
| 14:39:57 | 19456 | 150 | 30.00 | S | 쿨다운 유지 |
| 14:40:00 | 19456 | 175 | 24.05 | S | 쿨다운 중 부하 감소 |
| 14:40:18 | 19456 | 25 | 5.00 | S | **Cooldown complete - 정상 복구** |

### 프로그램 실행 로그 핵심 구간 발췌
```
2026-12-14 14:39:41,938 [INFO] [CpuWorker] Started. Maximum CPU Limit: 30%
2026-12-14 14:39:41,938 [INFO] [CpuWorker] Current Load: 5.00%
2026-12-14 14:39:51,278 [INFO] [CpuWorker] Current Load: 25.84%
2026-12-14 14:39:54,394 [INFO] [CpuWorker] Current Load: 26.57%
2026-12-14 14:39:56,506 [INFO] [CpuWorker] Peak reached (30.00%). Starting cooldown...
2026-12-14 14:39:57,512 [INFO] [CpuWorker] Current Load: 30.00%
2026-12-14 14:40:00,628 [INFO] [CpuWorker] Current Load: 24.05%
2026-12-14 14:40:13,092 [INFO] [CpuWorker] Current Load: 19.14%
2026-12-14 14:40:18,320 [INFO] [CpuWorker] Cooldown complete (5.00%). Resuming load increase...
```

### 시스템 도구 출력 결과 (ps, top 등)
```bash
$ ps -eo pid,pcpu,pmem,cmd -p 19456
  PID %CPU %MEM CMD
19456 29.8  1.5 ./agent-leak-app

$ top -p 19456 -b -n 3 -d 1
  PID USER      PR  NI    VIRT    RES    SHR S  %CPU  %MEM     TIME+ COMMAND
19456 sanghwa   30  10  234567 153600   1234 S  30.0   1.8   0:15.23 agent-leak-app
19456 sanghwa   30  10  234567 153600   1234 S  24.0   1.8   0:15.47 agent-leak-app
19456 sanghwa   30  10  234567 153600   1234 S  19.1   1.8   0:15.66 agent-leak-app
```

## 3. Root Cause Analysis (원인 분석)

### 기술적 원인 분석
1. **CpuWorker 부하 생성 메커니즘**: `CpuWorker` 스레드가 의도적으로 CPU 연산(바쁜 대기 또는 계산 작업)을 수행하여 CPU 사용률을 점진적으로 증가시킴
2. **Watchdog 보호 정책**: 애플리케이션 내장 CPU 보호 정책으로, `CPU_MAX_OCCUPY` 환경변수로 설정한 임계값 초과 시 강제 쿨다운 진입
3. **쿨다운 알고리즘**: 
   - Peak 도달 시 → 부하 생성 중단/최소화 → CPU 사용률 5% 수준까지 하락 대기
   - 5% 도달 시 → "Cooldown complete" 로그 출력 → 정상 부하 생성 재개
4. **시스템 보호 목적**: 단일 프로세스가 CPU를 독점하여 타 프로세스/시스템 전체 지연(Latency) 유발 방지

### 관련 OS 동작 원리
- **CPU 스케줄링 (CFS)**: Completely Fair Scheduler가 프로세스 간 CPU 시간 공정 분배
- **nice 값 영향**: 프로세스 우선순위(nice=10)로 인해 타 프로세스 대비 적은 CPU 시간 할당 가능
- **cgroup cpu quota**: 컨테이너 환경에서 `cpu.cfs_quota_us`/`cpu.cfs_period_us`로 하드 제한 가능하나, 본 앱은 사용자 공간에서 소프트 제한 구현
- **컨텍스트 스위칭 오버헤드**: 높은 CPU 사용률 시 빈번한 컨텍스트 스위칭으로 시스템 전체 성능 저하 유발

## 4. Workaround & Verification (조치 및 검증)

### 환경변수 조정 내용
- **Case A (Before)**: `CPU_MAX_OCCUPY=10` (10% - 매우 엄격한 제한)
- **Case B (After)**: `CPU_MAX_OCCUPY=50` (50% - 여유로운 제한)

### Before & After 비교 결과

| 지표 | Case A: CPU_MAX_OCCUPY=10 | Case B: CPU_MAX_OCCUPY=50 |
|------|---------------------------|--------------------------|
| 쿨다운 진입 주기 | ~15초마다 빈번 발생 | ~60초마다 발생 |
| 쿨다운 지속 시간 | 약 5-8초 | 약 10-15초 |
| 평균 CPU 사용률 | 5-10% (대기 시간 많음) | 20-40% (효율적) |
| 작업 처리량 | 매우 낮음 (잦은 중단) | 높음 (연속 처리 가능) |
| 시스템 응답성 | 우수 (여유 CPU 많음) | 양호 (적정 수준) |

### Case A 실행 로그 (CPU_MAX_OCCUPY=10) - 빈번한 쿨다운
```
2026-12-14 14:43:12,960 [INFO] [CpuWorker] Peak reached (10.00%). Starting cooldown...
2026-12-14 14:43:16,077 [INFO] [CpuWorker] Cooldown complete (5.00%). Resuming load increase...
2026-12-14 14:43:31,655 [INFO] [CpuWorker] Peak reached (10.00%). Starting cooldown...
2026-12-14 14:43:35,777 [INFO] [CpuWorker] Cooldown complete (5.00%). Resuming load increase...
2026-12-14 14:43:40,995 [INFO] [CpuWorker] Peak reached (10.00%). Starting cooldown...
```

### Case B 실행 로그 (CPU_MAX_OCCUPY=50) - 안정적 동작 (MULTI_THREAD_ENABLE=0)
```
2026-12-14 14:48:03,727 [INFO] [CpuWorker] Current Load: 37.49%
2026-12-14 14:48:06,857 [INFO] [CpuWorker] Current Load: 47.00%
2026-12-14 14:48:09,973 [INFO] [CpuWorker] Current Load: 48.39%
2026-12-14 14:48:12,084 [INFO] [CpuWorker] Peak reached (50.00%). Starting cooldown...
2026-12-14 14:48:25,553 [INFO] [CpuWorker] Current Load: 22.06%
2026-12-14 14:48:33,889 [INFO] [CpuWorker] Cooldown complete (5.00%). Resuming load increase...
```

### 근본적 해결을 위한 추가 제안
1. **워크로드 최적화**: CPU 집약적 연산을 배치/비동기 처리하거나 알고리즘 복잡도 낮추기
2. **적응형 스로틀링**: 고정 임계값 대신 시스템 전체 부하에 따라 동적 조절 (`/proc/loadavg` 참조)
3. **작업 큐 도입**: 급격한 요청 폭주 시 큐잉으로 평탄화 (Token Bucket / Leaky Bucket 알고리즘)
4. **수평 확장**: 단일 프로세스 CPU 제한 대신 다중 인스턴스 + 로드밸런서로 분산 처리
5. **프로파일링**: `perf record -g ./agent-leak-app`으로 CPU 핫스팟 함수 식별 후 최적화
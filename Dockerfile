FROM ubuntu:26.04

# 시스템 패키지 설치
RUN apt-get update && apt-get install -y \
    procps \
    bc \
    curl \
    ca-certificates \
    iproute2 \
    net-tools \
    && rm -rf /var/lib/apt/lists/*

# non-root 사용자 생성 (B4-2 요구사항: root가 아닌 일반 사용자)
# Ubuntu 26.04 기본 사용자(UID 1000)가 있을 수 있으므로 기존 사용자 활용 또는 새로 생성
RUN if id "ubuntu" &>/dev/null; then \
        usermod -l agentuser ubuntu && groupmod -n agentuser ubuntu; \
    elif id "agentuser" &>/dev/null; then \
        echo "agentuser already exists"; \
    else \
        useradd -m -s /bin/bash -u 1000 agentuser; \
    fi

WORKDIR /app

# 바이너리 및 스크립트 복사
COPY agent-leak-app /app/agent-leak-app
COPY monitor.sh /app/monitor.sh
COPY agent_home /app/agent_home

# 빈 디렉터리 보장 (git에 안 들어가는 빈 폴더들)
RUN mkdir -p /app/agent_home/upload_files /app/agent_home/api_keys /app/agent_home/logs \
    && chmod +x /app/agent-leak-app /app/monitor.sh \
    && chown -R agentuser:agentuser /app

# 필수 환경변수 설정
ENV AGENT_HOME=/app/agent_home
ENV AGENT_PORT=15034
ENV AGENT_UPLOAD_DIR=/app/agent_home/upload_files
ENV AGENT_KEY_PATH=/app/agent_home/api_keys
ENV AGENT_LOG_DIR=/app/agent_home/logs

# non-root 사용자로 전환
USER agentuser

# 포트 노출
EXPOSE 15034

# 기본 쉘
CMD ["/bin/bash"]
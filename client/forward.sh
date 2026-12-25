#!/usr/bin/env bash
# RouteBridge — локальный SSH-проброс до базы через сервер-ретранслятор.
# 127.0.0.1:<local-port>  ->  (relay) 127.0.0.1:<remote-port>
set -euo pipefail

SERVER="64.90.17.27"
SSH_USER="root"
SSH_PORT="22"
LOCAL_PORT="13306"
REMOTE_PORT="23306"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --server)      SERVER="${2:-}"; shift 2 ;;
    --user)        SSH_USER="${2:-}"; shift 2 ;;
    --ssh-port)    SSH_PORT="${2:-}"; shift 2 ;;
    --local-port)  LOCAL_PORT="${2:-}"; shift 2 ;;
    --remote-port) REMOTE_PORT="${2:-}"; shift 2 ;;
    -h|--help)
      echo "Использование: $0 [--server 64.90.17.27] [--user root] [--ssh-port 22] [--local-port 13306] [--remote-port 23306]"
      exit 0 ;;
    *) echo "неизвестный параметр: $1" >&2; exit 1 ;;
  esac
done

echo "Проброс: 127.0.0.1:${LOCAL_PORT} -> (${SERVER}) 127.0.0.1:${REMOTE_PORT}   [Ctrl+C — остановить]"
exec ssh -N -T -o ExitOnForwardFailure=yes -o ServerAliveInterval=30 -o ServerAliveCountMax=3 \
  -p "$SSH_PORT" -L "127.0.0.1:${LOCAL_PORT}:127.0.0.1:${REMOTE_PORT}" "${SSH_USER}@${SERVER}"

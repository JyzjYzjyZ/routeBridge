#!/usr/bin/env bash
# RouteBridge — удаление службы frpc (Linux, systemd)
set -euo pipefail

SERVICE_NAME="routebridge.service"
UNIT_FILE="/etc/systemd/system/routebridge.service"
CONF_DIR="/etc/routebridge"
FRPC_BIN="/usr/local/bin/frpc"
KEEP_BINARY=0

for a in "$@"; do
  case "$a" in
    --keep-binary) KEEP_BINARY=1 ;;
    -h|--help) echo "Использование: sudo ./uninstall.sh [--keep-binary]"; exit 0 ;;
    *) echo "неизвестный параметр: $a" >&2; exit 1 ;;
  esac
done

[[ "$(id -u)" -eq 0 ]] || { echo "Ошибка: запустите скрипт от root (sudo ./uninstall.sh)" >&2; exit 1; }

systemctl disable --now "$SERVICE_NAME" >/dev/null 2>&1 || true
rm -f "$UNIT_FILE"
systemctl daemon-reload >/dev/null 2>&1 || true
rm -rf "$CONF_DIR"
if [[ "$KEEP_BINARY" -eq 0 ]]; then
  rm -f "$FRPC_BIN"
fi

echo "RouteBridge удалён (служба ${SERVICE_NAME} отключена, ${CONF_DIR} удалена)."

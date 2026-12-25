#!/usr/bin/env bash
# RouteBridge — установка службы frpc с автозапуском при загрузке (Linux, systemd)
# Промежуточный транспортный слой: машина с базой  <->  сервер-ретранслятор  <->  ваша рабочая машина
set -euo pipefail

SERVER="64.90.17.27"
SERVER_PORT="7000"
LOCAL_PORT="3306"
REMOTE_PORT="23306"
PROXY_NAME="eboot-mysql"
FRPC_VERSION="0.72.1"
TOKEN="${ROUTEBRIDGE_TOKEN:-}"
DRY_RUN=0

BIN_DIR="/usr/local/bin"
FRPC_BIN="${BIN_DIR}/frpc"
CONF_DIR="/etc/routebridge"
CONF_FILE="${CONF_DIR}/frpc.toml"
UNIT_FILE="/etc/systemd/system/routebridge.service"
SERVICE_NAME="routebridge.service"

die() { echo "Ошибка: $*" >&2; exit 1; }

usage() {
  cat <<'EOF'
RouteBridge — установка службы-ретранслятора (frpc) с автозапуском (Linux / systemd)

Использование: sudo ./install.sh --token <ТОКЕН> [параметры]

  --token <ТОКЕН>        общий токен FRP (или переменная окружения ROUTEBRIDGE_TOKEN)
  --server <адрес>       адрес сервера-ретранслятора (по умолчанию 64.90.17.27)
  --server-port <порт>   порт frps (по умолчанию 7000)
  --local-port <порт>    локальный порт базы на этой машине (по умолчанию 3306)
  --remote-port <порт>   порт на сервере-ретрансляторе (по умолчанию 23306)
  --name <имя>           имя прокси (по умолчанию eboot-mysql)
  --frpc-version <ver>   версия frpc (по умолчанию 0.72.1)
  --dry-run              только показать, что будет сделано
  -h, --help             эта справка
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --token)         TOKEN="${2:-}"; shift 2 ;;
    --server)        SERVER="${2:-}"; shift 2 ;;
    --server-port)   SERVER_PORT="${2:-}"; shift 2 ;;
    --local-port)    LOCAL_PORT="${2:-}"; shift 2 ;;
    --remote-port)   REMOTE_PORT="${2:-}"; shift 2 ;;
    --name)          PROXY_NAME="${2:-}"; shift 2 ;;
    --frpc-version)  FRPC_VERSION="${2:-}"; shift 2 ;;
    --dry-run)       DRY_RUN=1; shift ;;
    -h|--help)       usage; exit 0 ;;
    *)               die "неизвестный параметр: $1 (см. --help)" ;;
  esac
done

[[ -n "$TOKEN" ]] || die "не указан токен: используйте --token <ТОКЕН> или переменную ROUTEBRIDGE_TOKEN"
command -v curl >/dev/null 2>&1 || command -v wget >/dev/null 2>&1 || die "нужен curl или wget"

case "$(uname -m)" in
  x86_64|amd64)  ARCH="amd64" ;;
  aarch64|arm64) ARCH="arm64" ;;
  armv7l|arm)    ARCH="arm" ;;
  *)             die "неподдерживаемая архитектура: $(uname -m)" ;;
esac

TARBALL="frp_${FRPC_VERSION}_linux_${ARCH}.tar.gz"
BASE_URL="https://github.com/fatedier/frp/releases/download/v${FRPC_VERSION}"
SUMS_URL="${BASE_URL}/frp_sha256_checksums.txt"
TARBALL_URL="${BASE_URL}/${TARBALL}"

fetch() { # fetch <url> <dest>
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL --retry 3 --connect-timeout 15 -o "$2" "$1"
  else
    wget -q -O "$2" "$1"
  fi
}

toml_escape() { # экранирование строки для TOML
  printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'
}

ESC_TOKEN="$(toml_escape "$TOKEN")"

write_config() {
  cat <<EOF
# RouteBridge — конфигурация frpc (промежуточный слой до сервера-ретранслятора ${SERVER})
serverAddr = "${SERVER}"
serverPort = ${SERVER_PORT}
loginFailExit = false

auth.method = "token"
auth.token = "${ESC_TOKEN}"

transport.tls.enable = true

[[proxies]]
name = "${PROXY_NAME}"
type = "tcp"
localIP = "127.0.0.1"
localPort = ${LOCAL_PORT}
remotePort = ${REMOTE_PORT}
EOF
}

write_unit() {
  cat <<EOF
[Unit]
Description=RouteBridge — FRP tunnel to ${SERVER}:${SERVER_PORT} (intermediate transport layer)
Wants=network-online.target
After=network-online.target

[Service]
Type=simple
ExecStart=${FRPC_BIN} -c ${CONF_FILE}
Restart=always
RestartSec=5
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=strict
ProtectHome=true

[Install]
WantedBy=multi-user.target
EOF
}

if [[ "$DRY_RUN" -eq 1 ]]; then
  echo "== dry-run: действия =="
  echo "  скачать ${TARBALL_URL} -> ${FRPC_BIN} (frpc ${FRPC_VERSION}, ${ARCH})"
  echo "  записать ${CONF_FILE} (0600)"
  echo "  записать ${UNIT_FILE}"
  echo "  systemctl daemon-reload && systemctl enable --now ${SERVICE_NAME}"
  echo
  echo "== dry-run: ${CONF_FILE} =="
  write_config
  echo
  echo "== dry-run: ${UNIT_FILE} =="
  write_unit
  exit 0
fi

[[ "$(id -u)" -eq 0 ]] || die "запустите скрипт от root (sudo ./install.sh ...)"
command -v systemctl >/dev/null 2>&1 || die "systemd не найден"
command -v sha256sum >/dev/null 2>&1 || die "нужна утилита sha256sum"

# ---- 1. frpc binary
if [[ -x "$FRPC_BIN" ]] && "$FRPC_BIN" -v 2>/dev/null | grep -q "$FRPC_VERSION"; then
  echo "frpc ${FRPC_VERSION} уже установлен: ${FRPC_BIN}"
else
  TMP="$(mktemp -d)"
  trap 'rm -rf "$TMP"' EXIT
  echo "Скачиваю frpc ${FRPC_VERSION} (linux_${ARCH})…"
  fetch "$SUMS_URL" "$TMP/checksums.txt"
  EXPECTED="$(grep -E "[[:space:]]${TARBALL}\$" "$TMP/checksums.txt" | awk '{print $1}' | head -n1)"
  [[ -n "$EXPECTED" ]] || die "не удалось найти контрольную сумму для ${TARBALL}"
  fetch "$TARBALL_URL" "$TMP/$TARBALL"
  ACTUAL="$(sha256sum "$TMP/$TARBALL" | awk '{print $1}')"
  [[ "$ACTUAL" == "$EXPECTED" ]] || die "контрольная сумма не совпадает: ${ACTUAL} != ${EXPECTED}"
  tar -xzf "$TMP/$TARBALL" -C "$TMP"
  install -m 0755 "$TMP/frp_${FRPC_VERSION}_linux_${ARCH}/frpc" "$FRPC_BIN"
  echo "frpc установлен: ${FRPC_BIN}"
fi

# ---- 2. config
install -d -m 0755 "$CONF_DIR"
( umask 077; write_config > "$CONF_FILE" )
chmod 0600 "$CONF_FILE"
echo "Конфигурация записана: ${CONF_FILE} (0600)"

# ---- 3. systemd unit + enable at boot
write_unit > "$UNIT_FILE"
chmod 0644 "$UNIT_FILE"
echo "Юнит записан: ${UNIT_FILE}"

systemctl daemon-reload
systemctl enable "$SERVICE_NAME" >/dev/null
systemctl restart "$SERVICE_NAME"
sleep 1

echo
systemctl --no-pager --full status "$SERVICE_NAME" | sed -n '1,12p' || true
echo
echo "Готово. Служба ${SERVICE_NAME} запущена и добавлена в автозагрузку."
echo "Журнал: journalctl -u routebridge -f"
echo "Проверка на ретрансляторе: ss -ltnp | grep ${REMOTE_PORT}"

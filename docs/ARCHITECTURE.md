# Архитектура RouteBridge

## Роли узлов

| Узел | Что это | Что делает |
|---|---|---|
| **Рабочая машина** | ваш компьютер / тестовая машина | через SSH-проброс обращается к базе как к локальной (`127.0.0.1:13306`) |
| **Сервер-ретранслятор (relay)** | `64.90.17.27` | `frps` на `:7000` (TLS + token), публикует `127.0.0.1:23306` на своей loopback-зоне |
| **Машина с базой** | машина, где доступна БД (`127.0.0.1:3306`) | служба RouteBridge (`frpc`) с автозапуском держит исходящий туннель к ретранслятору |

RouteBridge — это **промежуточный транспортный слой**: данные идут
`рабочая машина → SSH → ретранслятор → FRP-туннель (TLS) → машина с базой → база`.
Ретранслятор не хранит данные и не изменяет их — он только передаёт TCP-поток.

## Порты

| Где | Порт | Протокол | Кто слушает | Доступность |
|---|---|---|---|---|
| ретранслятор | 7000 | TCP / TLS | `frps` | из интернета (только TLS, нужен токен) |
| ретранслятор | 127.0.0.1:23306 | TCP | `frps` (loopback) | только с самого ретранслятора |
| ретранслятор | 22 | TCP | `sshd` | SSH-доступ (ключ) |
| машина с базой | 127.0.0.1:3306 | TCP | сама база (MySQL и т.п.) | только локально |
| рабочая машина | 127.0.0.1:13306 | TCP | `ssh -L` | только локально |

## Поток данных

1. `frpc` на машине с базой при загрузке запускается службой (systemd / планировщик Windows) и подключается к `frps:7000` по TLS с токеном.
2. `frps` открывает слушатель `127.0.0.1:23306` и пересылает входящие соединения в туннель → `frpc` → `127.0.0.1:3306` машины с базой.
3. На рабочей машине `ssh -L 13306:127.0.0.1:23306 root@64.90.17.27` поднимает локальный слушатель `127.0.0.1:13306`, трафик которого уходит по SSH на ретранслятор и попадает в `127.0.0.1:23306`.
4. Клиент базы (например, `mysql -h 127.0.0.1 -P 13306 -u ... -p`) соединяется с `127.0.0.1:13306`.

## Что создают установщики

### Linux (`install.sh`)

| Путь | Назначение |
|---|---|
| `/usr/local/bin/frpc` | бинарник frpc 0.72.1 (скачан с GitHub Releases, SHA-256 сверена) |
| `/etc/routebridge/frpc.toml` | конфигурация (права 0600, содержит токен) |
| `/etc/systemd/system/routebridge.service` | systemd-юнит: `Restart=always`, `WantedBy=multi-user.target` |

Управление:

```bash
systemctl status routebridge
systemctl restart routebridge
journalctl -u routebridge -f
```

### Windows (`install.ps1`)

| Путь | Назначение |
|---|---|
| `C:\ProgramData\RouteBridge\frpc.exe` | бинарник frpc 0.72.1 (windows_amd64, SHA-256 сверена) |
| `C:\ProgramData\RouteBridge\frpc.toml` | конфигурация (содержит токен) |
| Задача планировщика `RouteBridge` | триггер «При запуске» (AtStartup), учётная запись `SYSTEM`, автоперезапуск при сбое |

Управление (PowerShell от администратора):

```powershell
Get-ScheduledTask -TaskName RouteBridge
Get-ScheduledTaskInfo -TaskName RouteBridge
Stop-ScheduledTask  -TaskName RouteBridge
Start-ScheduledTask -TaskName RouteBridge
```

## Конфигурация frpc

```toml
serverAddr = "64.90.17.27"
serverPort = 7000
loginFailExit = false

auth.method = "token"
auth.token = "<ТОКЕН>"

transport.tls.enable = true

[[proxies]]
name = "eboot-mysql"
type = "tcp"
localIP = "127.0.0.1"
localPort = 3306
remotePort = 23306
```

- `localIP/localPort` — адрес базы на машине с базой.
- `remotePort` — порт на ретрансляторе (слушается только на `127.0.0.1`).
- `transport.tls.enable = true` — обязательно: `frps` работает в режиме `transport.tls.force = true`.
- `loginFailExit = false` — клиент не завершается при неудачном первом логине, а продолжает попытки (удобно при старте до появления сети).

## Ограничения ретранслятора

- `allowPorts = [23306]` — можно зарегистрировать только этот удалённый порт.
- `maxPortsPerClient = 1` — один клиент = один прокси.
- `proxyBindAddr = 127.0.0.1` — опубликованный порт доступен только локально на ретрансляторе.
- `transport.tls.force = true` — соединения без TLS отклоняются.

Если к ретранслятору уже подключён другой экземпляр RouteBridge и держит порт 23306, новый экземпляр не сможет зарегистрировать этот порт. В этом случае остановите лишний экземпляр и перезапустите нужный.

## Удаление

- Linux: `uninstall.sh` — останавливает и отключает `routebridge.service`, удаляет юнит, `/etc/routebridge` и (по умолчанию) `/usr/local/bin/frpc`.
- Windows: `uninstall.ps1` — снимает задачу `RouteBridge` и удаляет `C:\ProgramData\RouteBridge`.

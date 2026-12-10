<div align="center">

# Liss VPN — `node-mgr.sh`

**Продакшен-инсталлятор и CLI-комбайн для Exit-нод Remnawave и российских мостов**

![Version](https://img.shields.io/badge/version-v5.0.0-FF6B00?style=flat-square)
![OS](https://img.shields.io/badge/OS-Ubuntu_22.04--26.04_%7C_Debian_11--12-1E1F26?style=flat-square)
![Stack](https://img.shields.io/badge/Stack-Caddy_L4_%C2%B7_Vision_%2B_XHTTP_Reality-00B894?style=flat-square)
![Security](https://img.shields.io/badge/Security-nftables_Shield_%2B_Fail2ban-6C5CE7?style=flat-square)

</div>

---

## Быстрый старт

### 1. Проверка нового VPS перед установкой (`precheck`)

Оценит железо, виртуализацию, репутацию IP (`Scamalytics`, `ProxyCheck`), EU-связность (для РФ-моста) или доступность сервисов (YouTube GL/GGC, Gemini, ChatGPT, Cloudflare) и выдаст готовый вердикт — без изменения системы:

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/Lissovich-Liss/vpn-node/main/node-mgr.sh) precheck
```

### 2. Интерактивный запуск / установка в систему

```bash
curl -fsSL https://raw.githubusercontent.com/Lissovich-Liss/vpn-node/main/node-mgr.sh -o /usr/local/bin/node-mgr && chmod +x /usr/local/bin/node-mgr && node-mgr
```

### 3. Zero-Touch Auto-Deploy через API панели Remnawave

Поднимает **Caddy L4 (`:443`) + Selfsteal + Remnanode + WARP + Shield**, автоматически создаёт домен через Cloudflare **DNS-01**, регистрирует ноду и оба инбаунда (`Vision` + `XHTTP Reality`) в панели:

```bash
REMNAWAVE_API_URL="https://panel.example.com" \
REMNAWAVE_API_TOKEN="eyJ..." \
CLOUDFLARE_API_TOKEN="cf_..." \
node-mgr auto-deploy
```

---

## Архитектура трафика (без CDN)

Весь TLS-трафик на порту `:443` распределяется **Caddy L4** на уровне ClientHello SNI — Xray не держит лишних открытых портов наружу:

```text
Internet (:443/tcp)
 └─► Caddy L4 SNI Router
      ├─► SNI Reality (Vision)     ──► 127.0.0.1:10443 (Xray: VLESS + RAW + Reality + XTLS-Vision)
      ├─► SNI Reality (XHTTP)      ──► 127.0.0.1:10444 (Xray: VLESS + XHTTP Reality, stream-one)
      ├─► Неизвестный SNI / зонды  ──► 127.0.0.1:9443  (Selfsteal / Catch-all TLS заглушка)
      └─► YouTube / AI / Geo-rule  ──► 127.0.0.1:40000 (Cloudflare WARP SOCKS5 локально)
```

> **Cloudflare используется только для DNS-01** (автовыпуск Wildcard/Selfsteal ACME-сертификатов). Проксирование CDN (`proxied=true`) и `XHTTP+TLS` полностью убраны — оба протокола работают напрямую на Reality без посредников и деградации скорости.

---

## Ключевые возможности v5.0.0

| Раздел | Что внутри |
| --- | --- |
| **Проверка VPS (`precheck`)** | Аппаратный и сетевой аудит (KVM/LXC/OpenVZ, RAM, PSI CPU, `sch_cake`/BBR, Fraud Score, связность до EU из РФ и YouTube/Gemini/ChatGPT на Exit) с вердиктом: `✅ ПОДОЙДЁТ` / `⚠️ С ОГОВОРКАМИ` / `❌ НЕ ПОДОЙДЁТ` |
| **Сетевые тесты** | `censor` (ТСПУ/DPI, DNS-подмена и обрыв на 16 КБ), `geo` (YouTube GL/GGC POP, AI, CF colo), `ipquality` (5 баз), `verify` (сквозной тест L4 `:443` → Vision + XHTTP + Selfsteal), `bench` (внешние тесты: `ipregion`, `geocheck.ing`, `vernette/censorcheck`, `itdoginfo/russian-iperf3-servers`, `YABS`, `IP.Check.Place`, `bench.sh`, `Check.Place`, `sysbench`, плюс подсказка `@multitestus_bot`) |
| **Безопасность (`Shield`)** | Отдельная таблица `inet liss_shield` в `nftables` (без конфликтов с UFW/Docker), ежедневные списки `antiscanner` + `skipa` с проверкой префиксов, `STEALTH_ICMP`, `DOCKER_GUARD` и автооткат правил через 60 сек |
| **CGNAT-safe Fail2ban** | Бан по `nft-liss-ban` (`bantime.maxtime=30d`), `BAN_SCOPE=except-xray`, Python-детектор портскана (`6` уникальных `DPT=` портов с фильтрацией ACK/RST), уведомления о банах в Telegram |
| **Диагностика и аудит** | `diagnose` (33 проверки, Score 0..100, `--json`), `doctor` (аудит портов Docker, API, SSH, Shield, TLS-in-TLS) |
| **Ядро и тюнинг** | Установка ядра **XanMod + TCP BBR v3**, sysctl TCP-тюн, опциональный `sch_cake` FQ шейпер, `zram`, Docker log-rotation |
| **Remnawave & Мосты** | Авто-синхронизация UUID/портов ноды через API (`node-port`), обновление Xray/ноды (`rw-update`), настройка РФ-мостов (HAProxy + Caddy + автозаполнение из панели) |
| **Мониторинг** | Подключение в mesh **NetBird** + деплой **node_exporter** и **cAdvisor** для VictoriaMetrics / Grafana |
| **Навигация в CLI** | Переработанное иерархическое меню с отменой и возвратом (`0`, `q`, `b`) на каждом шаге |

---

## Основные команды CLI

| Команда | Назначение |
| --- | --- |
| `node-mgr` | Открыть интерактивное меню |
| `node-mgr precheck` | Первичная проверка VPS и итоговый вердикт (можно запускать без установки) |
| `node-mgr bench [test]` | Внешние тесты и бенчмарки VPS (`ipregion`, `geocheck-ing`, `censor-geo`, `censor-dpi`, `iperf-ru`, `yabs`, `ipcheck`, `benchsh`, `checkplace`, `sysbench`; `--list` для списка) |
| `node-mgr auto-deploy` | Полное авто-развёртывание Exit-ноды через API панели |
| `node-mgr install [step]` | Установка стека (или одного шага: `caddy`, `remnanode`, `warp`, `bbr3`, `ufw`, `ssh`, `bridge` и т.д.) |
| `node-mgr verify` | Сквозной E2E-тест цепочки Caddy L4 `:443` → Reality + XHTTP |
| `node-mgr diagnose` | Глубокая диагностика ноды (`-q`, `--no-net`, `--json`) |
| `node-mgr doctor` | Аудит безопасности и экспонированных портов |
| `node-mgr censor [domain]` | Проверка ТСПУ/DPI и обрыва 16 КБ до зарубежных площадок |
| `node-mgr geo` | Проверка реального гео ноды (YouTube, Gemini, ChatGPT, Cloudflare) |
| `node-mgr ipquality [IP]` | Проверка IP-репутации по публичным антифрод-базам |
| `node-mgr protect [action]` | Управление `Shield` + `Fail2ban` (`status`, `lists`, `test-scan`, `unban <IP>`) |
| `node-mgr node-port` | Проверка и ре-синхронизация UUID/портов ноды с панелью |
| `node-mgr rw-update` | Безопасное обновление контейнеров Remnanode / Xray |
| `node-mgr dry-run` | Показать активные параметры и конфиг без изменений |
| `node-mgr help` | Полный список команд и флагов |

---

## Конфигурация (Unattended)

Параметры можно передать через переменные окружения или сохранить в `/etc/node-mgr/node-mgr.conf`:

```ini
CFG_DOMAIN="node1.example.com"
CFG_REALITY_DOMAIN="max.ru"
CFG_PANEL_IP="1.2.3.4"
CFG_CERT_TYPE="2"              # 1=HTTP-01 (Let's Encrypt), 2=Cloudflare DNS-01
CFG_CF_TOKEN="cf_api_token"
CFG_SSH_PORT="52122"
CFG_WARP_INSTALL="y"
```

# Hardened Master Engine v4.4.0 (MyPrivateCloud Ultra)

[![Platform: Ubuntu 22.04+ | Debian 12+ / 13+](https://img.shields.io/badge/Platform-Ubuntu%2022.04%2B%20%7C%20Debian%2012%2B%20%2F%2013%2B-orange.svg)](#)
[![3X-UI: v3.13.0 | Xray: v26.12.22](https://img.shields.io/badge/3X--UI-v3.13.0%20%7C%20Xray%20v26.12.22-blue.svg)](#)
[![Nginx Mainline: 1.31.11+](https://img.shields.io/badge/Nginx-1.31.11%2B-009639.svg)](#)
[![Crypto: ML--KEM--768](https://img.shields.io/badge/Crypto-ML--KEM--768%20(FIPS%20203)-success.svg)](#)
[![Topology: Single--IP | Dual--IP](https://img.shields.io/badge/Topology-Single--IP%20%7C%20Dual--IP-purple.svg)](#)
[![VPN: Kernel AmneziaWG](https://img.shields.io/badge/VPN-Kernel%20AmneziaWG%20(DKMS)-red.svg)](#)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](#)

Установщик прокси-сервера и VPN-шлюза для **Ubuntu 22.04+ / 24.04+ / 26.04+** и **Debian 12+ / 13+** (включая облачные ядра `-cloud-amd64` / `-cloud-arm64`).

Поддерживаются как классические серверы с одним IPv4 (**Single-IP**), так и конфигурации с двумя IPv4 (**Dual-IP Full Isolation** и **Dual-IP Split-Egress**), где панель управления и клиентские туннели разделяются по разным адресам и сетевым таблицам.

Скрипт разворачивает связку на базе **Nginx Mainline 1.31.11+**, **3X-UI v3.13.0** и **Xray Core v26.12.22** (при желании доступна консервативная пара `v3.12.0 + v26.11.9`):
* **VLESS xHTTP** поверх нативного HTTP/2 (`stream-one` + `xmux`) с постквантовым шифрованием **ML-KEM-768** и `xtls-rprx-vision`;
* **VLESS REALITY** в двух режимах: *Steal-Oneself* (маскировка под собственный поддомен) и *Classic* (под внешний домен с опциональным подбором соседа по подсети `/24` через **RealiTLScanner v0.2.3**);
* **Hysteria 2** (QUIC) и **AmneziaWG** в двух реализациях — модуль ядра Linux (`awg0`, совместим с ядрами `6.12+` / `7.0+`) и встроенный стек `AmneziaWG v3.2` в 3X-UI;
* **Приватный DNS AdGuard Home (DoH)** с доступом строго по секретному `ClientID`;
* **Сайт-маскировку My Private Cloud** со скрытым входом администратора, хранение логов в оперативной памяти (Zero-Log), фаервол UFW, еженедельное обслуживание системы и скрипт комплексного аудита безопасности.

---

## Содержание

1. [Сетевые режимы и топология](#1-сетевые-режимы-и-топология)
2. [Порты и службы](#2-порты-и-службы)
3. [Чистая установка и безопасное обновление](#3-чистая-установка-и-безопасное-обновление)
4. [Протоколы и маскировка трафика](#4-протоколы-и-маскировка-трафика)
5. [Маршрутизация, PBR, NAT и фаервол](#5-маршрутизация-pbr-nat-и-фаервол)
6. [Сайты-маскировки и скрытый вход администратора](#6-сайты-маскировки-и-скрытый-вход-администратора)
7. [Системные требования, Swap/ZRAM и профили ОЗУ](#7-системные-требования-swapzram-и-профили-озу)
8. [Подготовка сервера и запуск установки](#8-подготовка-сервера-и-запуск-установки)
9. [Приватный DNS AdGuard Home (DoH)](#9-приватный-dns-adguard-home-doh)
10. [Подписки и подключение роутеров (OpenWrt / Keenetic)](#10-подписки-и-подключение-роутеров-openwrt--keenetic)
11. [Эталонные настройки инбаундов](#11-эталонные-настройки-инбаундов)
12. [Автообслуживание и аудит безопасности](#12-автообслуживание-и-аудит-безопасности)
13. [Повседневная диагностика](#13-повседневная-диагностика)
14. [Резервное копирование и восстановление](#14-резервное-копирование-и-восстановление)
15. [Лицензия](#15-лицензия)

---

## 1. Сетевые режимы и топология

При обнаружении двух и более глобальных IPv4-адресов мастер автоматически предлагает выбрать архитектуру:

1. **Single-IP:** классическая схема на одном IPv4. Весь трафик управления и клиентских туннелей проходит через один адрес.
2. **Dual-IP Full Isolation (рекомендуется для 2 IP):**
   * **IP1 (управление, `PRIMARY_DOMAIN`):** SSH, панель 3X-UI, веб-интерфейс AdGuard Home, скрытый SSO-портал и сайт `My Private Cloud` (`/var/www/html`). Внешние VPN UDP-порты и домены нод на IP1 полностью закрыты.
   * **IP2 (клиентский контур, `NODE_DOMAIN`):** VLESS xHTTP, REALITY (`Steal` / `Classic`), Hysteria 2, AmneziaWG (`awg0` / `v3.2`), выдача подписок и DoH (`/dns-query/<ClientID>`). На IP2 отсутствует админка, формы входа и ссылки на IP1 — отдаётся отдельный нейтральный сайт (`/var/www/node`). Весь исходящий VPN-трафик выходит наружу с IP2.
3. **Dual-IP Split-Egress:** вход управления и нод остаётся на IP1, а весь исходящий VPN-трафик направляется через IP2 (`sendThrough`, `SNAT` и PBR).

### Как устроены потоки трафика

* **Порт `80/tcp`:** используется только для проверки сертификатов Let's Encrypt (`/.well-known/acme-challenge/`). Запросы к разрешённому домену перенаправляются на HTTPS (`301`), остальные обращения сбрасываются без ответа (`return 444`).
* **Порт `443/tcp` (Nginx L4 Stream):** инспектирует `SNI` до расшифровки TLS (`ssl_preread on`):
  * не-TLS трафик и обычный HTTP на порту `443` сбрасываются в `nginx-drop.sock`;
  * трафик поддомена Steal-REALITY (`cdn.*`) идёт в Xray (`127.0.0.1:45443`), при несовпадении ключей возвращается на резервный сайт Nginx (`127.0.0.1:9443`, каталог `/var/www/steal`);
  * трафик с внешним SNI Classic REALITY идёт в Xray (`127.0.0.1:46443`);
  * HTTPS-запросы к доменам Nginx передаются через сокеты в RAM (`/dev/shm/nginx-http.sock` в `Single-IP` либо раздельные `/dev/shm/nginx-admin.sock` и `/dev/shm/nginx-vpn.sock` в `Dual-IP Full Isolation`);
  * обращения напрямую по IP, без SNI или с чужим SNI обрываются на этапе рукопожатия (`ssl_reject_handshake on`, TLS Alert 112);
  * любые неизвестные URI на L7 отдают единую страницу `404` (`/404.html`) без дифференциальных лимитов, чтобы исключить отличие ответов xHTTP и обычных 404-путей.
* **UDP-контур (выделенные IPv4-порты):**
  * **Hysteria 2 (`40443/udp`):** QUIC (TLS 1.3), при обычном HTTP/3-обращении маскируется через `127.0.0.1:8088` (в `Dual-IP Full Isolation` — через `/var/www/node`, чтобы не раскрывать сайт IP1);
  * **Нативный AmneziaWG (`41443/udp`, интерфейс `awg0`):** модуль ядра Linux (`10.9.0.0/24`);
  * **3X-UI AmneziaWG v3.2 (`42443/udp`):** встроенный инбаунд 3X-UI (`10.8.1.0/24`).

```mermaid
flowchart TD
    ClientTCP["Входящий TCP трафик"] -->|80 / 443 tcp| NginxL4["Nginx L4 Stream (:443 reuseport)"]
    ClientUDP["Входящий UDP трафик"] -->|40443 / 41443 / 42443 udp| UFW["UFW (IPv4 UDP) + NAT / PBR / MSS"]

    subgraph TCP_Plane ["TCP-контур (порты 80 и 443)"]
        P80["Порт :80"] -->|ACME HTTP-01| Webroot["/.well-known/acme-challenge/"]
        P80 -->|PRIMARY / NODE_DOMAIN| Redir301["301 HTTPS"]
        P80 -->|Прочие / IP| Drop444["Сброс (444)"]

        NginxL4 -->|"Не-TLS / Мусор"| DropSock["unix:/dev/shm/nginx-drop.sock"]
        NginxL4 -->|"SNI: cdn.*"| XraySteal["Xray Steal REALITY :45443"]
        NginxL4 -->|"SNI: внешний"| XrayClassic["Xray Classic REALITY :46443"]
        NginxL4 -->|"SNI: PRIMARY / AGH (IP1)"| AdminSock["unix:/dev/shm/nginx-admin.sock (или nginx-http.sock)"]
        NginxL4 -->|"SNI: NODE_DOMAIN (IP2)"| VpnSock["unix:/dev/shm/nginx-vpn.sock (или nginx-http.sock)"]

        XraySteal -->|"Fallback (PROXY v1)"| Fb9443["Nginx Fallback :9443 (/var/www/steal)"]
        XrayClassic -->|"Внешний Fallback"| ExtTarget["Целевой сайт :443"]

        AdminSock -->|"Без SNI / Чужой SNI"| ZeroSNI["Разрыв TLS (ssl_reject_handshake)"]
        AdminSock -->|"TLS 1.2/1.3 + HTTP/2"| AdminL7["L7 Контур управления"]
        AdminL7 -->|"URI: /"| DecoyMain["Сайт My Private Cloud (/var/www/html)"]
        AdminL7 -->|"URI: /api/v1/myprivatecloud/"| Core["SSO Gateway & awg0 :20443"]
        AdminL7 -->|"URI: /my-3x-panel/"| PanelUI["Панель 3X-UI :10443"]
        AdminL7 -->|"SNI: AGH_DOMAIN"| AGHWeb["Веб-админка AGH :3000 (после SSO)"]

        VpnSock -->|"TLS 1.2/1.3 + HTTP/2"| NodeL7["L7 Клиентский контур"]
        NodeL7 -->|"URI: /"| DecoyNode["Нейтральный декой (/var/www/node)"]
        NodeL7 -->|"URI: /my-post-key/"| SubSrv["Подписки 3X-UI :55443"]
        NodeL7 -->|"URI: /Stream-One-Path (POST H2)"| Xhttp["Xray VLESS xHTTP :50443"]
        NodeL7 -->|"URI: /dns-query/ClientID"| AGHDoH["AdGuard Home DoH :3000"]
        NodeL7 -->|"Прочие URI"| Err404["Единый 404 (/404.html)"]
    end

    subgraph UDP_Plane ["UDP-контур"]
        UFW -->|"40443/udp"| Hy2["Hysteria 2 -> Заглушка :8088"]
        UFW -->|"41443/udp"| NAWG["Kernel AmneziaWG awg0 (10.9.0.0/24)"]
        UFW -->|"42443/udp"| AWG3["3X-UI AWG v3.2 (10.8.1.0/24)"]
    end
```

---

## 2. Порты и службы

| Служба | Адрес / Порт (по умолчанию) | Доступ извне | Назначение |
| :--- | :--- | :--- | :--- |
| **ACME / Редирект** | `80/tcp` | Открыт (IPv4 на IP1/IP2) | Проверка Certbot, `301` на HTTPS, `444` для остальных |
| **Nginx Stream** | `443/tcp` | Открыт (IPv4 на IP1/IP2) | Единый TCP-вход для HTTPS, xHTTP и REALITY |
| **Nginx L7 Sockets** | `/dev/shm/nginx-*.sock` | Только локально | Обработка HTTPS в RAM (`http` или `admin` + `vpn` + `drop`) |
| **Steal Fallback** | `127.0.0.1:9443` | Только локально | Резервный сайт для Steal-REALITY (`/var/www/steal`) |
| **Заглушка Hysteria 2** | `127.0.0.1:8088` | Только локально | Локальный сайт-маскировка для QUIC `masquerade` |
| **MyPrivateCloud Core** | `127.0.0.1:20443` | Только локально | Авторизация (SSO) и управление пирами `awg0` |
| **Панель 3X-UI** | `127.0.0.1:10443` | Только локально | Веб-панель 3X-UI (через секретный путь Nginx) |
| **Сервер подписок** | `127.0.0.1:55443` | Только локально | Генерация ссылок Base64 / JSON / Clash |
| **VLESS xHTTP** | `127.0.0.1:50443` | Только локально | Поток HTTP/2 + ML-KEM-768 + `xtls-rprx-vision` |
| **VLESS Steal REALITY** | `127.0.0.1:45443` | Только локально | Инбаунд Steal-Oneself для поддомена `cdn.*` |
| **VLESS Classic REALITY** | `127.0.0.1:46443` | Только локально | Инбаунд под внешний SNI (опционально) |
| **Xray API / Метрики** | `127.0.0.1:62789` / `:11111` | Только локально | Служебное управление и статистика трафика |
| **AdGuard Home Web** | `127.0.0.1:3000` | Только локально | Панель AGH (открывается только после входа через SSO) |
| **AdGuard Home DNS** | `127.0.0.1:53`, `10.9.0.1:53` | Loopback / `awg0` | Системный DNS сервера и DNS для клиентов `awg0` |
| **Hysteria 2** | `40443/udp` | Открыт (IPv4 на IP2/IP1) | QUIC-туннель (TLS 1.3, `h3`) |
| **Kernel AmneziaWG** | `41443/udp` (`awg0`) | Открыт (IPv4 на IP2/IP1) | Ядерный AmneziaWG (`10.9.0.0/24`) |
| **3X-UI AmneziaWG v3.2** | `42443/udp` | Открыт (IPv4 на IP2/IP1) | Встроенный инбаунд AWG v3.2 (`10.8.1.0/24`) |

---

## 3. Чистая установка и безопасное обновление

### Режим 1: Чистая установка (`Clean Install`)
Полностью сбрасывает прежние базы и ключи (старые базы сохраняются с суффиксом `.pre_clean.bak`), инициализирует свежую схему БД `x-ui.db`, запрашивает разрешение на сброс `AdGuardHome.yaml` и `awg0.conf`, генерирует новые ключи и создаёт готовые тестовые профили (`Test` и `AWG-v3-Client`).

### Режим 2: Безопасное обновление (`Safe Migration Mode`)
Если на сервере найдена база `x-ui.db`, мастер предлагает перенести её без потери клиентов. Перед началом работ выполняется остановка `x-ui`, сброс WAL-журнала и полный архив `/root/backup_before_migration_*.tar.gz` (`chmod 0600`):
1. **Сохраняются все пользователи:** UUID, пароли, токены подписок `subId`, квоты, счётчики трафика и имена профилей.
2. **Контролируемое обновление компонентов:**
   * при согласии обновляется 3X-UI (`v3.13.0` или сохраняется более новая текущая версия с защитой от небезопасного даунгрейда `3.13 -> 3.12`) с проверкой `.sha256` и синхронизацией `XUI_DB_FOLDER` в `/etc/default/x-ui`;
   * аналогично проверяются и синхронизируются оба бинарника Xray (`xray-linux-<arch>` и `xray`) с верификацией SHA-256 (`.dgst`), а при необходимости докачиваются геобазы `geosite_RU.dat` / `geoip_RU.dat`;
   * при сбое выпуска Let's Encrypt аварийные self-signed сертификаты изолируются в `/etc/ssl/emergency/` и автоматически заменяются на боевые при следующем продлении Certbot / `acme.sh`.
3. **Реконсиляция конфигурации и схем (`Dual-Sync`):**
   * предварительная санация базы до запуска `x-ui migrate`: очистка сиротских записей в `client_traffics` / `client_inbounds`, удаление устаревшей колонки `group`, нормализация массивов в `hosts` и backfill поля `client_inbounds.incarnation` для совместимости с `3X-UI v3.13.0`;
   * корректная фильтрация локальных инбаундов при наличии удалённых нод 3X-UI (`node_id`, `origin_node_guid`);
   * сохранение формата пути xHTTP (со слэшем или без), выбор политики `flow` для xHTTP (`xtls-rprx-vision` вместе с `ML-KEM-768`), перенос привязок при добавлении новых инбаундов и опция сохранения кастомных адресов в таблице `hosts`;
   * при отказе от ранее включённых модулей (`AdGuard Home` или `awg0`) их службы останавливаются и отключаются, а конфиги убираются в `.disabled.bak` без потери данных;
   * обновление `AdGuardHome.yaml` под `schema_version: 34` с принудительной привязкой `http.address: 127.0.0.1:3000` и сохранением списков клиентов.

---

## 4. Протоколы и маскировка трафика

* **VLESS xHTTP (`in-xhttp-stream`):**
  * работает строго по HTTP/2 (`POST`-запросы, остальные методы получают `404`), с отключённой буферизацией и пулом постоянных соединений Nginx (`keepalive 32–128` в зависимости от ОЗУ);
  * постквантовая пара ключей (`decryption` / `encryption`) генерируется командой `$XRAY_BIN vlessenc` (алгоритм **ML-KEM-768**, вариант `.native.`), включено мультиплексирование `xmux` (`maxConnections: "2-3"`, `hKeepAlivePeriod: 3000`) и обфускация длины заголовком `X-Amz-Meta-Trace` (`120–1120` байт, `tokenish`);
  * в клиентском профиле фиксируются `alpn: ["h2"]` и отпечаток `firefox`.
  * *Примечание по TLS на уровне Nginx:* гибридный обмен ключами `X25519MLKEM768` на внешнем Nginx активируется автоматически при системном **OpenSSL 3.5+** (Debian 13 / Ubuntu 26.04+). На Ubuntu 24.04 (`OpenSSL 3.0.13`) Nginx работает с `X25519`, а постквантовый туннель VLESS `ML-KEM-768` внутри Xray функционирует независимо от версии OpenSSL.
* **VLESS Steal-Oneself REALITY (`in-steal-reality`):** маскируется под собственный поддомен (например, `cdn.yourdomain.online` или `cdn.edge.yourdomain.online` в `Dual-IP`); неавторизованные подключения уходят на локальный сайт Nginx (`127.0.0.1:9443`).
* **VLESS Classic REALITY (`in-classic-reality`, опционально):**
  * мастер предлагает просканировать `/24` подсеть сервера утилитой **`XTLS/RealiTLScanner v0.2.3`** (опционально `[y/N]`, `16` потоков, лимит `25с`, сверка SHA-256 бинарника и удаление после скана);
  * отбор кандидатов идёт по `TLS 1.3 + h2`, `X25519`/`X25519MLKEM768`, размеру сертификата `<= 7500B`, совпадению A-записи с IP из скана и живому замеру RTT (до 8 лучших вариантов);
  * при пропуске сканирования автоматически тестируются нейтральные зарубежные B2B/ВКС SNI (`www.tixeo.com`, `meet.opentalk.eu`, `kmeet.infomaniak.com`, `app.alfaview.com` — с исключением зон `.ru/.ir/.cn`, массовых техногигантов и Cloudflare).
* **Hysteria 2 (`in-hysteria2`):** QUIC-туннель на выделенном UDP-порту с маскировкой под локальный HTTP-сайт `:8088` и автообновлением при продлении сертификата.
* **AmneziaWG (`awg0` и `in-awg-v3`):**
  * единые параметры обфускации: `MTU = 1360`, `Jc = 4`, `Jmin = 40`, `Jmax = 70`, `S1 = 48`, `S2 = 60`, `S3 = 32`, `S4 = 16`, непересекающиеся диапазоны `H1..H4` и стартовый пакет `I1` длиной `1200` байт;
  * поддерживаются ядра Linux `6.12+` и `7.0+` (патч совместимости `udp_tunnel` PR #265) и проверка релизов PPA для Ubuntu 26.04+;
  * инбаунд `in-awg-v3` исключён из общих подписок (`exclude_from_sub = 1`) — конфиги выдаются отдельно для `AWG-v3-Client`.

---

## 5. Маршрутизация, PBR, NAT и фаервол

* **Автопоиск интерфейсов:** скрипт определяет реальные WAN-интерфейсы и привязку адресов через таблицу маршрутов ядра, исключая виртуальные адаптеры (`docker*`, `veth*`, `wg*`, `awg*`, `tun*` и т.д.).
* **Policy-Based Routing в Dual-IP (таблица `200`):**
  * при разных интерфейсах/шлюзах IP1 и IP2 скрипт `/usr/local/bin/apply-dual-pbr.sh` (юнит `network-pbr-dual.service`) направляет трафик с `VPN_LOCAL_IP`, `10.9.0.0/24` (`awg0`) и `10.8.1.0/24` (`awg-v3`) через `VPN_IF` и `VPN_GW` (включая `/32` P2P-шлюзы), сохраняя через `suppress_prefixlength 0` доступность локальных подсетей и DNS `10.9.0.1`;
  * в Xray для `direct` outbound прописывается `sendThrough: VPN_LOCAL_IP` (и отдельный `direct-local` для локальных обращений к DNS `127.0.0.1:53`);
  * балансировка прерываний сетевых карт (`RPS/RFS/XPS`, `network-rps.service`) включается для всех активных физических интерфейсов (`ADMIN_IF` и `VPN_IF`).
* **Чистая маршрутизация в Xray:**
  * в `routing.rules` добавляются только правила с явными условиями (`api`, `xui-dns-allow`, `geoip:private -> blocked`, `bittorrent -> blocked`) без конфликтов с пользовательскими `outbounds` и балансировщиками.
* **Фаервол UFW и MSS Clamping:**
  * открыты только нужные порты (в `Dual-IP` — с жёсткой привязкой к соответствующему IPv4-адресу); лишние, неактивные и мёртвые `(v6)` правила на `80/443` автоматически зачищаются, чтобы закрытые порты не отвечали `ICMP Port Unreachable`;
  * в `ufw/before.rules` включён сброс повреждённых пакетов (`INVALID`) и защита `SYN,FIN` / `NULL` / `XMAS`;
  * `/usr/local/bin/apply-mss-clamp.sh` (связанный с `ufw.service` и `/etc/ufw/after.init`) настраивает NAT (`MASQUERADE` или `SNAT --to-source VPN_LOCAL_IP`) на актуальном исходящем интерфейсе и фиксирует `TCPMSS = 1320` для подсетей AmneziaWG.

---

## 6. Сайты-маскировки и скрытый вход администратора

* **Изолированные витрины (без внешних CDN, шрифтов и inline-скриптов, со строгим `CSP` и `HSTS preload`):**
  * **Основной домен (`/var/www/html`):** нейтральный сайт «My Private Cloud» (язык выбирается по профилю РФ/Мир);
  * **Поддомен Steal-REALITY (`/var/www/steal`):** отдельный сайт «Edge Content Delivery Node» с уникальным `favicon.svg` и закрытым `/assets/` (`404`);
  * **Домен нод IP2 в `Dual-IP Full Isolation` (`/var/www/node`):** отдельный сайт «Distributed Media Cache Relay» без форм входа, скриптов авторизации и ссылок на панель IP1.
* **Единый вход (SSO) без лишних URI:**
  * нажатие кнопки **«Авторизация»** / **«Authorization»** на сайте `PRIMARY_DOMAIN` открывает форму входа; при успешной проверке (с защитой от перебора) в памяти браузера открывается панель доступа к **3X-UI**, управлению пирами **AmneziaWG (`awg0`)** и **AdGuard Home**;
  * выход из меню одновременно сбрасывает сессии всех трёх служб (`3x-ui`, `agh_sso_token`, `agh_session`) и отзывает токен на сервере (`revoked_tokens.json`).

---

## 7. Системные требования, Swap/ZRAM и профили ОЗУ

### Требования к серверу
* **ОС:** чистый или рабочий сервер **Ubuntu 22.04 / 24.04 / 26.04 LTS** или **Debian 12 / 13** (права `root`).
* **Виртуализация:** для нативного `AmneziaWG (awg0)` требуется **KVM / Bare-Metal** (в LXC/OpenVZ/Docker ядерный `awg0` и управление swap пропускаются).
* **DNS:** A-записи доменов должны указывать напрямую на соответствующие IPv4 сервера; проксирование Cloudflare («оранжевое облако») должно быть **выключено**.

### Автоматическая настройка Swap / ZRAM
* **При ОЗУ `< 1.5 ГБ` (`< 1400 МБ`):** мастер предлагает дисковый **`/swapfile`** (`2048 МБ` при `>= 6144 МБ` на `/`, `1024 МБ` при `>= 2560 МБ`, `512 МБ` на `512 МБ` VPS от `1536 МБ` на `/`).
* **При ОЗУ `>= 1.5 ГБ`:** рекомендуется **нативный ZRAM** (`/dev/zram0`, сжатие `zstd`, `50%` ОЗУ до `4096 МБ`, приоритет `100`). При отсутствии `zram.ko` на Ubuntu доустанавливается `linux-modules-extra-$(uname -r)`, а прежний `/swapfile` удаляется только после успешного запуска `zram-swap.service`.

### Адаптивные профили ресурсов по объёму ОЗУ

| Профиль | ОЗУ хоста | Лимит `conntrack` | Буферы `rmem/wmem` | Xray `GOMEMLIMIT` (`GOGC`) | Xray `High / Max` | AGH `GOMEMLIMIT` / `High / Max` (`tmpfs`) | FastAPI `High / Max` |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Micro** | `< 750 МБ` | `32 768` | `16 МБ` | `75MiB` (`30`) | `150M / 220M` | `100MiB` / `130M / 180M` (`16M`) | `70M / 110M` |
| **Low-Memory** | `750–1399 МБ` | `131 072` | `64 МБ` | `110MiB` (`50`) | `220M / 320M` | `210MiB` / `260M / 340M` (`32M`) | `90M / 150M` |
| **Standard** | `1400–3499 МБ` | `262 144` | `64 МБ` | `280MiB` (`70`) | `380M / 520M` | `260MiB` / `320M / 440M` (`32M`) | `110M / 170M` |
| **High-Load** | `3500–7499 МБ` | `524 288` | `64 МБ` | `1024MiB` (`100`) | `1400M / 1800M` | `512MiB` / `650M / 850M` (`64M`) | `150M / 250M` |
| **Enterprise** | `>= 7500 МБ` | `524 288` | `64 МБ` | `2048MiB` (`100`) | `2800M / 3500M` | `768MiB` / `1024M / 1280M` (`64M`) | `180M / 280M` |

> **Для малых VPS (512 МБ – 1.5 ГБ ОЗУ):** на `512 МБ` обязателен дисковый `/swapfile`, а установку AdGuard Home рекомендуется пропустить. При ОЗУ `< 1800 МБ` сборка DKMS `amneziawg` переводится в 1 поток (`-j1`).

### Политика Zero-Log и безопасность ОС
* Журналы `systemd-journald` пишутся строго в RAM (`Storage=volatile`, `8–16 МБ`), `rsyslog` отключён и замаскирован, дисковые логи (`/var/log/auth.log*`, `syslog*`, `kern.log*`, `daemon.log*`) удаляются.
* В Nginx отключён `access_log`, в Xray заданы `access: "none"` и `loglevel: "warning"`.
* Включены `TCP BBR + FQ`, `tcp_fastopen = 3`, `tcp_mtu_probing = 1`, `net.mptcp.enabled = 0`, модуль `sctp` заблокирован.
* Настроены приоритетный харденинг SSH (`/etc/ssh/sshd_config.d/00-00-hardening.conf`), Fail2ban (`systemd` + `ufw`) и изоляция юнитов `systemd` (`ProtectSystem=strict`, `NoNewPrivileges=true`, `LimitNOFILE=1048576`).

---

## 8. Подготовка сервера и запуск установки

Установщик умеет обновлять пакеты и ставить утилиты сам, однако перед деплоем их можно подготовить заранее.

### Шаг 1. Подготовка ОС (опционально — перед запуском скрипта)

#### Вариант А — Новый («голый») сервер
```bash
DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a \
  apt-get -o DPkg::Lock::Timeout=120 update && \
DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a \
  apt-get -o DPkg::Lock::Timeout=120 full-upgrade -y \
  -o Dpkg::Options::="--force-confdef" \
  -o Dpkg::Options::="--force-confold" && \
apt-get autoremove --purge -y && \
apt-get clean && \
{ [ -f /var/run/reboot-required ] && echo "[!] Требуется reboot перед деплоем." || echo "[OK] Система актуальна, reboot не требуется."; }
```

#### Вариант Б — Рабочий («боевой») сервер
```bash
DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a \
  apt-get -o DPkg::Lock::Timeout=120 update && \
DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a \
  apt-get -o DPkg::Lock::Timeout=120 upgrade --with-new-pkgs -y \
  -o Dpkg::Options::="--force-confdef" \
  -o Dpkg::Options::="--force-confold" && \
apt-get autoclean -y && \
{ ! command -v dkms >/dev/null 2>&1 || dkms status; } && \
systemctl --failed --no-pager && \
{ [ -f /var/run/reboot-required ] && { echo "[!] Требуется плановый reboot. Пакеты:"; cat /var/run/reboot-required.pkgs 2>/dev/null || true; } || echo "[OK] Обновление завершено, reboot не требуется."; }
```

*(Если требуется перезагрузка — выполните `reboot` перед запуском установщика.)*

### Шаг 2. Запуск установщика

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/Itman75/Nginx-L4-Stream-Router-Mask-for-3x-ui/main/install.sh)
```
*(Либо через загрузку с вашего репозитория по `curl -fsSL ...`.)*

### Основные шаги интерактивного мастера

| Шаг | По умолчанию | Назначение |
| :--- | :--- | :--- |
| **Сетевая архитектура** | Авто по числу IP | `Single-IP`, `Dual-IP Full Isolation` (IP1/IP2) или `Dual-IP Split-Egress` |
| **Режим установки** | `1` или `2` | Чистая установка или `Safe Migration Mode` с бэкапом |
| **Сетевой профиль** | Авто (`1` РФ / `2` Мир) | Выбор DNS, зеркал загрузки и языка сайта-маскировки |
| **Swap / ZRAM** | Авто по ОЗУ | `/swapfile` (`< 1.5 ГБ`) или `ZRAM zstd` (`>= 1.5 ГБ`) |
| **Обновление и утилиты** | Авто по статусу хоста | Голый / боевой сервер, базовый набор или сборка DKMS |
| **Домены (Шаг 1)** | — | `PRIMARY_DOMAIN` (IP1) и `NODE_DOMAIN` (IP2 в `Dual-IP Full Isolation`) |
| **ОС и SSH (Шаг 2)** | — | BBR, отключение IPv6 (рекомендуется в Dual-IP), автообновление, порт/ключи SSH |
| **3X-UI и пути (Шаг 3)** | `10443` / `55443` | Внутренние порты и секретные пути панели (`/my-3x-panel/`) и подписок (`/my-post-key/`) |
| **REALITY / xHTTP (Шаг 4)** | `45443` / `50443` / `46443` | Steal-Oneself, VLESS xHTTP (`ML-KEM-768`), Classic REALITY |
| **UDP-туннели (Шаг 6)** | `40443` / `41443` / `42443` | Hysteria 2, нативный AmneziaWG (`awg0`), 3X-UI AWG v3.2 |
| **AdGuard Home (Шаг 7)** | `dns.<домен>`, `home-router` | Приватный DoH с `ClientID` и выбором RAM-телеметрии (`24ч`) |
| **SSL-движок** | `1` Certbot / `2` `acme.sh` | Выпуск и автопродление сертификатов Let's Encrypt |
| **Ядра 3X-UI / Xray** | `v3.13.0 + v26.12.22` | Актуальный или консервативный (`v3.12.0 + v26.11.9`) стек |
| **Хранение паролей** | `y` (опционально скрытие) | Итоговая памятка сохраняется в `/root/vpn_credentials.txt` (`chmod 0600`) |

---

## 9. Приватный DNS AdGuard Home (DoH)

* **Веб-интерфейс:** `https://dns.yourdomain.online/` — доступен на контуре управления (`IP1`) только после входа через SSO-шлюз (посторонним отдаётся `404`).
* **Приватный DoH-адрес:**
  * в `Single-IP` / `Split-Egress`: `https://dns.yourdomain.online/dns-query/<AGH_CLIENT_ID>`;
  * в `Dual-IP Full Isolation`: `https://<NODE_DOMAIN>/dns-query/<AGH_CLIENT_ID>` (на `IP2`, без связывания с доменом админки).
  * Запросы на `/dns-query` без разрешённого `ClientID` всегда получают `404`.
* **DNS самого сервера:** `systemd-resolved` отключается, `/etc/resolv.conf` переводится на `127.0.0.1` с блокировкой перезаписи со стороны `dhclient` и `NetworkManager`. При отказе от AGH исходный резолвер восстанавливается.
* **Телеметрия AGH:** при включении опции статистика и журнал запросов хранятся только в памяти (`tmpfs /run/adguardhome`, ротация 24 часа); при выключении запись логов отключена.

### Настройка на роутерах
* **OpenWrt (Podkop / `https-dns-proxy`):** укажите адрес DoH-эндпоинта без `https://` (`<домен>/dns-query/<ClientID>`), Bootstrap DNS: `77.88.8.8` (РФ) или `1.1.1.1`.
* **KeeneticOS:** *Сетевые правила* → *Интернет-фильтр* → *Серверы DNS* → *DNS-over-HTTPS*: URL `https://<домен>/dns-query/<ClientID>`, SNI `<домен>`, Bootstrap `77.88.8.8` / `1.1.1.1`.

---

## 10. Подписки и подключение роутеров (OpenWrt / Keenetic)

После чистой установки для клиента `Test` формируются три ссылки единой подписки (в `Dual-IP Full Isolation` используется домен нод `NODE_DOMAIN` на `IP2`):
* **Base64 (v2rayN / Happ / Nekobox):** `https://<NODE_DOMAIN>/my-post-key/sub_<hex>`
* **Sing-box JSON (1.10+ / 1.11+):** `https://<NODE_DOMAIN>/my-post-key/sub-json/sub_<hex>`
* **Clash / Mihomo (YAML):** `https://<NODE_DOMAIN>/my-post-key/sub-clash/sub_<hex>`

Для нативного **AmneziaWG (`awg0`)**:
* профиль `Test-Client` сохраняется в `/root/amneziawg-client.conf` (`Endpoint = <NODE_DOMAIN>:41443`);
* новых клиентов удобно добавлять через кнопку **«Авторизация»** на сайте `PRIMARY_DOMAIN` (выгрузка `.conf` и QR-кода);
* на OpenWrt используйте `kmod-amneziawg` + `amneziawg-tools` либо `Podkop` с подпиской Sing-box JSON.

---

## 11. Эталонные настройки инбаундов

### VLESS Steal-Oneself REALITY (`in-steal-reality`)
```json
{
  "listen": "127.0.0.1",
  "port": 45443,
  "protocol": "vless",
  "tag": "in-steal-reality",
  "settings": {
    "clients": [
      {
        "id": "00000000-0000-0000-0000-000000000000",
        "email": "Test",
        "flow": "xtls-rprx-vision",
        "enable": true
      }
    ],
    "decryption": "none",
    "encryption": "none"
  },
  "sniffing": {
    "enabled": true,
    "destOverride": ["http", "tls", "quic"],
    "routeOnly": true
  },
  "streamSettings": {
    "network": "tcp",
    "security": "reality",
    "tcpSettings": {
      "acceptProxyProtocol": true,
      "header": { "type": "none" }
    },
    "realitySettings": {
      "show": false,
      "xver": 1,
      "target": "127.0.0.1:9443",
      "dest": "127.0.0.1:9443",
      "serverNames": ["cdn.yourdomain.online"],
      "privateKey": "ANONYMIZED_REALITY_PRIVATE_KEY",
      "minClientVer": "0.0.0",
      "maxClientVer": "",
      "maxTimediff": 0,
      "shortIds": ["0123456789abcdef"],
      "mldsa65Seed": "",
      "settings": {
        "publicKey": "ANONYMIZED_REALITY_PUBLIC_KEY",
        "fingerprint": "firefox",
        "serverName": "cdn.yourdomain.online",
        "shortId": "0123456789abcdef",
        "spiderX": "/",
        "mldsa65Verify": ""
      },
      "spiderX": "/"
    },
    "externalProxy": [
      {
        "dest": "cdn.yourdomain.online",
        "port": 443,
        "forceTls": "same",
        "sni": "cdn.yourdomain.online",
        "remark": "REALITY Steal-OneSelf (cdn.yourdomain.online)"
      }
    ]
  }
}
```

### VLESS Classic REALITY (`in-classic-reality`)
```json
{
  "listen": "127.0.0.1",
  "port": 46443,
  "protocol": "vless",
  "tag": "in-classic-reality",
  "settings": {
    "clients": [
      {
        "id": "00000000-0000-0000-0000-000000000000",
        "email": "Test",
        "flow": "xtls-rprx-vision",
        "enable": true
      }
    ],
    "decryption": "none",
    "encryption": "none"
  },
  "sniffing": {
    "enabled": true,
    "destOverride": ["http", "tls", "quic"],
    "routeOnly": true
  },
  "streamSettings": {
    "network": "tcp",
    "security": "reality",
    "tcpSettings": {
      "acceptProxyProtocol": true,
      "header": { "type": "none" }
    },
    "realitySettings": {
      "show": false,
      "xver": 0,
      "target": "сторонний sni:443",
      "dest": "сторонний sni:443",
      "serverNames": ["сторонний sni"],
      "privateKey": "ANONYMIZED_REALITY_PRIVATE_KEY",
      "minClientVer": "0.0.0",
      "maxClientVer": "",
      "maxTimediff": 0,
      "shortIds": ["0123456789abcdef"],
      "mldsa65Seed": "",
      "settings": {
        "publicKey": "ANONYMIZED_REALITY_PUBLIC_KEY",
        "fingerprint": "firefox",
        "serverName": "сторонний sni",
        "shortId": "0123456789abcdef",
        "spiderX": "/",
        "mldsa65Verify": ""
      },
      "spiderX": "/"
    },
    "externalProxy": [
      {
        "dest": "edge.yourdomain.online",
        "port": 443,
        "forceTls": "same",
        "sni": "сторонний sni",
        "remark": "REALITY Classic (www.tixeo.com)"
      }
    ]
  }
}
```

### VLESS xHTTP (Stream-One + ML-KEM-768 + Vision) (`in-xhttp-stream`)
```json
{
  "listen": "127.0.0.1",
  "port": 50443,
  "protocol": "vless",
  "tag": "in-xhttp-stream",
  "settings": {
    "clients": [
      {
        "id": "00000000-0000-0000-0000-000000000000",
        "email": "Test",
        "flow": "xtls-rprx-vision",
        "enable": true
      }
    ],
    "decryption": "mlkem768x25519plus.native.600s.ANONYMIZED_SERVER_DECRYPTION_KEY",
    "encryption": "mlkem768x25519plus.native.0rtt.ANONYMIZED_CLIENT_ENCRYPTION_KEY"
  },
  "sniffing": {
    "enabled": true,
    "destOverride": ["http", "tls", "quic"],
    "routeOnly": true
  },
  "streamSettings": {
    "network": "xhttp",
    "xhttpSettings": {
      "path": "/Stream-One-Path/",
      "host": "edge.yourdomain.online",
      "mode": "stream-one",
      "noSSEHeader": true,
      "xPaddingBytes": "120-1120",
      "xPaddingObfsMode": true,
      "xPaddingPlacement": "header",
      "xPaddingHeader": "X-Amz-Meta-Trace",
      "xPaddingMethod": "tokenish",
      "xPaddingKey": "X-Amz-Meta-Trace",
      "xmux": {
        "maxConcurrency": "0",
        "maxConnections": "2-3",
        "cMaxReuseTimes": "150-300",
        "hMaxRequestTimes": "300-500",
        "hMaxReusableSecs": "900-1800",
        "hKeepAlivePeriod": 3000
      },
      "enableXmux": true
    },
    "security": "none",
    "sockopt": {
      "trustedXForwardedFor": ["X-Forwarded-For"]
    },
    "externalProxy": [
      {
        "dest": "edge.yourdomain.online",
        "port": 443,
        "forceTls": "tls",
        "sni": "edge.yourdomain.online",
        "fingerprint": "firefox",
        "alpn": ["h2"],
        "remark": "VLESS xHTTP (edge.yourdomain.online)"
      }
    ]
  }
}
```

### Hysteria 2 (`in-hysteria2`)
```json
{
  "listen": "0.0.0.0",
  "port": 40443,
  "protocol": "hysteria",
  "tag": "in-hysteria2",
  "settings": {
    "version": 2
  },
  "sniffing": {
    "enabled": true,
    "destOverride": ["http", "tls", "quic"],
    "routeOnly": true
  },
  "streamSettings": {
    "network": "hysteria",
    "hysteriaSettings": {
      "version": 2,
      "udpIdleTimeout": 60,
      "masquerade": {
        "type": "proxy",
        "url": "http://127.0.0.1:8088"
      }
    },
    "security": "tls",
    "tlsSettings": {
      "serverName": "edge.yourdomain.online",
      "minVersion": "1.3",
      "maxVersion": "1.3",
      "certificates": [
        {
          "certificateFile": "/etc/letsencrypt/live/edge.yourdomain.online/fullchain.pem",
          "keyFile": "/etc/letsencrypt/live/edge.yourdomain.online/privkey.pem"
        }
      ],
      "alpn": ["h3"]
    },
    "externalProxy": [
      {
        "dest": "edge.yourdomain.online",
        "port": 40443,
        "forceTls": "tls",
        "alpn": ["h3"],
        "remark": "Hysteria 2 (edge.yourdomain.online)"
      }
    ]
  }
}
```
*(В `Dual-IP` в поле `listen` для Hysteria 2 и AWG v3.2 вместо `0.0.0.0` указывается локальный адрес выбранного интерфейса.)*

### Клиентский профиль Native AmneziaWG (`awg0`)
```ini
[Interface]
Address = 10.9.0.2/32
PrivateKey = ANONYMIZED_CLIENT_PRIVATE_KEY_BASE64=
DNS = 10.9.0.1
MTU = 1360
Jc = 4
Jmin = 40
Jmax = 70
S1 = 48
S2 = 60
S3 = 32
S4 = 16
H1 = 100000000-400000000
H2 = 500000000-800000000
H3 = 900000000-1200000000
H4 = 1300000000-1700000000
I1 = <b 0xc00000000108><r 8><b 0x08><r 8><b 0x004400><r 1174>

[Peer]
PublicKey = ANONYMIZED_SERVER_PUBLIC_KEY_BASE64=
Endpoint = edge.yourdomain.online:41443
AllowedIPs = 0.0.0.0/0
PersistentKeepalive = 25
```

---

## 12. Автообслуживание и аудит безопасности

### Еженедельное обслуживание (`system-autoupdate.timer`)
* Запускается каждое воскресенье около `04:00 UTC`.
* Резервирует `awg0`, `x-ui.db` и `/etc/nginx` (при обновлении Nginx) в `/var/backups/vpn-autoupdate` (хранятся 28 дней).
* Обновляет Nginx отдельно с обязательной проверкой `nginx -t` (при ошибке конфига перезагрузка блокируется).
* **Предохранитель для ядра (Circuit Breaker):** перед перезагрузкой на новое ядро Linux проверяется компиляция модуля `amneziawg` (включая патч PR #265). При ошибке сборки перезагрузка отменяется.

### Аудит безопасности и устойчивости к DPI (`/usr/local/bin/hardcore_dpi_audit.sh`)
Устанавливается в конце настройки (опционально) и поддерживает флаги `--mode local`, `--mode remote`, `--test-ratelimit` и `--public` (анонимный отчёт без IP, доменов и секретных путей):
* **Внешние проверки (`R1–R6`):** изоляция внутренних портов, IPv6, `h2c` и Open Proxy (на IP1 и IP2 в `Dual-IP`), поведение порта `80`, Zero-SNI / IP-SNI / Random-SNI Shield, отказ TLS 1.0/1.1, проверка PQ `X25519MLKEM768` и паритета Steal/Main, фильтрация 22 современных краулеров/AI-агентов, заголовки OWASP, унифицированный `404` (`R4-11`), проверка xHTTP, DoH `ClientID`, QUIC Hy2 и тишины UDP на портах AWG.
* **Локальные проверки (`L1–L4`):** эталон xHTTP (`ML-KEM-768`, `Vision`, `xmux`, `listen=127.0.0.1`), маскировка Hy2, REALITY (`#7280`), целостность БД `x-ui.db` (`L1-08`) и `routing.rules` (`L1-06`), актуальность Nginx (`>= 1.31.11` / `1.30.9`) и Xray (`>= v26.12.22`), блокировка `sctp`, параметры AWG, DNS, `sshd -T`, BBR/TCPMSS/Fail2ban, сверка правил UFW с живыми сокетами (`L3-05`), Zero-Log, права `<= 0600` и sandboxing юнитов `systemd`.
* **Изоляция Dual-IP (`D1-01..D1-04`):** закрытие VPN-портов/SNI нод на IP1, отсутствие админки/SSO на IP2, проверка несвязываемости фавиконов IP1/IP2, проверка `sendThrough`, `direct-local`, `SNAT` и живого исходящего IP2.

---

## 13. Повседневная диагностика

```bash
# 1. Статус основных служб и валидность конфигураций Nginx / Xray
nginx -t && systemctl status nginx x-ui myprivatecloud-core --no-pager
XRAY_LOCATION_ASSET=/usr/local/x-ui/bin /usr/local/x-ui/bin/xray -test -config /usr/local/x-ui/bin/config.json

# 2. Сокеты Nginx в оперативной памяти
ls -la /dev/shm/nginx-*.sock

# 3. Проверка защиты Zero-SNI на порту 443 (подключение по IP должно сбрасываться)
curl -Iv https://IP_СЕРВЕРА 2>&1 | grep -E 'SSL|handshake|alert|reset'

# 4. Проверка HTTP/2 на основном домене и скрытия xHTTP (GET должен отдавать 404)
curl -I --http2 -s https://yourdomain.online/ | grep -i "HTTP/"
curl -I --http2 -s https://edge.yourdomain.online/Stream-One-Path/ | grep -i "HTTP/"

# 5. Состояние AmneziaWG (awg0) и AdGuard Home
systemctl status awg-quick@awg0 AdGuardHome --no-pager && awg show awg0

# 6. Проверка локальных (TCP) и внешних (UDP) сокетов
ss -tlnp | grep -E '3000|8088|9443|10443|11111|20443|45443|46443|50443|55443|62789'
ss -ulnp | grep -E '40443|41443|42443'

# 7. Проверка UFW, NAT, MSS Clamping и PBR (для Dual-IP)
ufw status verbose
systemctl status network-mss-clamp --no-pager
iptables -t nat -S HARDENED_NAT
iptables -t mangle -S HARDENED_MSS
ip rule show && ip route show table 200

# 8. Проверка Zero-Log, Swap/ZRAM и квот AdGuard Home
swapon --show
command -v zramctl >/dev/null && zramctl || true
findmnt -T /run/adguardhome 2>/dev/null || true
systemctl is-active rsyslog 2>/dev/null || echo "rsyslog masked/inactive OK"
ls -la /var/log/journal 2>/dev/null || echo "journald volatile OK"

# 9. Запуск аудита безопасности и DPI
/usr/local/bin/hardcore_dpi_audit.sh --mode local --test-ratelimit

# 10. Просмотр оперативных логов служб (в RAM)
journalctl -u x-ui -n 50 --no-pager
journalctl -u myprivatecloud-core -n 30 --no-pager
```

---

## 14. Резервное копирование и восстановление

### Создание резервной копии
```bash
python3 -c "import sqlite3; c=sqlite3.connect('/etc/x-ui/x-ui.db'); c.execute('PRAGMA wal_checkpoint(FULL);'); c.close()" 2>/dev/null || true

tar -czvf /root/backup_myprivatecloud_$(date +%F_%H%M%S).tar.gz \
  /etc/x-ui \
  /etc/default/x-ui \
  /etc/nginx \
  /etc/letsencrypt \
  /etc/ssl/acme \
  /etc/ssl/emergency \
  /etc/amnezia/amneziawg \
  /etc/myprivatecloud \
  /opt/AdGuardHome/AdGuardHome.yaml \
  /var/www/html \
  /var/www/steal \
  /var/www/node \
  /etc/ufw/before.rules \
  /etc/ufw/before6.rules \
  /usr/local/bin/apply-mss-clamp.sh \
  /usr/local/bin/apply-dual-pbr.sh \
  /etc/systemd/system/network-mss-clamp.service \
  /etc/systemd/system/network-pbr-dual.service \
  /etc/systemd/system/ufw.service.d/99-mss-clamp.conf \
  /root/amneziawg-client.conf 2>/dev/null || true
chmod 600 /root/backup_myprivatecloud_*.tar.gz
```

### Восстановление из архива
```bash
systemctl stop x-ui nginx AdGuardHome myprivatecloud-core awg-quick@awg0 2>/dev/null || true
rm -f /etc/x-ui/x-ui.db-wal /etc/x-ui/x-ui.db-shm
tar -xzvf /root/backup_myprivatecloud_ИМЯ_АРХИВА.tar.gz -C /
systemctl daemon-reload
nginx -t && systemctl start nginx x-ui AdGuardHome myprivatecloud-core awg-quick@awg0 network-mss-clamp
systemctl start network-pbr-dual 2>/dev/null || true
```

---

## 15. Лицензия

Проект распространяется под лицензией **MIT** ([LICENSE](LICENSE)).

# Universal Single / Dual IP Master Install v4.5.0 (MyPrivateCloud Ultra)

[![Platform: Ubuntu 22.04+ | Debian 12+ / 13+](https://img.shields.io/badge/Platform-Ubuntu%2022.04%2B%20%7C%20Debian%2012%2B%20%2F%2013%2B-orange.svg)](#)
[![3X-UI: v3.13.0 | Xray: v26.12.22](https://img.shields.io/badge/3X--UI-v3.13.0%20%7C%20Xray%20v26.12.22-blue.svg)](#)
[![Nginx Mainline: 1.31.11+](https://img.shields.io/badge/Nginx-1.31.11%2B-009639.svg)](#)
[![Crypto: ML--KEM--768](https://img.shields.io/badge/Crypto-ML--KEM--768%20(FIPS%20203)-success.svg)](#)
[![Topology: Single--IP | Dual--IP](https://img.shields.io/badge/Topology-Single--IP%20%7C%20Dual--IP-purple.svg)](#)
[![Modes: Clean | Migration | Add--On](https://img.shields.io/badge/Modes-Clean%20%7C%20Migration%20%7C%20Add--On-teal.svg)](#)
[![VPN: Kernel AmneziaWG](https://img.shields.io/badge/VPN-Kernel%20AmneziaWG%20(DKMS)-red.svg)](#)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](#)

Установщик прокси-сервера и VPN-шлюза для **Ubuntu 22.04+ / 24.04+ / 26.04+** и **Debian 12+ / 13+** (включая облачные ядра `-cloud-amd64` / `-cloud-arm64`).

Поддерживаются серверы с одним IPv4 (**Single-IP**) и с двумя IPv4 (**Dual-IP Full Isolation** и **Dual-IP Split-Egress**), где панель управления и клиентские туннели разделяются по разным адресам и таблицам маршрутизации. Кроме чистой установки и миграции, доступен режим **Add-On** (`--add-reality`, `--add-xhttp`) для добавления новых инбаундов и их Nginx/SSL-обвязки без перенастройки остальной системы.

Скрипт разворачивает связку на базе **Nginx Mainline 1.31.11+**, **3X-UI v3.13.0** и **Xray Core v26.12.22** (также доступна консервативная пара `v3.12.0 + v26.11.9`):
* **VLESS xHTTP** поверх HTTP/2 (`stream-one` + `xmux`) с шифрованием **ML-KEM-768** (FIPS 203) и `xtls-rprx-vision`;
* **VLESS REALITY** в двух режимах: *Steal-Oneself* (собственный поддомен с локальным fallback) и *Classic* (сторонний домен с опциональным подбором соседа по подсети `/24` через **RealiTLScanner v0.2.3**);
* **Hysteria 2** (QUIC) и **AmneziaWG** в двух вариантах — модуль ядра Linux (`awg0`, совместим с ядрами `6.12+` / `7.0+`) и встроенный стек `AmneziaWG v3.2` в 3X-UI;
* **Приватный DNS AdGuard Home (DoH)** с доступом строго по заданному `ClientID`;
* **Сайт My Private Cloud** со скрытым входом администратора, генератор вариативных страниц-заглушек (с поддержкой пользовательских файлов через маркер `.custom`), хранение логов в оперативной памяти (Zero-Log), фаервол UFW, еженедельное обслуживание системы и скрипт аудита.

---

## Содержание

1. [Сетевые режимы и топология](#1-сетевые-режимы-и-топология)
2. [Порты и службы](#2-порты-и-службы)
3. [Режимы работы: чистая установка, миграция и Add-On](#3-режимы-работы-чистая-установка-миграция-и-add-on)
4. [Протоколы и маскировка трафика](#4-протоколы-и-маскировка-трафика)
5. [Маршрутизация, PBR, NAT и фаервол](#5-маршрутизация-pbr-nat-и-фаервол)
6. [Сайты-маскировки и скрытый вход администратора](#6-сайты-маскировки-и-скрытый-вход-администратора)
7. [Системные требования, Swap/ZRAM и профили ОЗУ](#7-системные-требования-swapzram-и-профили-озу)
8. [Подготовка сервера и запуск установки](#8-подготовка-сервера-и-запуск-установки)
9. [Приватный DNS AdGuard Home (DoH)](#9-приватный-dns-adguard-home-doh)
10. [Подписки и подключение роутеров (OpenWrt / Keenetic)](#10-подписки-и-подключение-роутеров-openwrt--keenetic)
11. [Эталонные настройки инбаундов](#11-эталонные-настройки-инбаундов)
12. [Автообслуживание и аудит](#12-автообслуживание-и-аудит)
13. [Повседневная диагностика](#13-повседневная-диагностика)
14. [Резервное копирование и восстановление](#14-резервное-копирование-и-восстановление)
15. [Лицензия](#15-лицензия)

---

## 1. Сетевые режимы и топология

Если на хосте обнаружено два или более глобальных IPv4-адреса, мастер предлагает выбрать одну из трёх схем:

1. **Single-IP:** классическая схема на одном IPv4. Управление и клиентские туннели работают на одном адресе.
2. **Dual-IP Full Isolation (рекомендуется для 2 IP):**
   * **IP1 (управление, `PRIMARY_DOMAIN`):** SSH, панель 3X-UI, веб-интерфейс AdGuard Home, SSO-портал и сайт `My Private Cloud` (`/var/www/html`). Внешние VPN UDP-порты и домены нод на IP1 закрыты.
   * **IP2 (клиентский контур, `NODE_DOMAIN`):** VLESS xHTTP, REALITY (`Steal` / `Classic`), Hysteria 2, AmneziaWG (`awg0` / `v3.2`), подписки и DoH (`/dns-query/<ClientID>`). На IP2 нет админки, форм входа и ссылок на IP1 — отдаётся отдельная страница (`/var/www/node`). Исходящий VPN-трафик выходит наружу с IP2.
   * *По доменам:* для `NODE_DOMAIN` лучше взять **отдельный корневой домен**, а не поддомен вроде `edge.<PRIMARY_DOMAIN>`. Иначе общий корень связывает IP1 и IP2 через логи Certificate Transparency (аудит `D1-03` выдаст предупреждение).
   * *По SSH при настройке:* если установка или миграция в `dual_iso` запущена из SSH-сессии на IP2, скрипт добавляет временное правило UFW `SSH Active Safeguard`, чтобы не оборвать текущее подключение. После переподключения к IP1 его удаляет повторный прогон установщика (или ручной `ufw delete`).
3. **Dual-IP Split-Egress:** вход управления и нод остаётся на IP1, а исходящий VPN-трафик направляется через IP2 (`sendThrough`, `SNAT` и PBR).

При переходе обратно с `Dual-IP` на `Single-IP` флаг `USE_PBR_DUAL` сбрасывается в `0`, а юнит `network-pbr-dual.service` отключается.

### Как устроены потоки трафика

* **Порт `80/tcp`:** обслуживает только проверку сертификатов Let's Encrypt (`/.well-known/acme-challenge/`). Запросы к разрешённому домену перенаправляются на HTTPS (`301`), остальные обращения сбрасываются без ответа (`return 444`).
* **Порт `443/tcp` (Nginx L4 Stream):** читает `SNI` до расшифровки TLS (`ssl_preread on`):
  * не-TLS трафик и обычный HTTP на порту `443` уходят в `nginx-drop.sock`;
  * трафик поддомена Steal-REALITY (`cdn.*` или дополнительные домены из `Add-On`) идёт в Xray (`127.0.0.1:45443` и т. д.), при несовпадении ключей возвращается на локальный fallback Nginx (`127.0.0.1:9443`, каталог `/var/www/steal/<домен>`);
  * трафик с внешним SNI Classic REALITY идёт в Xray (`127.0.0.1:46443` и т. д.);
  * HTTPS-запросы к доменам Nginx передаются через Unix-сокеты в RAM (`/dev/shm/nginx-http.sock` в `Single-IP` / `Split-Egress` либо раздельные `/dev/shm/nginx-admin.sock` и `/dev/shm/nginx-vpn.sock` в `Dual-IP Full Isolation`);
  * обращения напрямую по IP, без SNI или с чужим SNI обрываются на этапе рукопожатия (`ssl_reject_handshake on`);
  * неизвестные URI на L7 отдают единую страницу `404` (`/404.html`) без отдельных rate-limit, чтобы ответы на невалидные запросы к пути xHTTP не отличались от обычных `404`.
* **UDP-контур (выделенные IPv4-порты):**
  * **Hysteria 2 (`40443/udp`):** QUIC (TLS 1.3), при обычном HTTP/3-запросе отдаёт локальную заглушку `127.0.0.1:8088` (в `Dual-IP Full Isolation` её корнем служит `/var/www/node`, чтобы не показывать сайт IP1);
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
        NginxL4 -->|"SNI: cdn.*"| XraySteal["Xray Steal REALITY :45443+"]
        NginxL4 -->|"SNI: внешний"| XrayClassic["Xray Classic REALITY :46443+"]
        NginxL4 -->|"SNI: PRIMARY / AGH (IP1)"| AdminSock["unix:/dev/shm/nginx-admin.sock (или nginx-http.sock)"]
        NginxL4 -->|"SNI: NODE_DOMAIN (IP2)"| VpnSock["unix:/dev/shm/nginx-vpn.sock (или nginx-http.sock)"]

        XraySteal -->|"Fallback (PROXY v1)"| Fb9443["Nginx Fallback :9443 (/var/www/steal/домен)"]
        XrayClassic -->|"Внешний Fallback"| ExtTarget["Целевой сайт :443"]

        AdminSock -->|"Без SNI / Чужой SNI"| ZeroSNI["Разрыв TLS (ssl_reject_handshake)"]
        AdminSock -->|"TLS 1.2/1.3 + HTTP/2"| AdminL7["L7 Контур управления"]
        AdminL7 -->|"URI: /"| DecoyMain["Сайт My Private Cloud (/var/www/html)"]
        AdminL7 -->|"URI: /api/v1/myprivatecloud/"| Core["SSO Gateway & awg0 :20443"]
        AdminL7 -->|"URI: /my-3x-panel/"| PanelUI["Панель 3X-UI :10443"]
        AdminL7 -->|"SNI: AGH_DOMAIN"| AGHWeb["Веб-админка AGH :3000 (после SSO)"]

        VpnSock -->|"TLS 1.2/1.3 + HTTP/2"| NodeL7["L7 Клиентский контур"]
        NodeL7 -->|"URI: /"| DecoyNode["Нейтральный сайт (/var/www/node)"]
        NodeL7 -->|"URI: /my-post-key/"| SubSrv["Подписки 3X-UI :55443"]
        NodeL7 -->|"URI: /Stream-One-Path (POST H2)"| Xhttp["Xray VLESS xHTTP :50443+"]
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
| **Steal Fallback** | `127.0.0.1:9443` | Только локально | Резервный сайт для Steal-REALITY (`/var/www/steal/<домен>`) |
| **Заглушка Hysteria 2** | `127.0.0.1:8088` | Только локально | Локальный сайт-маскировка для QUIC `masquerade` |
| **MyPrivateCloud Core** | `127.0.0.1:20443` | Только локально | Авторизация (SSO) и управление пирами `awg0` |
| **Панель 3X-UI** | `127.0.0.1:10443` | Только локально | Веб-панель 3X-UI (через секретный путь Nginx) |
| **Сервер подписок** | `127.0.0.1:55443` | Только локально | Генерация ссылок Base64 / JSON / Clash |
| **VLESS xHTTP** | `127.0.0.1:50443` (доп. `50444+`) | Только локально | Поток HTTP/2 + ML-KEM-768 + `xtls-rprx-vision` |
| **VLESS Steal REALITY** | `127.0.0.1:45443` (доп. `45444+`) | Только локально | Инбаунд Steal-Oneself для поддомена `cdn.*` |
| **VLESS Classic REALITY** | `127.0.0.1:46443` (доп. `46444+`) | Только локально | Инбаунд под внешний SNI (опционально) |
| **Xray API / Метрики** | `127.0.0.1:62789` / `:11111` | Только локально | Служебное управление и статистика трафика |
| **AdGuard Home Web** | `127.0.0.1:3000` | Только локально | Панель AGH (открывается только после входа через SSO) |
| **AdGuard Home DNS** | `127.0.0.1:53`, `10.9.0.1:53` | Loopback / `awg0` | Системный DNS сервера и DNS для клиентов `awg0` |
| **Hysteria 2** | `40443/udp` | Открыт (IPv4 на IP2/IP1) | QUIC-туннель (TLS 1.3, `h3`) |
| **Kernel AmneziaWG** | `41443/udp` (`awg0`) | Открыт (IPv4 на IP2/IP1) | Ядерный AmneziaWG (`10.9.0.0/24`) |
| **3X-UI AmneziaWG v3.2** | `42443/udp` | Открыт (IPv4 на IP2/IP1) | Встроенный инбаунд AWG v3.2 (`10.8.1.0/24`) |

> Минимально допустимая версия Nginx — `1.29.4` (поддержка `proxy_http_version 2`), целевой CVE-уровень — `>= 1.31.11` (mainline) или `>= 1.30.9` (stable).

---

## 3. Режимы работы: чистая установка, миграция и Add-On

### Режим 1: Чистая установка (`Clean Install`)
Сбрасывает прежние базы, ключи и переменные, унаследованные из `/etc/myprivatecloud/config.env` (старые `x-ui.db`, `AdGuardHome.yaml` и `awg0.conf` предварительно копируются с суффиксом `.pre_clean.bak`), инициализирует свежую схему БД `x-ui.db`, генерирует новые ключи и создаёт тестовые профили (`Test` и `AWG-v3-Client`).

### Режим 2: Безопасное обновление (`Safe Migration Mode`)
Если на сервере найдена база `x-ui.db`, мастер предлагает перенести её без потери клиентов. Перед изменениями выполняются остановка `x-ui`, сброс WAL (`PRAGMA wal_checkpoint(TRUNCATE)`), проверка `PRAGMA integrity_check` и полный архив `/root/backup_before_migration_*.tar.gz` (`chmod 0600`):
1. **Сохраняются все пользователи:** UUID, пароли, токены подписок `subId`, квоты, счётчики трафика и имена профилей.
2. **Контролируемое обновление компонентов:**
   * при согласии обновляется 3X-UI (`v3.13.0` или сохраняется более новая текущая версия с защитой от даунгрейда `3.13 -> 3.12`) с проверкой `.sha256` и синхронизацией `XUI_DB_FOLDER` в `/etc/default/x-ui`;
   * проверяются и синхронизируются оба бинарника Xray (`xray-linux-<arch>` и `xray`) со сверкой SHA-256 (`.dgst`); при необходимости докачиваются `geosite_RU.dat` / `geoip_RU.dat`;
   * при сбое выпуска Let's Encrypt временные самоподписанные сертификаты кладутся в `/etc/ssl/emergency/` и автоматически заменяются на боевые при следующем продлении Certbot / `acme.sh`.
3. **Реконсиляция конфигурации и схем (`Dual-Sync`):**
   * предварительная санация базы до `x-ui migrate`: удаление сиротских записей в `client_traffics` / `client_inbounds`, удаление устаревшей колонки `group`, нормализация массивов в `hosts` и заполнение пустых `client_inbounds.incarnation` для `3X-UI v3.13.0`;
   * фильтрация локальных инбаундов при наличии удалённых нод 3X-UI (`node_id`, `origin_node_guid`);
   * сохранение формата пути xHTTP (со слэшем или без), **всех дополнительных `xHTTP`-инбаундов**, добавленных ранее через `--add-xhttp`, выбор политики `flow` для xHTTP, сохранение пользовательских `remark` и `xmux.maxConnections` (`"1-3"` / `"2-3"`), а также опция сохранения кастомных адресов в таблице `hosts`;
   * при привязке существующих клиентов к новым инбаундам VLESS/Hy2 выделенный пир `AWG-v3-Client` исключается;
   * при отказе от ранее включённых модулей (`AdGuard Home` или `awg0`) их службы останавливаются и отключаются, конфиги переносятся в `.disabled.bak`. Если `/etc/resolv.conf` указывал на `127.0.0.1` при отключении AGH, удаляются хуки `nodnsupdate` / `99-local-dns.conf` / `adguard-disable-stub.conf`, размаскируется `systemd-resolved`, а `/etc/resolv.conf` переводится на внешние DNS по выбранному профилю (РФ/Мир), чтобы хост не потерял резолвинг;
   * обновление `AdGuardHome.yaml` под `schema_version: 34` с принудительной привязкой `http.address: 127.0.0.1:3000` и сохранением списков клиентов.

### Режим 3: Точечное добавление REALITY / xHTTP (`Add-On / Slave Mode`)
Запускается через меню (`3`) или флагами `--add-reality` / `--add-xhttp` (можно указать оба сразу) на **уже развёрнутом сервере** (требуются `x-ui.db`, `/etc/nginx/nginx.conf`, `/etc/nginx/stream.d/00-stream.conf` и `/etc/nginx/conf.d/01-main.conf`):
* **Не затрагиваются:** параметры ОС, SSH, UFW, Swap/ZRAM, `awg0`, `AdGuardHome` и настройки панели 3X-UI.
* **Что можно добавить:** `Steal-Oneself REALITY` (новые домены + SSL + уникальная заглушка в `/var/www/steal/<домен>` + `02-steal-fallback.conf` + `00-stream.conf`), `Classic External REALITY` (с опциональным `RealiTLScanner v0.2.3` + `00-stream.conf`), `VLESS xHTTP` (`ML-KEM-768` + `upstream`/`map $badbot` в `nginx.conf` + `location` в `01-main.conf`).
* **Два подрежима для порта:**
  * `create` — создаёт новый инбаунд в `x-ui.db`, привязывает `Test` или всех активных клиентов (кроме `AWG-v3-Client`), добавляет запись в `hosts` и перезапускает `x-ui`;
  * `wrap_only` — не меняет `x-ui.db`, только выпускает SSL (для Steal) и прописывает Nginx-обвязку для уже существующего VLESS-порта (для `xHTTP` сохраняется фактический путь из БД, включая отсутствие или наличие завершающего `/`).
* **Защита от сбоев:** перед правками снимаются снимки `/etc/nginx` и `x-ui.db` (с автооткатом при ошибке `nginx -t` или `xray -test`). Если `xray vlessenc` не выдал ключи `ML-KEM-768`, скрипт запрашивает подтверждение вместо тихого перехода на `decryption=none`. Если после рестарта `x-ui` файл `/usr/local/x-ui/bin/config.json` не обновился за 15 секунд, выполнение останавливается с ошибкой вместо проверки старого файла.
* **Проверка DNS и SSL:** для проверки A-записей используется `dig` с фолбэком на `getent`. При `SSL_ENGINE_CHOICE=2` (`acme.sh`) ожидается уже установленный `/root/.acme.sh/acme.sh`; если его нет, предлагается временный Self-Signed SSL.

---

## 4. Протоколы и маскировка трафика

* **VLESS xHTTP (`in-xhttp-stream`):**
  * принимает только HTTP/2 `POST` (остальные методы и HTTP/1.1 получают `404`), с отключённой буферизацией (`proxy_request_buffering off; proxy_buffering off;`) и пулом соединений Nginx (`keepalive 32–128` в зависимости от ОЗУ);
  * пара ключей (`decryption` / `encryption`) генерируется командой `$XRAY_BIN vlessenc` (**ML-KEM-768**, FIPS 203, вариант `.native.`), включён `xmux` (`maxConnections: "2-3"`, при миграции также сохраняется `"1-3"`, `hKeepAlivePeriod: 3000`) и заголовок паддинга `X-Amz-Meta-Trace` (`120–1120` байт, `tokenish`);
  * в клиентском экспорте фиксируются `alpn: ["h2"]` и отпечаток `firefox`.
  * *По TLS на уровне Nginx:* гибридная группа **`X25519MLKEM768` (`0x11EC`, RFC 10024)** на внешнем Nginx активируется автоматически при **OpenSSL 3.5+** (Debian 13 / Ubuntu 26.04+). На Ubuntu 24.04 (`OpenSSL 3.0.13`) Nginx использует `X25519`, а постквантовый обмен `ML-KEM-768` внутри Xray работает независимо от версии OpenSSL. Устаревшая группа `X25519Kyber768Draft00` (`0x6399`) не используется.
* **VLESS Steal-Oneself REALITY (`in-steal-reality`):** маскируется под собственный поддомен (ведущий префикс `www.` из основного домена автоматически снимается, чтобы не получать `cdn.www.example.com`); неавторизованные подключения уходят на локальный сайт Nginx (`127.0.0.1:9443`).
* **VLESS Classic REALITY (`in-classic-reality`, опционально):**
  * опциональное сканирование подсети `/24` утилитой **`XTLS/RealiTLScanner v0.2.3`** (`16` потоков, лимит `25с`, проверка SHA-256 и удаление бинарника после работы). В `dual_iso` сканируется подсеть `IP2` (`VPN_PUBLIC_IP`), а `NODE_DOMAIN` исключён из кандидатов. *Ограничение upstream:* запуск сканера с облачного VPS может повлечь предупреждение или блокировку IP у хостера — при необходимости лучше просканировать `/24` локально и ввести домен вручную;
  * отбор кандидатов ведётся по `TLS 1.3 + h2`, `X25519`/`X25519MLKEM768`, длине сертификата `<= 7500B`, совпадению A-записи и замеру RTT (до 8 лучших);
  * при пропуске сканера тестируются европейские B2B/ВКС SNI (`www.tixeo.com`, `meet.opentalk.eu`, `kmeet.infomaniak.com`, `app.alfaview.com` — без зон `.ru/.ir/.cn`, массовых техногигантов и Cloudflare).
* **Hysteria 2 (`in-hysteria2`):** QUIC-туннель на выделенном UDP-порту с маскировкой под локальный сайт `:8088` и автообновлением при продлении сертификата. В `streamSettings.finalmask.quicParams` заданы `congestion: "brutal"`, `bbrProfile: "aggressive"`, окна `8 MiB` (stream) / `20 MiB` (connection), `maxIncomingStreams: 1024` и лимиты скорости по умолчанию `brutalUp / brutalDown = "500 mbps"`. *Практическое замечание:* если реальный канал клиента заметно ниже `500 Мбит/с`, скорректируйте `brutalUp`/`brutalDown` в 3X-UI под фактическую пропускную способность, чтобы не провоцировать лишние потери.
* **AmneziaWG (`awg0` и `in-awg-v3`):**
  * базовые параметры: `MTU = 1360`, `Jc = 4`, `Jmin = 40`, `Jmax = 70`, `S1 = 48`, `S2 = 60`, `S3 = 32`, `S4 = 16`, четыре случайных непересекающихся диапазона `H1..H4` (внутри полос `100M–400M`, `500M–800M`, `900M–1200M`, `1300M–1700M`, в перемешанном порядке) и стартовый пакет `I1` длиной `1200` байт;
  * поддерживаются ядра Linux `6.12+` и `7.0+` (патч совместимости `udp_tunnel` PR #265) и проверка релизов PPA для Ubuntu 26.04+;
  * инбаунд `in-awg-v3` исключён из общих подписок (`exclude_from_sub = 1`) — конфиги выдаются отдельно для `AWG-v3-Client`.

---

## 5. Маршрутизация, PBR, NAT и фаервол

* **Автопоиск интерфейсов:** скрипт определяет реальные WAN-интерфейсы и привязку адресов через таблицу маршрутов ядра, исключая виртуальные адаптеры (`docker*`, `veth*`, `wg*`, `awg*`, `tun*` и т. д.).
* **Policy-Based Routing в Dual-IP (таблица `200`):**
  * при разных интерфейсах или шлюзах IP1 и IP2 скрипт `/usr/local/bin/apply-dual-pbr.sh` (`network-pbr-dual.service`) направляет трафик с `VPN_LOCAL_IP`, `10.9.0.0/24` (`awg0`) и `10.8.1.0/24` (`awg-v3`) через `VPN_IF` и `VPN_GW` (включая `/32` P2P-шлюзы), сохраняя через `suppress_prefixlength 0` доступность локальных подсетей и DNS `10.9.0.1`;
  * в Xray для `direct` outbound прописывается `sendThrough: VPN_LOCAL_IP` (и отдельный `direct-local` для обращений к DNS `127.0.0.1:53`). При `DISABLE_IPV6=1` или `dual_*` для `direct` задаётся `ForceIPv4`, иначе `UseIPv4`;
  * балансировка прерываний сетевых карт (`RPS/RFS/XPS`, `network-rps.service`) включается для всех активных физических интерфейсов (`ADMIN_IF` и `VPN_IF`).
* **Чистая маршрутизация в Xray:** в `routing.rules` добавляются только правила с явными условиями (`api`, `xui-dns-allow` / `mpc-dns-local`, `geoip:private -> blocked`, `bittorrent -> blocked`) без конфликтов с пользовательскими `outbounds` и балансировщиками.
* **Фаервол UFW и MSS Clamping:**
  * открыты только нужные порты (в `Dual-IP` — с привязкой к соответствующему IPv4-адресу); лишние, неактивные и мёртвые `(v6)` правила на `80/443`, а также устаревшее временное правило `SSH Active Safeguard` автоматически удаляются при повторном запуске;
  * в `ufw/before.rules` (и `before6.rules` при активном IPv6) включён сброс повреждённых пакетов (`INVALID`) и защита от `SYN,FIN` / `NULL` / `XMAS`;
  * `/usr/local/bin/apply-mss-clamp.sh` (связанный с `ufw.service` и `/etc/ufw/after.init`) зачищает старые `MASQUERADE`-правила для обоих интерфейсов (`DEFAULT_IF` и `VPN_IF`), настраивает NAT (`MASQUERADE` или `SNAT --to-source VPN_LOCAL_IP`) и фиксирует `TCPMSS = 1320` для подсетей AmneziaWG (плюс цепочку `HARDENED_MSS6` через `ip6tables` при `DISABLE_IPV6=0`).

---

## 6. Сайты-маскировки и скрытый вход администратора

* **Изолированные страницы (без внешних CDN, шрифтов и inline-скриптов, со строгим `CSP` и `HSTS max-age=31536000; includeSubDomains; preload`):**
  * **Основной домен (`/var/www/html`):** сайт «My Private Cloud» (язык выбирается по профилю РФ/Мир);
  * **Поддомены Steal-REALITY (`/var/www/steal/<домен>/`) и домен нод IP2 в `Dual-IP Full Isolation` (`/var/www/node/`):** создаются генератором `generate_decoy_site` из **10 тёмных палитр × 10 нейтральных технических тем × 3 вариантов вёрстки × 4 SVG-фавиконов × 3 вариантов `robots.txt`** со случайными именами CSS-файла и классов. Использованные темы отслеживаются в `/var/www/.mpc_used_decoy_themes`, чтобы домены не повторялись. На `/var/www/node/` нет форм входа, скриптов авторизации и ссылок на панель IP1;
  * **Пользовательские заглушки:** если положить в `/var/www/steal/<домен>/` или `/var/www/node/` файл-маркер `.custom`, установщик не будет перезаписывать каталог при обновлении. Учитывайте ограничение текущего шаблона Nginx: для Steal-доменов отдаются `/`, `/robots.txt`, `/favicon.*` и корневые `[a-z0-9_-]+.css`, а `/assets/` и прочие вложенные пути возвращают `404`.
* **Единый вход (SSO) и хранение настроек:**
  * кнопка **«Авторизация»** / **«Authorization»** на сайте `PRIMARY_DOMAIN` открывает форму входа; при успешной проверке (rate-limit `10r/m`, `burst=5`) в памяти браузера открывается меню доступа к **3X-UI**, управлению пирами **AmneziaWG (`awg0`)** и **AdGuard Home**;
  * если в панели 3X-UI включена **2FA**, упрощённый вход через SSO блокируется (`403`) — прямой URL панели продолжает работать в обычном режиме;
  * выход сбрасывает сессии всех трёх служб (`3x-ui`, `agh_sso_token`, `agh_session`) и отзывает токен на сервере (`/etc/myprivatecloud/revoked_tokens.json`);
  * канонические параметры и ключи SSO хранятся в `/etc/myprivatecloud/` (`chmod 0700`, файлы `0600`): `config.env`, `config.json`, `sso.key`, `sso_agh.json`, `revoked_tokens.json`.

---

## 7. Системные требования, Swap/ZRAM и профили ОЗУ

### Требования к серверу
* **ОС:** чистый или рабочий сервер **Ubuntu 22.04 / 24.04 / 26.04 LTS** или **Debian 12 / 13** (права `root`).
* **Виртуализация:** для нативного `AmneziaWG (awg0)` требуется **KVM / Bare-Metal** (в LXC/OpenVZ/Docker ядерный `awg0` и управление swap пропускаются).
* **DNS:** A-записи доменов должны указывать напрямую на соответствующие IPv4 сервера; проксирование Cloudflare («оранжевое облако») должно быть **выключено**.

### Автоматическая настройка Swap / ZRAM
* **При ОЗУ `< 1.5 ГБ` (`< 1400 МБ`):** мастер предлагает дисковый **`/swapfile`** (`2048 МБ` при `>= 6144 МБ` на `/`, `1024 МБ` при `>= 2560 МБ`, `512 МБ` на `512 МБ` VPS от `1536 МБ` на `/`). На `btrfs` используется `btrfs filesystem mkswapfile` без повторного `mkswap`.
* **При ОЗУ `>= 1.5 ГБ`:** рекомендуется **нативный ZRAM** (`/dev/zram0`, сжатие `zstd`, `50%` ОЗУ до `4096 МБ`, приоритет `100`). При отсутствии `zram.ko` на Ubuntu доустанавливается `linux-modules-extra-$(uname -r)`, а прежний `/swapfile` удаляется только после успешного запуска `zram-swap.service`.

### Адаптивные профили ресурсов по объёму ОЗУ

| Профиль | ОЗУ хоста | Лимит `conntrack` | Буферы `rmem/wmem` | Xray `GOMEMLIMIT` (`GOGC`) | Xray `High / Max` | AGH `GOMEMLIMIT` / `High / Max` (`tmpfs`) | FastAPI `High / Max` |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Micro** | `< 750 МБ` | `32 768` | `16 МБ` | `75MiB` (`30`) | `150M / 220M` | `100MiB` / `130M / 180M` (`16M`) | `70M / 110M` |
| **Low-Memory** | `750–1399 МБ` | `131 072` | `64 МБ` | `110MiB` (`50`) | `220M / 320M` | `210MiB` / `260M / 340M` (`32M`) | `90M / 150M` |
| **Standard** | `1400–3499 МБ` | `262 144` | `64 МБ` | `280MiB` (`70`) | `380M / 520M` | `260MiB` / `320M / 440M` (`32M`) | `110M / 170M` |
| **High-Load** | `3500–7499 МБ` | `524 288` | `64 МБ` | `1024MiB` (`100`) | `1400M / 1800M` | `512MiB` / `650M / 850M` (`64M`) | `150M / 250M` |
| **Enterprise** | `>= 7500 МБ` | `524 288` | `64 МБ` | `2048MiB` (`100`) | `2800M / 3500M` | `768MiB` / `1024M / 1280M` (`64M`) | `180M / 280M` |

> **Для малых VPS (512 МБ – 1.5 ГБ ОЗУ):** на `512 МБ` обязателен дисковый `/swapfile`, а установку AdGuard Home лучше пропустить. При ОЗУ `< 1800 МБ` сборка DKMS `amneziawg` переводится в 1 поток (`-j1`).

### Политика Zero-Log, безопасность ОС и целостность поставок
* Журналы `systemd-journald` пишутся в RAM (`Storage=volatile`, `8–16 МБ`), `rsyslog` отключён и замаскирован, дисковые логи (`/var/log/auth.log*`, `syslog*`, `kern.log*`, `daemon.log*`) удаляются.
* В Nginx отключён `access_log`, в Xray заданы `access: "none"` и `loglevel: "warning"`.
* Включены `TCP BBR + FQ`, `tcp_fastopen = 3`, `tcp_mtu_probing = 1`, `net.mptcp.enabled = 0`, модуль `sctp` заблокирован. *(Примечание по `CVE-2026-98432`: это уязвимость use-after-free в TCP-стеке **ядра Linux**, а не баг Xray-core; `net.mptcp.enabled=0` снижает риск, но полноценным исправлением является обновление ядра ОС с перезагрузкой.)*
* Настроены приоритетный харденинг SSH (`/etc/ssh/sshd_config.d/00-00-hardening.conf`), скрытый ввод токенов/ключей Cloudflare (`read -rsp`), Fail2ban (`systemd` + `ufw`) и изоляция юнитов `systemd` (`ProtectSystem=strict`, `NoNewPrivileges=true`, `LimitNOFILE=1048576`). В `myprivatecloud-core.service` каталог `/etc/x-ui` включён в `ReadWritePaths` ради работы SQLite WAL (`-shm`).
* Проверка контрольных сумм: в скрипт зашиты SHA-256 для `RealiTLScanner v0.2.3`, `3X-UI v3.13.0` (`amd64`/`arm64`), `3X-UI v3.12.0` (`amd64`) и `Xray v26.11.9` (`amd64`); для остальных релизов выполняется сверка по внешним манифестам (`.sha256` / `.dgst` / `checksums.txt`). Зависимости `pip` зафиксированы по версиям (без `--require-hashes`), а исходники `amneziawg` при сборке из git клонируются без привязки к конкретному коммиту.

---

## 8. Подготовка сервера и запуск установки

Установщик умеет обновлять пакеты и ставить утилиты сам, но при желании это можно сделать заранее.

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
# Основной интерактивный запуск (Clean / Safe Migration / Add-On)
bash <(curl -fsSL https://raw.githubusercontent.com/Itman75/Nginx-L4-Stream-Router-Mask-for-3x-ui/main/install.sh)
```

```bash
# Локальный запуск с CLI-флагами Add-On режима (на уже развёрнутом сервере)
bash /root/install.sh --add-reality
bash /root/install.sh --add-xhttp
bash /root/install.sh --add-reality --add-xhttp
bash /root/install.sh --help
```

*(Одновременно может работать только один экземпляр установщика — блокировка `/var/run/hardened-master-engine-v40.lock`.)*

### Основные шаги интерактивного мастера

| Шаг | По умолчанию | Назначение |
| :--- | :--- | :--- |
| **Сетевая архитектура** | Авто по числу IP | `Single-IP`, `Dual-IP Full Isolation` (IP1/IP2) или `Dual-IP Split-Egress` |
| **Режим установки** | `1`, `2` или `3` | Чистая установка, `Safe Migration Mode` с бэкапом или `Add-On / Slave Mode` |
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
| **Политика миграции** | При `Safe Migration` | Включение `ML-KEM-768`, `flow` для xHTTP, привязка клиентов к новым инбаундам и сохранение кастомных `hosts` |
| **Хранение паролей** | `y` (можно скрыть) | Итоговая памятка сохраняется в `/root/vpn_credentials.txt` (`chmod 0600`) |

---

## 9. Приватный DNS AdGuard Home (DoH)

* **Веб-интерфейс:** `https://dns.yourdomain.online/` — доступен на контуре управления (`IP1`) только после входа через SSO-шлюз (посторонним отдаётся `404`).
* **Приватный DoH-адрес:**
  * в `Single-IP` / `Split-Egress`: `https://dns.yourdomain.online/dns-query/<AGH_CLIENT_ID>`;
  * в `Dual-IP Full Isolation`: `https://<NODE_DOMAIN>/dns-query/<AGH_CLIENT_ID>` (на `IP2`, без связывания с доменом админки).
  * Запросы на `/dns-query` без разрешённого `ClientID` получают `404`.
* **DNS самого сервера:** `systemd-resolved` отключается и маскируется, `/etc/resolv.conf` переводится на `127.0.0.1` с блокировкой перезаписи со стороны `dhclient` и `NetworkManager`. При отключении AGH во время миграции `/etc/resolv.conf` автоматически возвращается к рабочему системному или внешнему DNS.
* **Телеметрия AGH:** при включении опции статистика и журнал запросов пишутся только в память (`tmpfs /run/adguardhome`, ротация 24 часа); при выключении запись логов отключена.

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
      "target": "www.tixeo.com:443",
      "dest": "www.tixeo.com:443",
      "serverNames": ["www.tixeo.com"],
      "privateKey": "ANONYMIZED_REALITY_PRIVATE_KEY",
      "minClientVer": "0.0.0",
      "maxClientVer": "",
      "maxTimediff": 0,
      "shortIds": ["0123456789abcdef"],
      "mldsa65Seed": "",
      "settings": {
        "publicKey": "ANONYMIZED_REALITY_PUBLIC_KEY",
        "fingerprint": "firefox",
        "serverName": "www.tixeo.com",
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
        "sni": "www.tixeo.com",
        "remark": "REALITY Classic (www.tixeo.com)"
      }
    ]
  }
}
```
*(Вместо `www.tixeo.com` подставляется выбранный внешний SNI из `RealiTLScanner` или замера RTT; в `Dual-IP Full Isolation` рекомендуется указывать независимый домен для `dest` вместо `edge.yourdomain.online`.)*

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
    "finalmask": {
      "quicParams": {
        "congestion": "brutal",
        "bbrProfile": "aggressive",
        "brutalUp": "500 mbps",
        "brutalDown": "500 mbps",
        "initStreamReceiveWindow": 8388608,
        "maxStreamReceiveWindow": 8388608,
        "initConnectionReceiveWindow": 20971520,
        "maxConnectionReceiveWindow": 20971520,
        "maxIncomingStreams": 1024,
        "disablePathMTUDiscovery": false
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
*(Диапазоны `H1..H4` генерируются случайно внутри указанных интервалов и перемешиваются при каждой чистой установке.)*

---

## 12. Автообслуживание и аудит

### Еженедельное обслуживание (`system-autoupdate.timer`)
* Запускается каждое воскресенье около `04:00 UTC`.
* Резервирует `awg0`, `x-ui.db` и `/etc/nginx` (при обновлении Nginx) в `/var/backups/vpn-autoupdate` (хранятся 28 дней).
* Обновляет Nginx отдельно с обязательной проверкой `nginx -t`: при ошибке новый каталог переносится в `/etc/nginx.failed_<TS>`, автоматически возвращается снимок `${BACKUP_DIR}/nginx_cfg_<TS>`, выполняется `reload`, а перезагрузка сервера блокируется.
* **Защита ядра (Circuit Breaker):** перед перезагрузкой на новое ядро Linux проверяется компиляция модуля `amneziawg` (включая патч PR #265). При сбое сборки перезагрузка отменяется.

### Аудит безопасности и устойчивости к DPI (`/usr/local/bin/hardcore_dpi_audit.sh`)
Устанавливается в конце настройки (опционально) и поддерживает флаги `--mode local`, `--mode remote`, `--test-ratelimit` и `--public` (анонимный отчёт без IP, доменов и секретных путей):
* **Внешние проверки (`R1–R6`):** изоляция внутренних портов, IPv6, `h2c` и Open Proxy (на IP1 и IP2 в `Dual-IP`), поведение порта `80`, Zero-SNI / IP-SNI / Random-SNI Shield, отказ TLS 1.0/1.1, проверка PQ `X25519MLKEM768` и паритета Steal/Main, фильтрация 22 краулеров/AI-агентов, заголовки OWASP, утечки внутренних/внешних IP (включая `adm_loc_ip`, `vpn_loc_ip`, `vpn_pub_ip`), унифицированный `404` (`R4-11`), проверка xHTTP, закрытость `/dns-query` без `ClientID` на IP1 и IP2 (`R5-03`), QUIC Hy2 и тишина UDP на портах AWG. *(Примечание: ряд проверок `R2-02`, `R2-06`, `R3-06`, `R4-02..R4-07`, `R4-10`, `R4-11` в `dual_iso` выполняется только для IP1; при необходимости проверьте IP2 отдельно через `--mode remote --target <NODE_DOMAIN> --target-ip <IP2>`.)*
* **Локальные проверки (`L1–L4`):** эталон **всех** включённых локальных `xHTTP`-инбаундов (`L1-01`: `ML-KEM-768`, `Vision`, `xmux`, `listen=127.0.0.1`; в `discover()` корректно сопоставляются порт и путь при нескольких инбаундах), маскировка Hy2, REALITY (`#7280`), целостность `x-ui.db` (`L1-08`) и `routing.rules` (`L1-06`), актуальность Nginx (`>= 1.31.11` / `1.30.9`) и Xray (`>= v26.12.22`, с корректной пометкой, что `CVE-2026-98432` относится к ядру Linux), блокировка `sctp`, параметры AWG, DNS, `sshd -T`, BBR/TCPMSS/Fail2ban, сверка правил UFW с живыми сокетами (`L3-05`), Zero-Log, права `<= 0600` и sandboxing юнитов `systemd`.
* **Изоляция Dual-IP (`D1-01..D1-04`):** закрытие VPN-портов/SNI нод на IP1, отсутствие админки/SSO на IP2, проверка фавиконов, IPv6 и общего корня доменов, проверка `sendThrough`, `direct-local`, `SNAT` и живого исходящего IP2.

---

## 13. Повседневная диагностика

```bash
# 1. Статус основных служб и валидность конфигураций Nginx / Xray
nginx -t && systemctl status nginx x-ui myprivatecloud-core --no-pager
XRAY_LOCATION_ASSET=/usr/local/x-ui/bin /usr/local/x-ui/bin/xray -test -config /usr/local/x-ui/bin/config.json

# 2. Сокеты Nginx в оперативной памяти и каталоги заглушек
ls -la /dev/shm/nginx-*.sock /var/www/steal/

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

# 7. Проверка UFW, NAT, MSS Clamping (IPv4/IPv6) и PBR (для Dual-IP)
ufw status verbose
systemctl status network-mss-clamp --no-pager
iptables -t nat -S HARDENED_NAT
iptables -t mangle -S HARDENED_MSS
ip6tables -t mangle -S HARDENED_MSS6 2>/dev/null || true
ip rule show && ip route show table 200

# 8. Проверка Zero-Log, Swap/ZRAM и квот AdGuard Home
swapon --show
command -v zramctl >/dev/null && zramctl || true
findmnt -T /run/adguardhome 2>/dev/null || true
systemctl is-active rsyslog 2>/dev/null || echo "rsyslog masked/inactive OK"
ls -la /var/log/journal 2>/dev/null || echo "journald volatile OK"

# 9. Запуск аудита безопасности и DPI (полный или анонимный вывод)
/usr/local/bin/hardcore_dpi_audit.sh --mode local --test-ratelimit
/usr/local/bin/hardcore_dpi_audit.sh --mode local --public

# 10. Просмотр оперативных логов служб (в RAM)
journalctl -u x-ui -n 50 --no-pager
journalctl -u myprivatecloud-core -n 30 --no-pager
```

---

## 14. Резервное копирование и восстановление

В архив включаются базы, сертификаты, конфиги служб, сайты-маскировки, скрипты и юниты `systemd`. Логи, `/opt/AdGuardHome/data/*`, сокеты `/dev/shm/*`, бинарники Xray/AGH и окружение `/opt/myprivatecloud/venv` не копируются, чтобы архив оставался компактным (при переносе на чистый хост окружение и бинарники переустанавливаются через `install.sh`).

### Создание резервной копии
```bash
python3 -c "import sqlite3; c=sqlite3.connect('/etc/x-ui/x-ui.db'); c.execute('PRAGMA wal_checkpoint(TRUNCATE);'); c.close()" 2>/dev/null || true

BACKUP_ARCHIVE="/root/backup_myprivatecloud_$(date +%F_%H%M%S).tar.gz"
tar -C / -czvf "$BACKUP_ARCHIVE" \
  --ignore-failed-read \
  etc/x-ui \
  etc/default/x-ui \
  etc/nginx \
  etc/letsencrypt \
  etc/ssl/acme \
  etc/ssl/emergency \
  etc/amnezia/amneziawg \
  etc/myprivatecloud \
  opt/AdGuardHome/AdGuardHome.yaml \
  var/www/html \
  var/www/steal \
  var/www/node \
  var/www/.mpc_used_decoy_themes \
  etc/ufw/before.rules \
  etc/ufw/before6.rules \
  etc/ufw/after.init \
  etc/sysctl.d/99-hardened-network.conf \
  etc/security/limits.d/99-proxy-limits.conf \
  etc/ssh/sshd_config.d \
  etc/fail2ban \
  etc/systemd/journald.conf.d \
  etc/modules-load.d/99-hardened-net.conf \
  etc/modules-load.d/amneziawg.conf \
  etc/modules-load.d/zram.conf \
  etc/modprobe.d/99-disable-sctp.conf \
  etc/systemd/system/x-ui.service.d \
  etc/systemd/system/nginx.service.d \
  etc/systemd/system/AdGuardHome.service.d \
  etc/systemd/system/ufw.service.d \
  etc/systemd/system/myprivatecloud-core.service \
  etc/systemd/system/network-mss-clamp.service \
  etc/systemd/system/network-pbr-dual.service \
  etc/systemd/system/network-rps.service \
  etc/systemd/system/run-adguardhome.mount \
  etc/systemd/system/zram-swap.service \
  etc/systemd/system/system-autoupdate.service \
  etc/systemd/system/system-autoupdate.timer \
  usr/local/bin/apply-mss-clamp.sh \
  usr/local/bin/apply-dual-pbr.sh \
  usr/local/bin/myprivatecloud_utils.py \
  usr/local/bin/myprivatecloud_core.py \
  usr/local/bin/system-autoupdate.sh \
  usr/local/bin/zram-swap.sh \
  usr/local/bin/hardcore_dpi_audit.sh \
  root/amneziawg-client.conf \
  root/vpn_credentials.txt 2>/dev/null || true
chmod 0600 "$BACKUP_ARCHIVE"
```

### Восстановление из архива
```bash
ARCHIVE="/root/backup_myprivatecloud_ИМЯ_АРХИВА.tar.gz"
systemctl stop x-ui nginx AdGuardHome myprivatecloud-core awg-quick@awg0 2>/dev/null || true
rm -f /etc/x-ui/x-ui.db-wal /etc/x-ui/x-ui.db-shm
tar -xpzf "$ARCHIVE" -C /
chmod 0700 /etc/x-ui /etc/myprivatecloud /etc/amnezia/amneziawg 2>/dev/null || true
chmod 0600 /etc/x-ui/x-ui.db /etc/myprivatecloud/* /etc/amnezia/amneziawg/awg0.conf /etc/amnezia/amneziawg/clients.json /opt/AdGuardHome/AdGuardHome.yaml /root/amneziawg-client.conf /root/vpn_credentials.txt 2>/dev/null || true
systemctl daemon-reload
sysctl --system >/dev/null 2>&1 || true
ufw reload >/dev/null 2>&1 || true
nginx -t
XRAY_LOCATION_ASSET=/usr/local/x-ui/bin /usr/local/x-ui/bin/xray -test -config /usr/local/x-ui/bin/config.json
systemctl start nginx x-ui AdGuardHome myprivatecloud-core awg-quick@awg0 network-mss-clamp
systemctl start network-pbr-dual network-rps zram-swap system-autoupdate.timer 2>/dev/null || true
```

---

## 15. Лицензия

Проект распространяется под лицензией **MIT** ([LICENSE](LICENSE)).

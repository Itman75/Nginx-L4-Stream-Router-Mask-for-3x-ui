# Hardened Master Engine v4.2 (MyPrivateCloud Ultra)

[![Platform: Ubuntu 22.04+ | Debian 12+ / 13+](https://img.shields.io/badge/Platform-Ubuntu%2022.04%2B%20%7C%20Debian%2012%2B%20%2F%2013%2B-orange.svg)](#)
[![Arch: x86_64 | ARM64](https://img.shields.io/badge/Arch-x86__64%20%7C%20ARM64-lightgrey.svg)](#)
[![Xray-core: v26.11.9 Pinned](https://img.shields.io/badge/Xray--core-v26.11.9%20Pinned-blue.svg)](#)
[![Nginx Mainline: 1.31.11+](https://img.shields.io/badge/Nginx-1.31.11%2B-009639.svg)](#)
[![Crypto: ML--KEM--768](https://img.shields.io/badge/Crypto-ML--KEM--768%20(FIPS%20203)-success.svg)](#)
[![Transport: H2 xHTTP + Vision](https://img.shields.io/badge/Transport-H2%20xHTTP%20%2B%20Vision-purple.svg)](#)
[![VPN: Kernel AmneziaWG](https://img.shields.io/badge/VPN-Kernel%20AmneziaWG%20(DKMS)-red.svg)](#)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](#)

Комплексный установщик защищённого прокси-сервера и VPN-шлюза для **Ubuntu 22.04+ / 24.04+ / 26.04+** и **Debian 12+ / 13+** на архитектурах **x86_64** и **ARM64** (включая облачные ядра `-cloud-amd64` / `-cloud-arm64` и Ubuntu HWE).

Скрипт разворачивает единый узел на базе **Nginx Mainline 1.31.11+**, **3X-UI** и **Xray Core v26.11.9**:
* **VLESS xHTTP** поверх нативного HTTP/2 (`stream-one` + `xmux`) с постквантовым шифрованием **ML-KEM-768**, `xtls-rprx-vision` и адаптивными буферами H2/Stream под объём ОЗУ сервера;
* **VLESS REALITY** в двух вариантах: *Steal-Oneself* (маскировка под собственный поддомен) и *Classic* (под внешний доверенный домен с опциональным умным подбором соседа по подсети через **RealiTLScanner v0.2.3**);
* **Hysteria 2** (QUIC) и **AmneziaWG** в двух реализациях — быстрый модуль ядра Linux (`awg0`, совместим с ядрами `6.12+` / `7.0+`) и встроенный стек `AmneziaWG v3.2` в 3X-UI;
* **Приватный DNS AdGuard Home (DoH)** с доступом строго по секретному `ClientID`;
* **Сайт-маскировку My Private Cloud** со скрытым входом администратора, хранение логов исключительно в оперативной памяти (Zero-Log), фаервол UFW с авторемонтом при миграции, еженедельное безопасное обновление системы и комплексный аудит безопасности и защиты от DPI.

---

## Содержание

1. [Как устроена сеть](#1-как-устроена-сеть)
2. [Порты и службы](#2-порты-и-службы)
3. [Чистая установка и безопасное обновление](#3-чистая-установка-и-безопасное-обновление)
4. [Протоколы и маскировка трафика](#4-протоколы-и-маскировка-трафика)
5. [Маршрутизация, NAT и фаервол](#5-маршрутизация-nat-и-фаервол)
6. [Сайт-маскировка и скрытый вход администратора](#6-сайт-маскировка-и-скрытый-вход-администратора)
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

## 1. Как устроена сеть

Вся входящая нагрузка разделена на два независимых потока: единый TCP-вход на порту `443` и выделенные UDP-порты для скоростных VPN-протоколов. Все внутренние панели и бэкенды слушают только `127.0.0.1` или сокеты в памяти и недоступны из интернета напрямую.

1. **TCP-контур (`80/tcp` и `443/tcp`):**
   * **Порт `80/tcp`:** используется только для автоматического получения сертификатов Let's Encrypt (`/.well-known/acme-challenge/`). Запросы к основному домену перенаправляются на HTTPS (`301`), все остальные обращения сбрасываются без ответа (`return 444`).
   * **Порт `443/tcp` (маршрутизатор Nginx Stream):** анализирует имя сервера (SNI) ещё до расшифровки TLS и с адаптивным `proxy_buffer_size` отправляет трафик по нужному адресу:
     * случайный мусор и обычный HTTP на порту `443` сбрасываются в `nginx-drop.sock`;
     * запросы к основному домену и поддомену AdGuard Home уходят во внутренний HTTPS-сервер Nginx (`/dev/shm/nginx-http.sock`);
     * трафик поддомена Steal-REALITY (`cdn.yourdomain.online`) идёт в Xray (`127.0.0.1:45443`), а при несовпадении ключей возвращается на резервный сайт Nginx (`127.0.0.1:9443`, каталог `/var/www/steal`);
     * трафик с внешним SNI Classic REALITY идёт в Xray (`127.0.0.1:46443`);
     * обращения напрямую по IP, без SNI или с чужим доменом отклоняются разрывом TLS-рукопожатия (`ssl_reject_handshake on`);
     * неизвестные пути на основном домене проходят фазу `PREACCESS` (`limit_req zone=scan burst=3 nodelay`) перед `try_files /.__mpc_404__ =404;` — при переборе отдаётся `429` с нейтральным телом `/404.html`.

2. **UDP-контур (выделенные IPv4-порты):**
   * **Hysteria 2 (`40443/udp`):** работает по протоколу QUIC (TLS 1.3), при обычном HTTP-обращении маскируется через локальную заглушку `127.0.0.1:8088`.
   * **Нативный AmneziaWG (`41443/udp`, интерфейс `awg0`):** работает на уровне ядра Linux (подсеть `10.9.0.0/24`).
   * **3X-UI AmneziaWG v3.2 (`42443/udp`):** встроенный туннель внутри 3X-UI (подсеть `10.8.1.0/24`).

```mermaid
flowchart TD
    ClientTCP["Входящий TCP трафик"] -->|80 / 443 tcp| NginxL4["Nginx L4 Stream (:443 reuseport)"]
    ClientUDP["Входящий UDP трафик"] -->|40443 / 41443 / 42443 udp| UFW["UFW (IPv4 UDP) + NAT / MSS Clamping"]

    subgraph TCP_Plane ["TCP-контур (порты 80 и 443)"]
        P80["Порт :80"] -->|ACME HTTP-01| Webroot["/.well-known/acme-challenge/"]
        P80 -->|PRIMARY_DOMAIN| Redir301["301 HTTPS"]
        P80 -->|Прочие / IP| Drop444["Сброс (444)"]

        NginxL4 -->|"Не-TLS / Мусор"| DropSock["unix:/dev/shm/nginx-drop.sock"]
        NginxL4 -->|"SNI: cdn.*"| XraySteal["Xray Steal REALITY :45443"]
        NginxL4 -->|"SNI: внешний"| XrayClassic["Xray Classic REALITY :46443"]
        NginxL4 -->|"SNI: PRIMARY / AGH / _"| HttpSock["unix:/dev/shm/nginx-http.sock"]

        XraySteal -->|"Fallback (PROXY v1)"| Fb9443["Nginx Fallback :9443 (/var/www/steal)"]
        XrayClassic -->|"Внешний Fallback"| ExtTarget["Целевой сайт :443"]

        HttpSock -->|"Без SNI / IP / Чужой SNI"| ZeroSNI["Разрыв TLS (ssl_reject_handshake)"]
        HttpSock -->|"TLS 1.2/1.3 + HTTP/2"| NginxL7["Nginx L7 Reverse Proxy"]

        NginxL7 -->|"URI: /"| Decoy["Сайт-маскировка (/var/www/html)"]
        NginxL7 -->|"URI: /api/v1/myprivatecloud/"| Core["Шлюз входа и awg0 :20443"]
        NginxL7 -->|"URI: /my-3x-panel/"| PanelUI["Панель 3X-UI :10443"]
        NginxL7 -->|"URI: /my-post-key/"| SubSrv["Подписки 3X-UI :55443"]
        NginxL7 -->|"URI: /Stream-One-Path/ (POST)"| Xhttp["Xray VLESS xHTTP :50443"]
        NginxL7 -->|"SNI: dns.* (/dns-query/ClientID)"| AGH["AdGuard Home :3000 / :53"]
        NginxL7 -->|"Прочие URI"| ScanLimit["limit_req zone=scan -> 429 / 404"]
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
| **ACME / Редирект** | `80/tcp` | Открыт | Проверка Certbot, `301` на HTTPS, `444` для всего остального |
| **Nginx Stream** | `443/tcp` | Открыт | Единая входная точка для HTTPS, xHTTP и REALITY |
| **Nginx HTTPS Socket** | `/dev/shm/nginx-http.sock` | Только локально | Обработка HTTPS в RAM |
| **Nginx Drop Socket** | `/dev/shm/nginx-drop.sock` | Только локально | Сброс невалидного трафика на порту `443` |
| **Steal Fallback** | `127.0.0.1:9443` | Только локально | Резервный сайт для Steal-REALITY (`/var/www/steal`) |
| **Заглушка Hysteria 2** | `127.0.0.1:8088` | Только локально | Локальный сайт-маскировка для QUIC `masquerade` |
| **MyPrivateCloud Core** | `127.0.0.1:20443` | Только локально | Скрытая авторизация (SSO) и управление пирами `awg0` |
| **Панель 3X-UI** | `127.0.0.1:10443` | Только локально | Веб-панель 3X-UI (открывается через секретный путь Nginx) |
| **Сервер подписок** | `127.0.0.1:55443` | Только локально | Генерация ссылок Base64 / JSON / Clash |
| **VLESS xHTTP** | `127.0.0.1:50443` | Только локально | Поток HTTP/2 + ML-KEM-768 + `xtls-rprx-vision` |
| **VLESS Steal REALITY** | `127.0.0.1:45443` | Только локально | Инбаунд Steal-Oneself для поддомена `cdn.*` |
| **VLESS Classic REALITY** | `127.0.0.1:46443` | Только локально | Инбаунд под внешний домен (опционально) |
| **Xray API / Метрики** | `127.0.0.1:62789` / `:11111` | Только локально | Служебное управление и статистика трафика |
| **AdGuard Home Web** | `127.0.0.1:3000` | Только локально | Панель AGH (открывается только после входа через SSO) |
| **AdGuard Home DNS** | `127.0.0.1:53`, `10.9.0.1:53` | Loopback / `awg0` | Системный DNS сервера и DNS для клиентов `awg0` |
| **Hysteria 2** | `40443/udp` | Открыт (IPv4) | QUIC-туннель (TLS 1.3, `h3`) |
| **Kernel AmneziaWG** | `41443/udp` (`awg0`) | Открыт (IPv4) | Ядерный AmneziaWG (`10.9.0.0/24`) |
| **3X-UI AmneziaWG v3.2** | `42443/udp` | Открыт (IPv4) | Встроенный инбаунд AWG v3.2 (`10.8.1.0/24`) |

---

## 3. Чистая установка и безопасное обновление

### Режим 1: Чистая установка (`Clean Install`)
Используется на новом сервере (или при выборе сброса старой конфигурации). Очищает старые таблицы `x-ui.db`, сбрасывает унаследованные переменные `config.env`, запрашивает разрешение на сброс `AdGuardHome.yaml` и `awg0.conf`, генерирует свежие ключи и создаёт готовые тестовые профили (`Test` и `AWG-v3-Client`).

### Режим 2: Безопасное обновление (`Safe Migration Mode`)
Если на сервере уже найдена база `x-ui.db`, мастер предлагает перенести её без потери данных. Перед началом работы выполняется чекпоинт WAL и создаётся полный архив `/root/backup_before_migration_*.tar.gz` (`chmod 0600`):
1. **Сохраняются все пользователи:** UUID, пароли, токены подписок `subId`, квоты, счётчики трафика и имена профилей остаются нетронутыми; при перестройке инбаундов записи `client_traffics` перепривязываются к активным инбаундам (`UPDATE OR IGNORE`) без обнуления статистики.
2. **Контролируемое обновление ПО и откат:**
   * при согласии обновляется бинарник 3X-UI с проверкой `.sha256` (база `x-ui.db` не перезаписывается; при сбое выполняется автоматический откат из `x-ui.pre_upd.bak` с запуском службы);
   * определение установленного бинарника Xray поддерживает как `x86_64`, так и `ARM64` (`xray`, `xray-linux-amd64`, `xray-linux-arm64`, `xray-linux-arm64-v8a`); если стоит версия новее `v26.11.9`, мастер предложит не откатывать её;
   * для архивов Xray (`.dgst`), AdGuard Home (`checksums.txt`) и геобаз (`.sha256sum` во временном каталоге `$WORK_DISK_TMP`) выполняется обязательная сверка SHA-256;
   * при недоступности ветки Debian `testing`/`forky` на `nginx.org` выполняется fallback на `trixie` (и только затем на `bookworm`); при версии Nginx ниже CVE-уровня (`1.31.11` mainline / `1.30.9` stable) требуется явное подтверждение администратора;
   * при отсутствии сертификата Let's Encrypt аварийные self-signed сертификаты изолируются в `/etc/ssl/emergency/`, чтобы не мешать дальнейшему выпуску настоящих сертификатов; для `acme.sh` устанавливается deploy-hook `/etc/ssl/acme/nginx-reload.sh` (аналогично Certbot), который проверяет `nginx -t` и автоматически заменяет emergency-пути на боевые сертификаты.
3. **Автоматическое приведение настроек к актуальному стандарту:**
   * раздельная валидация TCP-портов Шага 3 (`xui_panel`) и Шага 4 (`xray`) исключает коллизии между панелью/подписками и инбаундами Xray;
   * отключение в базе тех протоколов, которые вы решили выключить при миграции, и ожидание готовности сокетов `PANEL_PORT`/`SUB_PORT` при откате `AWG v3.2`;
   * сохранение формата пути `xHTTP` (со слэшем на конце или без), чтобы уже подключённые клиенты не отвалились;
   * перенос/выбор политики `flow` для xHTTP (`xtls-rprx-vision` вместе с `ML-KEM-768`), исправление `externalProxy` для Steal и корректная запись нескольких портов REALITY в таблицу `hosts`;
   * бережная очистка таблицы маршрутизации `xrayTemplateConfig` от пустых/устаревших правил (без затирания пользовательских исходящих, балансиров и `routing.domainStrategy`);
   * обновление `AdGuardHome.yaml` под формат `schema_version: 34` (независимо от 2- или 4-пробельных отступов YAML, с учётом выбранного `GEO_PROFILE`, обработкой `persistent: null`/`~` и сохранением пользовательских списков `ignored`, `trusted_proxies` и `allowed_clients`).

---

## 4. Протоколы и маскировка трафика

* **VLESS xHTTP (`in-xhttp-stream`):**
  * работает строго по HTTP/2 (`POST`-запросы, остальные методы получают `404`), с отключённой буферизацией (`proxy_request_buffering off; proxy_buffering off;`), согласованными буферами HTTP/2 (`http2_recv_buffer_size`, `http2_body_preread_size`, `http2_chunk_size`), локальными буферами `location` и адаптивным пулом постоянных соединений Nginx (`keepalive 32/64/128`, `keepalive_requests 100000`, `keepalive_timeout 300s`);
  * постквантовая пара ключей (`decryption` / `encryption`) генерируется командой `$XRAY_BIN vlessenc` (алгоритм **ML-KEM-768**), включено мультиплексирование `xmux` (`maxConnections: "1-3"` при чистой установке / `"2-3"` при миграции, `hKeepAlivePeriod: 3000`) и обфускация длины заголовком `X-Amz-Meta-Trace` (`120–1120` байт);
  * в клиентской ссылке фиксируются `alpn: ["h2"]` и отпечаток `firefox`.
  * *Примечание по внешнему TLS Nginx:* гибридная кривая `X25519MLKEM768` на уровне самого Nginx активируется автоматически при системном **OpenSSL 3.5+** (Debian 13 / Ubuntu 26.04+). На Ubuntu 24.04 (`OpenSSL 3.0.13`) Nginx работает с `X25519`, а постквантовый туннель VLESS `ML-KEM-768` внутри Xray работает полностью независимо от версии OpenSSL в системе.
* **VLESS Steal-Oneself REALITY (`in-steal-reality`):** маскируется под ваш собственный поддомен (например, `cdn.yourdomain.online`); посторонний трафик прозрачно перенаправляется на локальный Nginx (`127.0.0.1:9443`).
* **VLESS Classic REALITY (`in-classic-reality`, опционально):**
  * при включении мастер предлагает просканировать `/24` подсеть вашего VPS утилитой **`XTLS/RealiTLScanner v0.2.3`** (опционально `[y/N]`, строго ограниченный `/24` CIDR, `16` потоков, таймаут `25с`, проверка SHA-256 бинарника с немедленным удалением после скана);
  * результаты фильтруются по `TLS 1.3 + h2`, `X25519`/`X25519MLKEM768`, размеру сертификата `<= 7500B`, отсеву заглушек/DDNS/чужих REALITY (`A-запись == IP из скана`) и живому замеру задержки с выдачей пронумерованного списка до 8 лучших кандидатов;
  * если сканирование пропущено или не дало кандидатов, автоматически запускается замер глобальных европейских B2B/ВКС SNI (`www.tixeo.com`, `meet.opentalk.eu`, `kmeet.infomaniak.com`, `app.alfaview.com` — с исключением зон `.ru/.ir/.cn`, Cloudflare и массовых техногигантов `apple/icloud/google/microsoft/nvidia/samsung`).
* **Hysteria 2 (`in-hysteria2`):** быстрый QUIC-туннель на выделенном UDP-порту с проксированием заглушки на `127.0.0.1:8088` и автоматическим перезапуском при продлении сертификата.
* **AmneziaWG (`awg0` и `in-awg-v3`):**
  * единые параметры обфускации: `MTU = 1360`, `Jc = 4`, `Jmin = 40`, `Jmax = 70`, `S1 = 48`, `S2 = 60`, `S3 = 32`, `S4 = 16`, непересекающиеся диапазоны `H1..H4` и стартовый пакет маскировки `I1` длиной ровно `1200` байт;
  * поддерживаются ядра Linux `6.12+` и `7.0+` (автоматический патч совместимости PR #265), проверка релизов PPA для Ubuntu 26.04 (`resolute`), контроль совпадения протокола ядра и утилиты `awg` (UAPI v3 / `HeaderProtectionKey`), а при сбое сборки или запуска — автоматический откат настроек из базы;
  * инбаунд `in-awg-v3` исключён из общих подписок (`exclude_from_sub = 1`) — конфиги выдаются отдельно для `AWG-v3-Client`.

---

## 5. Маршрутизация, NAT и фаервол

* **Автопоиск сетевой карты:** скрипт по таблице маршрутов ядра определяет реальный внешний интерфейс сервера (игнорируя `docker*`, `veth*`, `wg*`, `awg*`, `tun*` и др.).
* **Чистая маршрутизация в Xray (совместимость с исходящими и балансировщиками):**
  * для прямого исходящего трафика `direct` в Xray принудительно зафиксирован стек IPv4;
  * в таблицу правил `routing.rules` записываются только валидные правила с явными условиями (`api`, `xui-dns-allow` на `127.0.0.1:53` при включённом AGH, `geoip:private -> blocked`, `bittorrent -> blocked`) без инъекции правила `source -> direct`, которое конфликтовало с веб-интерфейсом 3X-UI (`#7385`) при добавлении пользовательских `outbounds` и балансировщиков;
  * трафик нативного `awg0` (`10.9.0.0/24`) маршрутизируется ядром Linux через `HARDENED_NAT`, а трафик `in-awg-v3` (`10.8.1.0/24`) после фильтров приватных сетей и пользовательских правил уходит в `direct` (`outbounds[0]`) по умолчанию.
* **Фаервол UFW и MSS Clamping:**
  * открыты только порт SSH, `80/tcp`, `443/tcp`, активные UDP-порты (строго на `0.0.0.0/0`, без асимметричных IPv6-правил) и DNS `53` строго внутри `awg0`; устаревшие правила UFW автоматически зачищаются, чтобы закрытые порты не отвечали сканерам;
  * на уровне фильтров отбрасываются повреждённые пакеты (`INVALID`) и запрещён перекрёстный трафик между подсетями `awg0` и `awg-v3`;
  * скрипт `/usr/local/bin/apply-mss-clamp.sh` (связанный с `ufw.service`) идемпотентно настраивает NAT (`MASQUERADE`) и фиксирует `TCPMSS = 1320` для пакетов AmneziaWG, устраняя проблемы с открытием тяжёлых сайтов.

---

## 6. Сайт-маскировка и скрытый вход администратора

* **Две изолированные витрины:**
  * Основной домен (`/var/www/html`) отображает нейтральный сайт «My Private Cloud» (на русском языке для серверов в РФ и на английском для зарубежных). Скрипты, валидная HTML5-разметка и CSS собраны локально без внешних CDN и шрифтов, а на уровне Nginx включены строгие заголовки безопасности (`CSP`, `HSTS preload`, `X-Frame-Options: DENY`), точная фильтрация сканеров/ботов по границам слов (`\bfetch\b`, `\bphp\b`, `\bruby\b`) и Rate-Limit защита (`zone=scan` через `try_files /.__mpc_404__ =404;`).
  * Поддомен Steal-REALITY (`/var/www/steal`) отдаёт собственный минималистичный сайт с уникальным `favicon.svg`, отдельным `robots.txt` и закрытой папкой `/assets/` (`404`), чтобы сканеры не могли связать его с основным доменом.
* **Единый вход (SSO) без лишних путей:**
  * Нажатие кнопки **«Авторизация»** / **«Authorization»** открывает форму входа; после проверки пароля (с защитой от перебора) в памяти браузера открывается меню доступа к **3X-UI**, управлению узлами **AmneziaWG (`awg0`)** и **AdGuard Home**;
  * Стойкий HMAC-ключ `/etc/myprivatecloud/sso.key` генерируется в формате 64-символьного hex (без риска обрезки байтов при чтении, с сохранением совместимости с прежними 32-байтными ключами);
  * При выходе из меню сбрасываются сессии сразу всех трёх служб (`3x-ui`/`session`/`x-ui`, `agh_sso_token`, `agh_session`), а токен отзывается на сервере (`revoked_tokens.json` с `flock`);
  * Для пиров `awg0`, у которых сервер не хранит приватный ключ (импортированных вручную), скачивание `.conf`/QR безопасно отклоняется с кодом `409`, для новых — отдаётся готовый файл `.conf` и QR-код.

---

## 7. Системные требования, Swap/ZRAM и профили ОЗУ

### Требования к серверу
* **ОС:** чистый или рабочий сервер на **Ubuntu 22.04 / 24.04 / 26.04 LTS** или **Debian 12 / 13** (права `root`).
* **Виртуализация:** для нативного `AmneziaWG (awg0)` требуется **KVM / Bare-Metal** (в контейнерах LXC/OpenVZ/Docker ядерный `awg0` и управление swap автоматически отключаются).
* **DNS:** A-записи доменов должны указывать напрямую на IPv4 сервера; проксирование Cloudflare («оранжевое облако») должно быть **выключено**.

### Автоматическая настройка Swap / ZRAM
* **При ОЗУ `< 1.5 ГБ` (`< 1400 МБ`, серверы 512 МБ и 1 ГБ):** мастер предлагает создать дисковый **`/swapfile`**:
  * `2048 МБ` — если свободно `>= 6144 МБ` на `/`;
  * `1024 МБ` — если свободно `>= 2560 МБ`;
  * `512 МБ` — на серверах с `512 МБ` ОЗУ при свободном месте от `1536 МБ`.
* **При ОЗУ `>= 1.5 ГБ` (`>= 1400 МБ`, серверы от 1.5 ГБ, 2 ГБ, 4 ГБ, 8+ ГБ):** рекомендуется **нативный ZRAM** (`/dev/zram0`, сжатие `zstd`, объём `50%` ОЗУ до `4096 МБ`, приоритет `100`). Перед запуском останавливаются и маскируются конфликтующие `zramswap.service` и `systemd-zram-setup@zram0.service`; если в облачном образе Ubuntu отсутствует модуль `zram.ko`, скрипт сам установит пакет `linux-modules-extra-$(uname -r)` и настроит `zram-swap.service` с чистым перезапуском и регистрацией в корневом namespace (не удаляя прежний `/swapfile` до подтверждения успешного старта ZRAM).

### Адаптивные профили ресурсов и памяти по объёму ОЗУ

| Профиль | ОЗУ хоста | Лимит `conntrack` | Буферы сети `rmem/wmem` | Xray `GOMEMLIMIT` (`GOGC`) | Xray `High / Max` | AGH `GOMEMLIMIT` / `High / Max` (`tmpfs`) | FastAPI `High / Max` |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Micro** | `< 750 МБ` (512 МБ) | `32 768` | `16 МБ` | `75MiB` (`30`) | `150M / 220M` | `100MiB` / `130M / 180M` (`16M`) | `70M / 110M` |
| **Low-Memory** | `750–1399 МБ` (1 ГБ) | `131 072` | `64 МБ` | `110MiB` (`50`) | `220M / 320M` | `210MiB` / `260M / 340M` (`32M`) | `90M / 150M` |
| **Standard** | `1400–3499 МБ` (1.5–2 ГБ) | `262 144` | `64 МБ` | `280MiB` (`70`) | `380M / 520M` | `260MiB` / `320M / 440M` (`32M`) | `110M / 170M` |
| **High-Load** | `3500–7499 МБ` (4 ГБ) | `524 288` | `64 МБ` | `1024MiB` (`100`) | `1400M / 1800M` | `512MiB` / `650M / 850M` (`64M`) | `150M / 250M` |
| **Enterprise** | `>= 7500 МБ` (8+ ГБ) | `524 288` | `64 МБ` | `2048MiB` (`100`) | `2800M / 3500M` | `768MiB` / `1024M / 1280M` (`64M`) | `180M / 280M` |

### Адаптивные профили буферов Nginx (H2 / xHTTP / Stream)

| Профиль | ОЗУ хоста | `worker_connections` | H2 (`recv` / `preread` / `chunk`) | xHTTP (`buf` / `buffers` / `busy` / `body`) | Upstream `keepalive` | Stream `proxy_buffer_size` |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Micro** | `< 750 МБ` | `16 384` | `512k` / `256k` / `32k` | `32k` / `8 32k` / `64k` / `256k` | `32` | `32k` |
| **Low-Memory / Standard** | `750–3499 МБ` | `65 535` | `1m` / `512k` / `64k` | `64k` / `8 64k` / `128k` / `512k` | `64` | `64k` |
| **High-Load / Enterprise** | `>= 3500 МБ` | `65 535` | `2m` / `1m` / `64k` | `128k` / `8 128k` / `256k` / `1m` | `128` | `128k` |

> **Заметка для малых VPS (512 МБ и 1.5 ГБ ОЗУ):** на `512 МБ` обязателен дисковый `/swapfile` (KVM), кэш AdGuard Home снижается до `2 МБ`, `journald` до `8 МБ`, а сам **AdGuard Home ставить не рекомендуется** во избежание активного свопинга. При ОЗУ `< 1800 МБ` (`512 МБ` и `1.5 ГБ`) сборка модулей ядра `amneziawg-dkms` автоматически переводится в 1 поток (`-j1`) для защиты от нехватки памяти. На `1 ГБ` и `1.5–2 ГБ` весь стек работает штатно, но с AGH на `1 ГБ` лучше оставлять строгий Zero-Log (`AGH_RAM_TELEMETRY=0`).

### Политика Zero-Log, Systemd Sandboxing и безопасность ОС
* Журналы `systemd-journald` хранятся только в памяти (`Storage=volatile`, `8–16 МБ`), служба `rsyslog` отключена и замаскирована, дисковые логи (`/var/log/auth.log*`, `syslog*`, `kern.log*`, `daemon.log*`) удалены.
* В Nginx отключён `access_log`, в Xray — `access: "none"`, `loglevel: "warning"`.
* Включены `TCP BBR + FQ`, `tcp_fastopen = 3`, `tcp_mtu_probing = 1`, `net.mptcp.enabled = 0`, модуль `sctp` заблокирован.
* Настроена приоритетная защита SSH (`/etc/ssh/sshd_config.d/00-00-hardening.conf` с детектом активного `ssh.socket` до `sshd -T`), Fail2ban на базе `systemd` + `ufw` и финальное закрепление прав `0600` на секретные файлы, включая `x-ui.db-wal` и `x-ui.db-shm`.
* Все ключевые службы (`nginx`, `x-ui`, `AdGuardHome`, `myprivatecloud-core`) изолированы директивами Systemd Sandboxing (`ProtectSystem=strict`, `ProtectHome=true`, `ProtectKernelModules=true`, `ProtectKernelTunables=true`, `NoNewPrivileges=true`, `LimitNOFILE=1048576`, `LimitNPROC=512`), а `myprivatecloud-core` дополнительно ограничен до `IPAddressAllow=localhost` и `CapabilityBoundingSet=CAP_NET_ADMIN`.

---

## 8. Подготовка сервера и запуск установки

Установщик умеет сам обновлять систему и ставить утилиты во время запуска, однако при желании (например, чтобы заранее обновить ядро и выполнить перезагрузку до старта деплоя) можно подготовить сервер вручную одной из команд ниже.

### Шаг 1. Подготовка ОС (по выбору — перед запуском установщика)

#### Вариант А — Обновление нового («голого») сервера
Полное обновление всех пакетов с очисткой неиспользуемых зависимостей и проверкой необходимости перезагрузки:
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

#### Вариант Б — Безопасное обновление уже работающего («боевого») сервера
Щадящее обновление с сохранением действующих конфигураций, проверкой состояния DKMS и системных юнитов:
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

*(Если вывелось `[!] Требуется reboot...`, выполните `reboot` перед следующим шагом.)*

### Шаг 2. Установка системных и диагностических утилит (опционально)

#### Вариант 1 — Оптимальный базовый набор (без тяжёлых компиляторов)
```bash
DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a \
  apt-get -o DPkg::Lock::Timeout=120 update && \
  DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a \
  apt-get -o DPkg::Lock::Timeout=120 install -y --no-install-recommends \
  curl ca-certificates gnupg unzip psmisc jq sqlite3 shellcheck python3 \
  bind9-dnsutils iproute2 mtr-tiny tcpdump iperf3 btop iftop tmux ncdu
```

#### Вариант 2 — Если сразу планируется сборка модулей ядра (`amneziawg-dkms`)
```bash
DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a \
  apt-get -o DPkg::Lock::Timeout=120 update && \
  DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a \
  apt-get -o DPkg::Lock::Timeout=120 install -y --no-install-recommends \
  curl ca-certificates gnupg unzip psmisc jq sqlite3 shellcheck python3 \
  bind9-dnsutils iproute2 mtr-tiny tcpdump btop iftop tmux ncdu \
  build-essential git dkms
```

### Шаг 3. Запуск установщика

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/Itman75/Nginx-L4-Stream-Router-Mask-for-3x-ui/main/install.sh)
```
*(Либо `bash /root/install.sh`, если скрипт уже сохранён на сервере локально.)*

### Основные вопросы мастера при установке

| Шаг | Значение по умолчанию | Назначение |
| :--- | :--- | :--- |
| **Режим** | `1` или `2` | Чистая установка или Safe Migration с сохранением клиентов |
| **Swap / ZRAM** | Авто по ОЗУ | `/swapfile` (`< 1.5 ГБ` RAM) или `ZRAM zstd` (`>= 1.5 ГБ` RAM) |
| **Сетевой профиль** | Авто по IP (`1` РФ / `2` Мир) | Подбор DNS, зеркал загрузки и языка сайта-маскировки |
| **Обновление и утилиты** | Авто по статусу хоста | Можно запустить шаги из терминала или пропустить, если уже сделали вручную |
| **Основной домен** | — | Домен для HTTPS, панели 3X-UI, подписок и xHTTP (нельзя указывать в Steal) |
| **Панель 3X-UI** | `10443`, `/my-3x-panel/` | Локальный порт (с контролем коллизий Xray), секретный путь и логин (`[a-zA-Z0-9._-]+`) |
| **Сервер подписок** | `55443`, `/my-post-key/` | Локальный порт и секретный путь ссылок подписки |
| **Steal REALITY** | Вкл, `45443`, `cdn.<домен>` | Маскировка под свой поддомен с резервной заглушкой `:9443` |
| **VLESS xHTTP** | Вкл, `50443`, `/Stream-One-Path/` | H2 Stream-One + ML-KEM-768 + `xtls-rprx-vision` |
| **Classic REALITY** | Выкл (`46443`) | Маскировка под внешний SNI (опциональный скан `/24` RealiTLScanner или европейские B2B/ВКС SNI) |
| **Hysteria 2 (UDP)** | Вкл, `40443/udp` | Выделенный UDP-порт для Hysteria 2 |
| **Native AmneziaWG** | Вкл, `41443/udp` (`awg0`) | Нативный сервер ядра Linux DKMS |
| **3X-UI AWG v3.2** | Вкл, `42443/udp` | Встроенный инбаунд AWG v3.2 в панели 3X-UI |
| **AdGuard Home DoH** | Вкл (выкл для 512 МБ), `dns.<домен>` | Приватный DoH с токеном `ClientID` (по умолчанию `home-router`) и логином `[a-zA-Z0-9._-]+` |
| **SSL-сертификаты** | `1` Certbot / `2` `acme.sh` CF | Автовыпуск и автопродление Let's Encrypt |
| **Хранение паролей** | `y` (опционально скрытие) | Запись итоговой памятки в `/root/vpn_credentials.txt` (`chmod 0600`) |
| **Аудит безопасности** | `y` (режимы `1` / `2` / `3`) | Установка `/usr/local/bin/hardcore_dpi_audit.sh` и запуск проверки DPI/ТСПУ |

---

## 9. Приватный DNS AdGuard Home (DoH)

* **Веб-интерфейс:** `https://dns.yourdomain.online/` — открывается только после входа через SSO-портал на основном домене (посторонним отдаётся `404`).
* **Приватный DoH-адрес:** `https://dns.yourdomain.online/dns-query/<AGH_CLIENT_ID>` (по умолчанию `home-router`). Обращения на `/dns-query` без разрешённого `ClientID` отклоняются с кодом `404` (защита от использования вашего сервера посторонними).
* **DNS самого сервера:** при включении AGH `systemd-resolved` отключается, а `/etc/resolv.conf` переводится на `127.0.0.1` с блокировкой перезаписи со стороны `dhclient` и `NetworkManager`. Если AGH не используется, исходный `resolv.conf` аккуратно восстанавливается.
* **Телеметрия AGH:** при включении опции журналы запросов и статистика пишутся строго в оперативную память (`tmpfs /run/adguardhome`, ротация 24 часа); при выключении — не ведутся вовсе.

### Настройка на роутерах
* **OpenWrt (Podkop / `https-dns-proxy`):** выберите DNS-over-HTTPS, укажите адрес `dns.yourdomain.online/dns-query/home-router` (без `https://`), Bootstrap DNS: `77.88.8.8` (для РФ) или `1.1.1.1`.
* **KeeneticOS:** *Сетевые правила* → *Интернет-фильтр* → *Серверы DNS* → *DNS-over-HTTPS*: URL `https://dns.yourdomain.online/dns-query/home-router`, SNI `dns.yourdomain.online`, Bootstrap `77.88.8.8` / `1.1.1.1`.

---

## 10. Подписки и подключение роутеров (OpenWrt / Keenetic)

После чистой установки для тестового клиента `Test` создаются три формата единой подписки (точные URL записываются в `/root/vpn_credentials.txt`):
* **Base64 (v2rayN / Happ / Nekobox):** `https://yourdomain.online/my-post-key/sub_<hex>`
* **Sing-box JSON (1.10+ / 1.11+):** `https://yourdomain.online/my-post-key/sub-json/sub_<hex>`
* **Clash / Mihomo (YAML):** `https://yourdomain.online/my-post-key/sub-clash/sub_<hex>`

Для нативного **AmneziaWG (`awg0`)**:
* готовый профиль `Test-Client` сохраняется в `/root/amneziawg-client.conf`;
* новых клиентов удобно добавлять через кнопку **«Авторизация»** на сайте маскировки (скачивание `.conf` и QR-кода);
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
        "dest": "yourdomain.online",
        "port": 443,
        "forceTls": "same",
        "sni": "www.tixeo.com",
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
      "host": "yourdomain.online",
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
        "maxConnections": "1-3",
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
        "dest": "yourdomain.online",
        "port": 443,
        "forceTls": "tls",
        "sni": "yourdomain.online",
        "fingerprint": "firefox",
        "alpn": ["h2"],
        "remark": "VLESS xHTTP (yourdomain.online)"
      }
    ]
  }
}
```
*(При `Safe Migration` в xmux поддерживаются диапазоны `maxConnections` `"1-3"` и `"2-3"`.)*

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
      "serverName": "yourdomain.online",
      "minVersion": "1.3",
      "maxVersion": "1.3",
      "certificates": [
        {
          "certificateFile": "/etc/letsencrypt/live/yourdomain.online/fullchain.pem",
          "keyFile": "/etc/letsencrypt/live/yourdomain.online/privkey.pem"
        }
      ],
      "alpn": ["h3"]
    },
    "externalProxy": [
      {
        "dest": "yourdomain.online",
        "port": 40443,
        "forceTls": "tls",
        "alpn": ["h3"],
        "remark": "Hysteria 2 (yourdomain.online)"
      }
    ]
  }
}
```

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
Endpoint = yourdomain.online:41443
AllowedIPs = 0.0.0.0/0
PersistentKeepalive = 25
```

---

## 12. Автообслуживание и аудит безопасности

### Еженедельное обслуживание (`system-autoupdate.timer`)
* Запускается каждое воскресенье около `04:00 UTC`.
* Резервирует настройки `awg0`, `x-ui.db` и `/etc/nginx` (при обновлении Nginx) в `/var/backups/vpn-autoupdate` (хранятся 28 дней).
* Перед общим обновлением пакетов доустанавливает `linux-headers-$(uname -r)` и заголовки активного Ubuntu HWE-ядра (`linux-headers-generic-hwe-*`).
* Обновляет Nginx отдельно (через временный `apt-mark hold` на время общего `upgrade`) с обязательной проверкой `nginx -t` (при ошибке конфига перезагрузка отменяется).
* **Предохранитель для ядра (Circuit Breaker):** перед перезагрузкой на более новое ядро Linux проверяется компиляция модуля `amneziawg` под это ядро (вместе с патчем PR #265). Если сборка не удалась — перезагрузка отменяется, и сервер продолжает работать на стабильном текущем ядре.

### Аудит безопасности и устойчивости к DPI (`/usr/local/bin/hardcore_dpi_audit.sh`)
Устанавливается в конце настройки (опционально) и поддерживает флаги `--mode local`, `--mode remote`, `--test-ratelimit` и `--public` (отчёт без IP-адресов, доменов и секретных путей):
* **Внешние проверки (`R1–R6`):** изоляция внутренних портов и IPv6 Dual-Stack, DNS Origin Leak, отсутствие Open Proxy и `h2c`, поведение порта `80`, защита от сканирования без SNI/по IP, проверка TLS 1.0/1.1, постквантового TLS `X25519MLKEM768` (`0x11EC`), устойчивость к `GREASE + ECH` (`0xFE0D`) с точным замером времени отклика, проверка паритета Steal/Main, фильтрация 22 современных ботов/AI-краулеров и сканеров, проверка заголовков OWASP и утечек в HTML/JS/XFF, реальный тест Rate-Limit (`zone=scan -> 429`), проверка xHTTP (GET/POST/HEAD/OPTIONS/gRPC и запрет HTTP/1.1), изоляция `SUB_PATH`, DoH `ClientID`, QUIC Hy2 и тишины UDP на портах AWG.
* **Локальные проверки (`L1–L4`):** соблюдение эталона xHTTP (`ML-KEM-768`, `Vision`, `xmux` `1-3`/`2-3`, `listen=127.0.0.1`), маскировка Hy2, REALITY (`#7280`), отсутствие пустых/осиротевших правил маршрутизации (`L1-06`), версия Nginx (`>= 1.31.11` / `1.30.9`) и Xray (`>= v26.11.9`, x86_64/ARM64), блокировка `sctp`, параметры AWG, DNS, `sshd -T`, BBR/TCPMSS/Fail2ban, сверка правил UFW с живыми сокетами `ss -4`/`ss -6`, адаптивные пороги буферов для `Micro-Profile (< 750 МБ)` и `net.mptcp.enabled=0`, политика Zero-Log (вкл. `tmpfs`), права `0600`/`0700` на секретные файлы и каталоги (`L4-02`), а также Systemd Sandboxing и лимиты ресурсов (`L4-03`).

---

## 13. Повседневная диагностика

```bash
# 1. Статус основных служб и валидность конфигураций Nginx / Xray
nginx -t && systemctl status nginx x-ui myprivatecloud-core --no-pager
XRAY_LOCATION_ASSET=/usr/local/x-ui/bin /usr/local/x-ui/bin/xray -test -config /usr/local/x-ui/bin/config.json

# 2. Сокеты Nginx в оперативной памяти
ls -la /dev/shm/nginx-http.sock /dev/shm/nginx-drop.sock

# 3. Проверка защиты Zero-SNI на порту 443 (подключение по IP должно сбрасываться)
curl -Iv https://IP_СЕРВЕРА 2>&1 | grep -E 'SSL|handshake|alert|reset'

# 4. Проверка HTTP/2 на основном домене и скрытия xHTTP (GET должен отдавать 404)
curl -I --http2 -s https://yourdomain.online/ | grep -i "HTTP/"
curl -I --http2 -s https://yourdomain.online/Stream-One-Path/ | grep -i "HTTP/"

# 5. Состояние AmneziaWG (awg0) и AdGuard Home
systemctl status awg-quick@awg0 AdGuardHome --no-pager && awg show awg0

# 6. Проверка локальных (TCP) и внешних (UDP) сокетов
ss -tlnp | grep -E '3000|8088|9443|10443|11111|20443|45443|46443|50443|55443|62789'
ss -ulnp | grep -E '40443|41443|42443'

# 7. Проверка UFW, NAT и MSS Clamping
ufw status verbose
systemctl status network-mss-clamp --no-pager
iptables -t nat -S HARDENED_NAT
iptables -t mangle -S HARDENED_MSS

# 8. Проверка Zero-Log, Swap/ZRAM и квот AdGuard Home
swapon --show
command -v zramctl >/dev/null && zramctl || true
findmnt /run/adguardhome 2>/dev/null || true
systemctl is-active rsyslog 2>/dev/null || echo "rsyslog masked/inactive OK"
ls -la /var/log/journal 2>/dev/null || echo "journald volatile OK"

# 9. Запуск комплексного аудита безопасности и DPI (стандартный и с Rate-Limit / анонимным выводом)
/usr/local/bin/hardcore_dpi_audit.sh --mode local
/usr/local/bin/hardcore_dpi_audit.sh --mode local --test-ratelimit --public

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
  /etc/nginx \
  /etc/letsencrypt \
  /etc/ssl/acme \
  /etc/ssl/emergency \
  /etc/amnezia/amneziawg \
  /etc/myprivatecloud \
  /opt/AdGuardHome/AdGuardHome.yaml \
  /var/www/html \
  /var/www/steal \
  /etc/ufw/before.rules \
  /etc/ufw/before6.rules \
  /usr/local/bin/apply-mss-clamp.sh \
  /etc/systemd/system/network-mss-clamp.service \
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
```

---

## 15. Лицензия

Проект распространяется под лицензией **MIT** ([LICENSE](LICENSE)).

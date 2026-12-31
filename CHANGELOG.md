# История изменений

Формат — [Keep a Changelog](https://keepachangelog.com/ru/1.1.0/), версии — по `VERSION`.
Что делать при выпуске, написано в [CONTRIBUTING.md](CONTRIBUTING.md#релиз-для-мейнтейнера).


## [Не выпущено]


## [1.4.2] - 2026-12-31

### Исправления
- На OpenWrt с BusyBox стратегии Discord сортируются по числу. ALT2 идёт перед ALT10, а помеченные NOT RECOMMENDED варианты идут в конце.
- LuCI показывает объём и скорость трафика, даже если список соединений перед счётчиками превышает 2048 байт.
- Для UDP DNS с доменным именем используется загрузочный DNS. Указанный порт сохраняется.
- При сокращении журнала сохраняется открытый sing-box файл, поэтому новые записи остаются видны.

### Защита данных
- Из адреса подписки в ответе state удаляются учётные данные, параметры запроса и фрагмент. Для новых подписок без заголовка имя берётся из хоста.
- Секрет локального API передаётся в jq через стандартный ввод и читается из проверенного конфига. Неудачная генерация больше не заменяет действующий ключ.

## [1.4.1] - 2026-12-12

### Исправления
- **Голосовой UDP и стрим Discord (`selective.sh`)**: в выборочном режиме при активном пресете `discord` (и без `zapret_udp`) добавлена маркировка голосовых портов Discord (`udp dport { 19294-19344, 50000-50100 }`), чтобы прямые IP голосовых серверов из WebSocket (`104.29.x.x` и др., не проходящие через DNS) гарантированно шли через VPN, а не обрывались DPI со скачком пинга до 5000 мс.
- **Выборочный режим без утечки `tun-in` (`build.jq`)**: трафик из `tun-in` (`vless0`), не имеющий SNI (голосовой UDP/SRTP, стрим, не-TLS протоколы), больше не проваливается в `final: "direct"`, а гарантированно уходит в `proxy` (после всех явных исключений); QUIC (`UDP/443`) внутри `tun-in` блокируется даже без сниффинга SNI.
- **Прямой DNS по умолчанию (`config/vless`, `settings.sh`, `main.js`)**: значение по умолчанию `direct_dns` переведено с `tls://77.88.8.8` на `77.88.8.8` (UDP), что устраняет периодические `read response: EOF` при закрытии idle-соединений Яндекс DoT (шифрованные DoT/DoH по-прежнему доступны в списке выбора).

### Тесты
- Добавлены тесты в `tests/run.sh` (правила `tun-in → proxy` и `tun-in` QUIC reject) и `tests/backend.sh` (генерация правила голосовых портов Discord в `selective-nft`).


## [1.4.0] - 2026-12-11

### Новые возможности
- **Пресет маршрутизации TikTok (`tiktok`)**: домены TikTok, ByteDance, CDN и ключевые подсети (`AS396986`, `AS138699`) в режиме «Только выбранные сервисы». Добавлен чип в веб-интерфейсе LuCI, образец в панели проверки маршрута и алиас команды `test-route tiktok`.

### Обновлено (домены и диапазоны IP)
- **`presets.jq`**: актуализированы домены и подсети пресетов:
  - **AI**: убраны слишком широкие `googleapis.com`, `accounts.google.com`, `cloud.google.com`, `apis.google.com`, `gateway.google.com` (перехватывали YouTube API, Play Store и сторонние сервисы Google); добавлены домены OpenAI (`chat.com`, `sora.com`, `oaistatsig.com`, `chatgpt.livekit.cloud`), Anthropic (`clau.de`, `claudeusercontent.com`), Antigravity/Google AI (`antigravity.google`, `antigravity-pa.googleapis.com`, `antigravity.googleapis.com`, `antigravity-unleash.goog`, `geller-pa.googleapis.com`, `robinfrontend-pa.googleapis.com`, `aida.googleapis.com`, `cloudaicompanion.googleapis.com`, `gemini.google`, `gemini.gstatic.com`, `ai.studio`, `jules.google`, `opal.google`, `stitch.withgoogle.com`, `gemma.ai`), GitHub Copilot, Cursor, Windsurf, DeepSeek, OpenRouter, ElevenLabs, Midjourney, Suno.
  - **TikTok**: удалена общая подсеть AWS CloudFront `143.204.0.0/16` и Alibaba `161.117.0.0/16`, заменены на выделенные подсети ByteDance/TikTok (`AS396986`, `AS138699`); добавлены домены `tiktokcdn-us.com`, `tiktokw.eu`, `tiktokw.us`, `tiktokd.net`, `tiktokd.org`, `tiktokeu-cdn.com`, `tiktokrow-cdn.com`, `tiktok-row.net`, `tik-tokapi.com`, `ttlivecdn.com`, `ttcdn-us.com`, `ttoverseaus.net`, `bytedapm.com`.
  - **Discord**: добавлены актуальные домены (`discord.app`, `discord.co`, `discord.dev`, `discord.gifts`, `discord.store`, `discord.tools`, `dis.gd`, `discordsays.com`, `discord-activities.com`, `discordactivities.com`, `discordpartygames.com`, `discordmerch.com`, `discordsez.com`, `discord-attachments-uploads-prd.storage.googleapis.com`) и голосовые подсети i3D.net `AS49544` (`138.128.136.0/21`, `5.200.14.128/25`).
  - **Telegram**: добавлены `telegram.dog`, `tx.me`, `fragment.com`, `graph.org`, `comments.app`, `telegram.space`, `ton.org`; диапазоны IP сверены с `core.telegram.org/resources/cidr.txt`.
  - **Meta**: добавлены `m.me`, `ig.me`, `whatsapp.biz`, `threads.com`, `meta.ai`, `oculus.com` и основные IPv4-блоки `AS32934` для звонков и прямых соединений.
  - **YouTube / X / 18+ / РФ**: добавлены CDN- и вспомогательные домены (`yt.be`, `yt3.googleusercontent.com`, `youtubeembeddedplayer.googleapis.com`, `wide-youtube.l.google.com`, `ytimg.l.google.com`, `twttr.net`, `pscp.tv`, `periscope.tv`, `tweetdeck.com`, `twitter.biz`, `xnxx-cdn.com`, `rdtcdn.com`, `ypncdn.com`, `sb-cd.com`, `highwebmedia.com`, `mmcdn.com`, `doppiocdn.*`, `vkuser*.net`, `cdn-vk.net`, `wbstatic.net`, `2gis.com`); список `ru_suffixes` вынесен в единый источник `presets.jq`.

### Исправления
- **Совместимость с `sing-box 1.13+`**: убран избыточный `detour: "direct"` у `dns-direct` и `dns-bootstrap` в `build.jq` (вызывал фатальную ошибку `detour to an empty direct outbound makes no sense` при запуске).
- **DNS через VPN (`build.jq`)**: для удалённого DNS по IP (`1.1.1.1`, `8.8.8.8`, `9.9.9.9`) по умолчанию используется DoH (`https`, порт 443) вместо DoT (порт 853), что устраняет таймауты резолва Discord/YouTube и пустой `nftset` на серверах/провайдерах, блокирующих порт 853 (явный `tls://...` по-прежнему доступен).
- **Совместимость с OpenWrt 25.12 / `nftables 1.1.x` (`selective.sh`)**: переименована цепочка `chain fwd` → `chain dot_fwd` (слово `fwd` стало зарезервированным и ломало выборочный режим).
- **`build.jq`**: в выборочном режиме (`scope=selected`) локальный `mixed-in` (`127.0.0.1:2080`) направлен в `proxy` (чтобы `vless check` и резервная загрузка через прокси шли через VPN); правило блокировки QUIC (`UDP/443`) для ИИ-доменов перенесено перед правилом `outbound: "ai-proxy"`; устранена утечка UDP-портов `50101:65535` при `zapret_udp=true` (оставлены только голосовые порты Discord `19294:19344` и `50000:50100`).
- **`parse.jq`**: для Hysteria/Hysteria2 из JSON-подписок пустые значения `alpn: []` и `alpn: [""]` заменяются на `["h3"]`; исправлен строковый формат `obfs` для Hysteria v1 и пропуск `obfs=none`; снятие скобок `[...]` у IPv6 в legacy base64 `ss://`; добавлены проверки `valid_hp` и учётных данных в Xray-JSON outbound и регистронезависимый разбор схемы.
- **`probe.sh`**: исправлена опечатка `ascii_uppercase` → `ascii_upcase` в `ip_lookup()` (из-за неё `vless check` возвращал `ip: null`); реализовано чистое сопоставление IPv4 CIDR в `test-route`; добавлена проверка `discord_mode != off`; добавлена защита от нечисловых HTTP-кодов и корректная обработка `is_not_ru: null` в `probe_deep_check`.
- **`lifecycle.sh`**: добавлено перенаправление `stderr` `sing-box` в `sing-box.log` (чтобы фатальные ошибки старта отображались в статусе и вкладке «Журнал»); `cmd_fetch_core` поддерживает `sing-box 2.0+` и не оставляет пустые временные каталоги.
- **`main.js`**: исправлен `drawDevices` (`ReferenceError: self is not defined` при выборе устройства), ложное срабатывание `markDirty` при проверке маршрута и импорте файла, асинхронная перерисовка настроек после `importBackup`, валидация `remote_dns` для голого IPv6 и отображение неизвестного региона выхода (`is_not_ru === null`).
- **Бэкенд и конфиги**: приведены к единым значениям `auto_tolerance=80` и `discord_offload=1` в `/etc/config/vless`; добавлена валидация портов DNS в `validate.sh`; смена `discord_offload` сразу переприменяет `vless-discord` в `settings.sh`; `discord.vpn_only` изолирован от `ai_selected` в `discord.sh`; `cmd_refresh` сбрасывает исчезнувший `ai_selected` в `subscriptions.sh`; устранены гонки `rpcd.err` и лишние перезапуски `dnsmasq` в `net.sh` и `rpcd/vless`.
- **Discord / Flowseal 2.0**: в `discord-strategies.conf` убрана зависимость `s2`/`s3` от удалённого `quic_initial_dbankcloud_ru.bin` и добавлены профили `s9`/`s10`; `vless-discord` корректно обрабатывает релизы Flowseal с `winws2.exe` без ежедневного повторного скачивания и очищает `nft`/`offload` в ветке `vpn` команды `cmd_auto`.
- **Сборка и установщик**: в `build.sh` добавлен файл `VERSION` в архивы `vless-vpn.tar.gz`/`vless-vpn.zip` (нужен для `INSTALL.bat`); в `install.sh` добавлена проверка целостности `main.js` и меню LuCI.

### Безопасность
- **`vless fetch-core` проверяет sha256.** Архив `sing-box` скачивается в файл и сверяется с контрольной суммой из данных релиза GitHub API, как в `install.sh`. Без совпадения (или без суммы в релизе) бинарник не ставится. Убрана жёсткая запасная версия `v1.14.4`; версию можно закрепить переменной `VLESS_SINGBOX_TAG`.
- **Валидация `import`**: отклонение небезопасных URL подписок (`file://` и прочих схем кроме `http://`/`https://`) и защита от path traversal в идентификаторах.

### Тесты, сборка и документация
- Добавлен `tests/fetchcore.sh` (верная сумма, неверная сумма, отсутствие суммы, поддержка `sing-box 2.0+`) и расширены тесты `tests/run.sh`, `tests/backend.sh`, `tests/discord.sh`.
- В CI проверяются права на исполнение скриптов не только в `.ipk`, но и в `vless-vpn.tar.gz` и `vless-vpn.zip`.
- В `README.md` и `README.en.md` добавлен раздел «Важно знать»: работа под `root`, сторонние компоненты Discord-обхода, ответственность пользователя.


## [1.3.9] - 2026-11-14

### Добавлено
- **Выделенный сервер для нейросетей и ИИ (`ai-proxy`)**: отдельный селектор в `sing-box` и опция «Сервер для нейросетей и ИИ» в настройках. ChatGPT, Claude, Gemini, Antigravity, HuggingFace и другие ИИ-сервисы могут маршрутизироваться через отдельную страну или сервер независимо от основного VPN.
- **Инструмент интерактивной проверки маршрутизации и метода обхода (`test-route`)**: плашка проверки в веб-интерфейсе LuCI. Позволяет ввести любой домен/IP (или кликнуть по быстрым чипам Gemini, Antigravity, ChatGPT, Claude, Discord, YouTube, Яндекс) и мгновенно увидеть расчётный маршрут (напрямую, основной VPN или сервер ИИ), сработавшее правило, используемый сервер и замерить пинг.
- **Глубокая проверка доступности ИИ и геолокации (`deep check`)**:
  - Реальный HTTPS-запрос к сервису через туннель с замером задержки и кода статуса (HTTP 200, 404, 401).
  - Проверка реальной геолокации выхода («не с рашки») через `api.ipify.org` и проверку GoogleBar (`this.gbar_`) на `gemini.google.com` (детектирование регионов `co.uk`, `de`, `us` против `ru`).
  - Проверка API Antigravity / Google Cloud Code (`daily-cloudcode-pa.googleapis.com`) на ответ Google ESF Frontend без региональных блокировок.
- Добавлены команды rpcd и CLI: `vless select-ai <same|auto|id>` и `vless test-route <цель>`.

### Исправлено
- **Маршрутизация Gemini и Antigravity (`presets.jq`)**: добавлены недостающие бэкенды Cloud Code и Google API (`cloudcode-pa.googleapis.com`, `daily-cloudcode-pa.googleapis.com`, `cloudcode-pa.clients6.google.com`, `clients6.google.com`, `apis.google.com`, `gateway.google.com`), устранена ошибка HTTP 400 (User location is not supported) в выборочном режиме.
- **Критический баг BusyBox `tr`**: утилита `tr` в OpenWrt BusyBox не поддерживает классы `[:upper:]`/`[:lower:]` и транслировала буквы посимвольно (буква `u` заменялась на `l`, превращая `claude.ai` в `clalde.ai`). Заменено на стандартный диапазон `tr 'A-Z' 'a-z'`.
- **Визуальный глитч кнопки в интерфейсе LuCI**: устранена ошибка `[object HTMLElement] Проверить` при сбросе спиннера загрузки. Теперь иконка лупы плавно анимируется (`spin`) и возвращается в исходный вид без строковой коэрции.
- Валидация Remote DNS в веб-интерфейсе LuCI: добавлена поддержка DoH (`https://`), DoT (`tls://`), UDP и IPv6-адресов.
- Парсер ссылок (`parse.jq`): добавлен дефолтный порт 443 для ссылок VLESS и Trojan без явного порта.
- Обработчик подписок (`subscriptions.sh`): добавлена поддержка многострочного ввода нескольких подписок и смешанных ссылок в `cmd_add`.
- Производительность прямого пинга (`probe.sh`): замена N+1 вызовов `jq` на пакетную обработку в один проход.
- Упаковщик `INSTALL.bat`: исключение документации, тестов и служебных файлов из временного архива на роутер.


## [1.3.8]

Безопасность:

- **`install.sh` проверяет всё, что ставит под root.** Архив релиза сверяется с `SHA256SUMS` из того же релиза;
  официальный `sing-box` скачивается во временный файл и сверяется с sha256 из GitHub API, при несовпадении
  не ставится. Убрана жёсткая запасная версия `v1.14.4`: если данные релиза получить нельзя, установка
  `sing-box` честно останавливается. Версии закрепляются переменными `VLESS_VERSION` и `VLESS_SINGBOX_TAG`.
- Запасная загрузка с `main/dist/…` убрана: `dist/` не хранится в git, ссылка не работала.
- Установка одной строкой теперь берёт `install.sh` из релиза (`releases/latest/download/install.sh`), а не с ветки `main`.
- Добавлен `SECURITY.md`.

Изменено:

- **Сборка не оставляет старых артефактов.** `build.sh` удаляет прежние `.ipk` и контрольные суммы (раньше в `dist/`
  мог лежать `.ipk` другой версии), кладёт в `dist/` отдельный `install.sh`, а `SHA256SUMS` покрывает все файлы.
- Релиз в CI прикладывает `install.sh`, `SHA256SUMS` и `.sha256` (в документации это уже обещалось), а сборка
  проверяет `sha256sum -c SHA256SUMS`.
- Новая проверка `ci/check-release.sh`: `VERSION`, `CHANGELOG` и шаблон issue согласованы; установщик не берёт файлы с `main`.
- Добавлены `.editorconfig` и `docs/ARCHITECTURE.en.md`.


## [1.3.7]

Изменено:

- **Бэкенд разбит на модули.** Монолитный `/usr/bin/vless` (около 1550 строк) стал небольшим диспетчером, а логика
  разложена по `root/usr/share/vless/lib/*.sh`: `util`, `validate`, `settings`, `discord`, `cron`, `subscriptions`,
  `lifecycle`, `net`, `selective`, `probe`, `status`. Поведение не менялось: набор функций и их тела прежние.
  Описание модулей — в [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).
- **Секрет Clash API больше не в `argv`.** `api()` передаёт `Authorization: Bearer …` в `curl` через stdin (`-K -`),
  поэтому секрет не виден в `/proc/*/cmdline`.
- **Прямой пинг не ходит через прокси.** `ping_one_direct` вызывает `curl --noproxy '*'`.
- `install.sh` проверяет, что все модули скопированы, и откатывается, если нет.

Добавлено:

- Тест `tests/modules.sh`: состав модулей, дубли функций, команды диспетчера, список в `install.sh`.
- Тест `tests/mock-drift.sh`: заглушки `curl` и `uci` не расходятся с кодом (маршруты Clash API и подкоманды `uci`).
- `ci/minify-js.sh` и CI-задача «Размер и минификация интерфейса»: бюджет размера `main.js` и проверка, что
  минификация сохраняет директивы `'require …'`. Минифицированную сборку можно получить так: `MINIFY=1 sh build.sh`
  (по умолчанию релиз не минифицируется).
- Документация: [CONTRIBUTING.md](CONTRIBUTING.md), [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md), [README.en.md](README.en.md),
  шаблоны issue и pull request.

## [1.3.6]

- **Обход Discord через zapret** с автоустановкой, автоподбором стратегии и запасным путём через VPN (см. раздел выше).

## [1.3.5]

Исправления:

- **Прямой пинг работает с Reality и серверами без HTTP.** Раньше `curl` без `-k` падал на сертификате сайта-маскировки, а любой ненулевой код выхода обнулял результат. Теперь замер — это время TCP connect: сервер считается живым, если ответил по HTTP (любой код) или закрыл соединение уже после TLS-рукопожатия. Сброс до конца рукопожатия (так выглядит блокировка) по-прежнему считается недоступностью. IPv6-адреса в URL берутся в скобки.
- **`state` не падает от битого `delays.json`.** Раньше проверялась пустая переменная, а не файл.
- **Один `net_up` вместо нескольких при быстром респауне sing-box.** Старый `net_up` останавливается, только если pid действительно принадлежит нашему скрипту.
- **Остатки DNS-настройки.** `init.d` убирает забытый `vless.conf` и перезапускает dnsmasq (одного удаления файла мало); `uninstall.sh` делает то же.
- **VMess + gRPC:** имя сервиса берётся из `serviceName`, а при его отсутствии или пустом значении — из `path`.
- **`install.sh`:** при обрыве копирования возвращается прежняя версия (раньше запускался `uninstall.sh` и пропадали настройки); VPN, который работал до обновления, запускается снова; `nftables` ставится вместе с остальным; есть предупреждение, если dnsmasq собран без `nftset`.
- **`uninstall.sh --purge`** для symlink/mount очищает каталог рекурсивно.
- **`INSTALL.bat`:** код возврата `tar` проверяется сразу после архивации.

Тесты: добавлены проверки `ping_one_direct` (`sh tests/run.sh`).

## [1.3.4]

Исправления:

- **Прямой пинг честнее.** `curl` возвращал `time_connect` даже при HTTP 4xx/5xx — недоступный сервер мог получить «правдоподобный» пинг. Теперь проверяется HTTP-код ответа (только 2xx/3xx считаются успехом).
- **`sysctl rp_filter` не падает.** На некоторых ядрах/контейнерах запись в `net.ipv4.conf.vless0.rp_filter` требует прав, которых нет — ошибка теперь игнорируется (`|| true`).
- **Поддержка множественных секций dnsmasq.** `dnsmasq_dir()` теперь перебирает все секции `dhcp.*.dnsmasq` и находит первый существующий каталог — работает с именованными секциями и `@dnsmasq[0]`.
- **Robust проверка `nftset`.** `dnsmasq --version` парсится через `tr " \t" "\n"` — не ломается на нестандартном выводе версии.
- **Таймаут `cmd_check` увеличен.** `T=12` (было 9) — больше `timeout=7000` в URL, curl не обрывает запрос раньше sing-box.
- **Безопасный цикл `cmd_refresh`.** `while read` вместо `for in $ids` — защита от word splitting.
- **Принудительное завершение зависшего `net_up`.** `net_down` теперь делает `kill -KILL` через 45с ожидания, иначе `stop` висел бесконечно.
- **`cmd_selftest` умнее.** Проверяет версию `jq` (нужен 1.6+ для `walk()` в `build.jq clean`) и делает быстрый запрос к `gstatic.com` — показывает реальное состояние интернета.
- **`uninstall.sh --purge`: защита от symlink/mount.** Перед `rm -rf /etc/vless` проверяет `-L` и `mountpoint -q` — удаляет только содержимое, не цель монтирования.
- **`rpcd/vless`: логирование ошибок бэкенда.** stderr теперь пишется в `$RUN/rpcd.err` и дублируется в `logger -t vless` — ошибки не теряются.
- **Ограничение параллельности в `ping_direct`.** Используется `join_jobs` (макс 8) — защита от OOM на больших подписках.

Установка и сборка:

- Версия в `VERSION` обновлена до `1.3.4`.
- Все изменения покрыты тестами: `sh tests/run.sh` проходит (core-тесты: парсинг, конфиг, пресеты, добавление/удаление, base64, логи, rpcd, ACL).

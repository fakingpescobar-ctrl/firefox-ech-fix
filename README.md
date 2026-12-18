# ECH fix — poe2db.tw и другие сайты за DPI (Firefox, Яндекс Браузер, Chrome, Edge, …)

Скрипты-исправления для Windows: возвращают загрузку https://poe2db.tw/ в Firefox и Chromium-браузерах **без VPN**.

## Симптомы

- Сайт висит ~19 секунд, потом ошибка `PR_END_OF_FILE_ERROR` / «Secure Connection Failed» (Firefox), либо страница просто не грузится / висит (Яндекс Браузер, Chrome, Edge).
- С VPN работает, без VPN — нет.

## Причина (одна и та же у всех браузеров)

1. Для `poe2db.tw` (Cloudflare) DNS отдаёт HTTPS-запись (тип 65) с ECH-конфигом (`ech=...`, `config_id`).
2. Браузер запрашивает её нативно и шлёт **ClientHello с настоящим ECH**.
3. Провайдер/DPI такое соединение **молча дропает**: ServerHello не приходит, через ~19 секунд прилетает RST (`PR_END_OF_FILE_ERROR` в Firefox, `SSL_HANDSHAKE_ERROR net_error -101` в Chromium).
4. GREASE-ECH (пустышка), обычный TLS и QUIC проходят — ломается именно настоящий ECH-ClientHello.

## Firefox

Прописывает в профиль Firefox `user.js`:

```js
user_pref("network.dns.echconfig.enabled", false);
```

Firefox перестаёт отправлять настоящий ECH и снова нормально открывает сайт. Права администратора не нужны.

Проверенная матрица (headless Firefox + `MOZ_LOG=nsHttp:5`):

| Настройка | Результат |
|---|---|
| по умолчанию | FAIL |
| `network.dns.echconfig.enabled=false` | **OK** |
| `network.dns.echconfig.enabled=false` + `network.dns.http3_echconfig.enabled=false` | **OK** |
| `network.dns.native_https_query=false` | **OK** |
| только `network.dns.http3_echconfig.enabled=false` | FAIL |
| `network.http.http3.enable=false` | FAIL |

## Chromium: Яндекс Браузер, Chrome, Edge, Brave, Vivaldi, Opera, Chromium

Прописывает в профиль `"ssl":{"ech_enabled":false}` — это настройка `ssl.ech_enabled` (в `about:flags` под именем `EncryptedClientHelloEnabled`; в политиках `EncryptedClientHelloEnabled`, но она требует админ-прав и реестра).

Файлы, которые правит скрипт **в каждом найденном браузере**:

- `Local State` (корень профиля браузера);
- `Default\Preferences` (и `Profile 1\Preferences`, `Profile 2\...` — все профили, где есть `Preferences`).

**Важно:** писать нужно в оба файла. В Яндексе запись только в `Preferences` дала частичный эффект (главная страница открылась, а `cdn.poe2db.tw` всё ещё падал), запись только в `Local State` или в оба — полностью работает. Браузер при этом должен быть закрыт (иначе при выходе перезапишет файлы своей копией из памяти).

Проверено на:

- **Яндекс Браузер 26.11.3.960** (Chromium 154), реальный профиль: без фикса страница не грузится (ECH на `poe2db.tw` и `cdn.poe2db.tw`, `SSL_HANDSHAKE_ERROR -101`); с фиксом — 0 ECH-событий в netlog, все запросы (главная + cdn css/js/img/json) получили 200.
- **Chromium 157** (Chrome for Testing): без фикса 0 байт за 38 с; с `ssl.ech_enabled=false` в `Preferences` или `Local State` — страница грузится, ECH-событий 0.
- Сам Chrome на этой машине не установлен — скрипт поддерживает его заранее (пути `%LOCALAPPDATA%\Google\Chrome\User Data`, процесс `chrome`).

Что **не сработало** (не трать время):

| Попытка | Результат |
|---|---|
| `--disable-features=EncryptedClientHello` | не отключает ECH (проверено в Chromium 157 и Яндексе) |
| политика `EncryptedClientHelloEnabled=0` в реестре | без прав администратора ключ `HKCU\Software\Policies\...` не создаётся (доступ запрещён); с админом сработает, но скрипту это не нужно |
| только `Default\Preferences` в Яндексе | частично: главная открылась, cdn — нет |

## Использование

1. Скачай репозиторий (**Code → Download ZIP**) или скопируй файлы в одну папку.
2. Закрой браузеры, которые хочешь починить.
3. Запусти:
   - **`fix.bat`** — только Firefox;
   - **`chromium-fix.bat`** — только Chromium-браузеры (Яндекс Браузер, Chrome, Edge, …);
   - **`fix-all.bat`** — и то, и другое сразу.
4. Открой браузер → `https://poe2db.tw/`.

Откат: **`revert.bat`** (Firefox), **`chromium-revert.bat`** (Chromium-браузеры), **`revert-all.bat`** (всё).

## Детали

- Оба скрипта идемпотентны: повторный запуск ничего не дублирует и не плодит бэкапы.
- Бэкапы: `user.js.bak_YYYYMMDD-HHMMSS` (Firefox), `Local State.bak_echfix_YYYYMMDD-HHMMSS` и `Preferences.bak_echfix_YYYYMMDD-HHMMSS` (Chromium).
- `chromium-fix.ps1` не пересобирает JSON целиком, а точечно правит только ключ `ssl` (остальные настройки не трогаются, проверено побайтовым сравнением после отката).
- Если браузер запущен, `chromium-fix.ps1` его пропускает и просит закрыть (принудительно закрыть можно так: `powershell -ExecutionPolicy Bypass -File chromium-fix.ps1 -Kill` — тогда несохранённые данные/вкладки могут потеряться).
- Настройка сохраняется после обновлений браузеров.
- Ручной вариант для Firefox: `about:config` → `network.dns.echconfig.enabled` → `false` → перезапуск.
- Для Firefox, если хочется совсем отключить HTTPS-записи DNS (альтернатива, тоже проверено): `network.dns.native_https_query` → `false`.

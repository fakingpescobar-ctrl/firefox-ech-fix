# Firefox ECH fix — poe2db.tw и другие сайты за DPI

Скрипт-исправление для Windows: возвращает загрузку https://poe2db.tw/ в Firefox **без VPN**.

## Симптомы

- Сайт висит ~19 секунд, потом ошибка `PR_END_OF_FILE_ERROR` / «Secure Connection Failed».
- С VPN работает, без VPN — нет.
- Chrome и другие браузеры при этом могут работать.

## Причина

1. Для `poe2db.tw` (Cloudflare) DNS отдаёт HTTPS-запись с ECH-конфигом (`ech=...`, `config_id 0xac`).
2. Firefox на Windows запрашивает её нативно (`network.dns.native_https_query`) и шлёт **ClientHello с настоящим ECH** (расширение `encrypted_client_hello`, `type=outer`).
3. Провайдер/DPI такое соединение **молча дропает**: ServerHello не приходит, через ~19 секунд прилетает RST и ошибка `-5961 (PR_END_OF_FILE_ERROR)`.
4. GREASE-ECH (пустышка) и обычный TLS проходят. QUIC/UDP 443 при этом не заблокирован — ломается именно настоящий ECH-ClientHello.

## Что делает исправление

Прописывает в профиль Firefox `user.js`:

```js
user_pref("network.dns.echconfig.enabled", false);
```

Firefox перестаёт отправлять настоящий ECH и снова нормально открывает сайт. Настройка пользовательская, права администратора не нужны.

Проверенная матрица (headless Firefox + `MOZ_LOG=nsHttp:5`):

| Настройка | Результат |
|---|---|
| по умолчанию | FAIL |
| `network.dns.echconfig.enabled=false` | **OK** |
| `network.dns.echconfig.enabled=false` + `network.dns.http3_echconfig.enabled=false` | **OK** |
| `network.dns.native_https_query=false` | **OK** |
| только `network.dns.http3_echconfig.enabled=false` | FAIL |
| `network.http.http3.enable=false` | FAIL |

## Использование

1. Скачай репозиторий (**Code → Download ZIP**) или скопируй себе `fix.bat`, `fix.ps1` в одну папку.
2. Закрой Firefox.
3. Запусти **`fix.bat`** — скрипт найдёт все профили Firefox из `%APPDATA%\Mozilla\Firefox\profiles.ini`, сделает бэкап существующего `user.js` (если был) и добавит блок исправления.
4. Открой Firefox → `https://poe2db.tw/`.

Откат: **`revert.bat`** — удаляет блок из `user.js` (если файл состоял только из него — удаляет файл).

## Детали

- Скрипт идемпотентен: повторный запуск ничего не дублирует и не плодит бэкапы.
- Бэкап: `user.js.bak_YYYYMMDD-HHMMSS` рядом с `user.js`.
- Применяется ко всем профилям, перечисленным в `profiles.ini`.
- Настройка сохраняется после обновлений Firefox (это `user.js`, а не `prefs.js`).
- Ручной вариант: `about:config` → `network.dns.echconfig.enabled` → `false` → перезапуск Firefox.
- Если ؅очется совсем отключить HTTPS-записи DNS (альтернатива, тоже проверено): `network.dns.native_https_query` → `false`.

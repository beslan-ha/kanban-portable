# AGENTS.md — портативный Kanban

Контекст для ИИ-агентов, работающих над этим репозиторием. Подробности для людей — в
[README.md](README.md) и [README-basic.md](README-basic.md); исходный промт проекта — в
[PROMPT.md](PROMPT.md).

> Проект перенесён из `E:\oclode\Kanban` (там осталась резервная копия, не редактировать её).
> Рабочая папка — `E:\deepseek\Dkanban`.

## Что это

Однофайловое приложение для Windows 10/11 x64: `Kanban.exe` + база `kanban.db` рядом с ним.
Интерфейс — веб-страница на `127.0.0.1` (порт по умолчанию 5183, при занятости — следующий
свободный). Ничего не устанавливается, в реестр и `%APPDATA%` не пишет, прав администратора
не требует; папку можно скопировать на флешку вместе с данными.

Стек: .NET 8 (`WinExe`, self-contained, single-file) + ASP.NET Core minimal API (Kestrel,
только loopback) + Microsoft.Data.Sqlite + WinForms (только трей и уведомления).
Фронтенд — vanilla HTML/CSS/JS без сборщиков и CDN, вшит в exe как `EmbeddedResource`.

Ограничения, которые нельзя нарушать:

- единственный внешний NuGet-пакет — `Microsoft.Data.Sqlite`; новых зависимостей не добавлять;
- фронтенд без фреймворков, без CDN и без шага сборки;
- данные и настройки — только в папке приложения (никаких `%APPDATA%`, реестра, прав админа);
- интерфейс, документация и комментарии — на русском, в существующем стиле.

## Сборка и запуск

Локальный SDK лежит вне PATH: **`C:\Users\Bisik\.dotnet8\dotnet.exe`** (8.0.427).
Системный `dotnet` в `C:\Program Files\dotnet` установлен без SDK, поэтому `dotnet build`
из обычного шелла падает — используйте полный путь (его же подставляет `build.ps1`).

```powershell
# быстрая проверка компиляции
& 'C:\Users\Bisik\.dotnet8\dotnet.exe' build Kanban.csproj -c Release

# полная сборка: dist\Kanban (с WebDAV) + dist\Kanban-Basic (без синхронизации)
pwsh -NoProfile -File .\build.ps1
pwsh -NoProfile -File .\build.ps1 -FullOnly    # только полная версия, быстрее

# упаковка офлайн-обновления в dist\updates
pwsh -NoProfile -File .\make-update.ps1 -Version 1.3.7 -Notes "Что нового"
```

Перед публикацией **остановить запущенные процессы `Kanban`** — иначе занят `e_sqlite3.dll`
и публикация падает. Выпуск версии: поднять версию одновременно в `Kanban.csproj`
(`<Version>`) и в `Program.cs`, иначе `make-update.ps1` откажется собирать обновление.

CI: `.github/workflows/build.yml` собирает обе версии на `windows-latest`, пакует zip в
`dist/release/` и по тегу `v*` публикует GitHub Release.

## Карта файлов

| Файл | Содержимое |
|---|---|
| `Program.cs` | запуск, один экземпляр (мьютекс), трей и меню, проверка обновлений, синхронизация при старте и выходе |
| `Api.cs` | эндпоинты minimal API, отдача встроенной статики, загрузка и скачивание вложений |
| `Store.cs` | SQLite: схема с миграциями через `PRAGMA user_version`, CRUD, импорт/экспорт (JSON, CSV, ZIP), бэкапы |
| `Infrastructure.cs` | конфиг `kanban.config.json`, логирование, `runtime.json`, пути приложения |
| `Sync.cs` | WebDAV-клиент и движок синхронизации снимком (в версии `-p:NoSync=true` исключён из сборки) |
| `Updater.cs` | установка обновления из `updates\` через cmd-скрипт, замена exe, перезапуск |
| `wwwroot/` | `index.html`, `style.css`, `app.js`, `favicon.svg` — весь интерфейс |
| `assets/` | иконка `kanban.ico`, `shortcut.ps1`, `Создать ярлык на рабочем столе.cmd` |
| `docs/` | скриншоты для README |
| `build.ps1`, `make-update.ps1` | сборка двух версий, упаковка обновления |

Две сборки отличаются константой `NOSYNC`: в версии без синхронизации нет `Sync.cs`, пунктов
трея, кнопок и API `/api/sync/*`, всё остальное идентично.

## Схема данных

SQLite, миграции по `PRAGMA user_version` и применяются автоматически при запуске.
Таблицы: `boards`, `board_columns` (включая WIP-лимит), `cards` (заголовок, описание,
приоритет 0–3, срок, теги, позиция, `created_at`, `updated_at`, `archived_at`),
`card_checklist` (text, done, position), `attachments` (`kind` = `link`|`file`, title, url,
file_name, original_name, size). Файлы вложений — в `files\` под именем `guid` + расширение,
лимит 25 МБ на файл. Все даты — ISO-строки.

Подключение: `journal_mode=DELETE`, `synchronous=FULL`, `Pooling=false`, `ForeignKeys=true`,
`busy_timeout=5000`.

## Синхронизация

Снимком через WebDAV (Яндекс.Диск, Mail.ru, Nextcloud, NAS): на сервере `kanban.json` и
`files/<guid>.<ext>`. `revision` — случайный GUID на каждую отправку; локально состояние
хранится в `sync-state.json` (`localHash`, `remoteRevision`, `lastSyncAt`, конфликт).

Логика: только локальные изменения → push, только серверные → pull (с бэкапом), оба → конфликт,
ничего → «изменений нет». Первый запуск при непустом сервере — тоже конфликт. Вложения
передаются по одному и только недостающие; имена файлов при импорте **не** перегенерировать.
Пароль приложения — DPAPI (`CurrentUser`), на другом ПК вводится заново.

## Известные грабли

- Minimal API теряет `IResult` у async-обработчика с единственным параметром `HttpContext` —
  писать ответ вручную.
- Статику отдавать с `Cache-Control: no-store`, иначе после обновления exe браузер держит старый JS.
- SQLite нельзя синхронизировать копированием файла — только снимок через экспорт/JSON.
- У потока WinForms есть `SynchronizationContext`: синхронизацию при выходе запускать через
  `Task.Run`, иначе взаимоблокировка.
- Mail.ru: 403 вместо 401 на неверный пароль, нестандартный ETag, игнорирует `If-Match`,
  редирект http→https, возможен 403/409 на `MKCOL` существующей папки.
- `MKCOL` с ответом 405/403/409 на существующую папку — не ошибка, проверять `PROPFIND Depth: 0`.
- Внешние адреса принудительно по https; локальные (`127.0.0.1`, `10.*`, `192.168.*`,
  `172.16–31.*`) — как есть.
- Запущенный `Kanban.exe` держит `e_sqlite3.dll` — перед `build.ps1` остановить процесс.
- В `dist\` не должно попадать `kanban.db`, логов, конфигов и `runtime.json`.

## Проверки

Скриптов автотестов в репозитории нет: прежние `kanban-smoke.ps1`, `kanban-sync-test.ps1` и
`kanban-mailru-test.ps1` жили во временной папке и не сохранились. Минимальный набор при правке:

1. `dotnet build` (или `build.ps1 -FullOnly`) — без предупреждений и ошибок;
2. ручной прогон собранного `dist\Kanban\Kanban.exe`: интерфейс открывается, карточка
   создаётся и сохраняется после перезапуска, экспорт CSV открывается в Excel без «кракозябр»;
3. для правок в `Sync.cs` — проверка на локальном WebDAV-сервере (можно поднять заглушку),
   реальные Яндекс.Диск и Mail.ru требуют аккаунта и в CI не проверяются.

После ручного запуска удалить из `dist\` рабочие файлы (`kanban.db`, `kanban.log`,
`kanban.config.json`, `sync-state.json`, `runtime.json`, `backups\`, `files\`, `updates\`).

## Коммиты

Сообщения — по-английски в повелительном наклонении, одна строка с версией в скобках,
как в истории: `Allow reordering boards and checklist items (1.3.6)`.

<p align="center">
  <img src="data/icons/hicolor/scalable/apps/net.armatik.Kitsune.svg" width="128" height="128" alt="Kitsune">
</p>

<h1 align="center">Kitsune</h1>

<p align="center">Libadwaita-клиент для просмотра аниме от <a href="https://anilibria.top">AniLiberty</a></p>

<p align="center">
  <a href="https://altlinux.space/alt-gnome/Kitsune/src/branch/main/LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0--or--later-blue.svg" alt="License"></a>
</p>

> Kitsune — неофициальный клиент. Весь контент (каталог, описания и субтитры) предоставляется на русском языке командой [AniLiberty](https://anilibria.top) через их публичный API.

## Возможности

- Каталог релизов с фильтрами по жанрам, годам, сезонам и типам
- Поиск по названию с мгновенными результатами
- Страница релиза с информацией, списком серий, командой озвучки и торрентами
- Встроенный видеоплеер с HLS-воспроизведением и управлением качеством
- Просмотр по жанрам и франшизам
- Теги и избранное для организации библиотеки
- Отслеживание прогресса просмотра серий
- Настраиваемая навигация — порядок и видимость вкладок
- Сохранение позиции просмотра
- Кэширование постеров и данных релизов для офлайн-доступа
- Адаптивный интерфейс для десктопа и мобильных устройств
- Поддержка русского и английского языков

## Скриншоты

<p align="center">
  <img src="data/screenshots/Kitsune-1.png" alt="Kitsune">
</p>

## Установка

### Установка из репозитория ALT

```sh
apt-get update
apt-get install kitsune-adw
```

### Установка из ALS

```sh
apt-repo add rpm https://altlinux.space/api/packages/armatik/alt/group/sisyphus.repo noarch classic
apt-get update
apt-get install kitsune
```

### Сборка из исходников

**Зависимости:**

- Компилятор Vala
- Файлы разработки GTK 4
- Файлы разработки Libadwaita >= 1.6
- Файлы разработки GStreamer >= 1.24 (с плагинами gtk4paintablesink, hlsdemux)
- Файлы разработки Libsoup 3
- Файлы разработки JSON-GLib
- Файлы разработки libsecret (Linux)
- Meson 1.0+
- Blueprint Compiler
- Python 3 с pytest (только для тестового harness)

**Сборка и установка:**

```bash
meson setup _build
meson compile -C _build
sudo meson install -C _build
```

**Зависимости для работы:**

Для нормального воспроизведения необходимо наличие:

- gst-plugin-gtk4
- libwebp-pixbuf-loader

### Нативное приложение и тесты

Kitsune — нативное приложение на Vala. Стандартная сборка устанавливает исполняемый файл `kitsune` со стабильным идентификатором `net.armatik.Kitsune`; альтернативная реализация приложения не собирается и не устанавливается. Сохраняются существующая структура каталогов XDG, форматы JSON, ключи GSettings и поведение хранилища токенов.

Набор содержит 62 нативных теста (57 без X11 + 5 с X11), а также проверки desktop/AppStream/schema при наличии соответствующих утилит. Четыре rollback-набора используют замороженные фикстуры и subprocess-контракты через pytest `--noconftest`; Python-сценарии harness в `tests/vala/` нужны только для тестов и не устанавливаются.

```bash
meson test -C _build --print-errorlogs vala-version
tests/run-headless.sh meson test -C _build --print-errorlogs
```

Headless-runner запускает изолированный композитор Mutter и не отображает окна на рабочем столе пользователя. X11 smoke-тесты используют отдельный дисплей, локальные серверы фикстур и изолированные временные профили; живой сервис не вызывается. Тесты аккаунта и синхронизации дополнительно используют приватную сессию D-Bus и mock Secret Service в памяти. Интеграция macOS отложена в текущем объёме приёмки Phase 8.

## Сообщество

- [Telegram-канал](https://t.me/kitsune_linux) — новости и обновления
- [Telegram-чат](https://t.me/kitsune_linux_chat) — обсуждение и поддержка
- [Баг-трекер](https://altlinux.space/alt-gnome/Kitsune/issues) — сообщить об ошибке

## Участие в разработке

Проект приветствует вклад в виде исправлений и улучшений.

### Перевод

Работа с переводами ведётся через Meson:

```bash
meson compile -C _build kitsune-pot          # Обновить шаблон переводов
meson compile -C _build kitsune-update-po    # Обновить файлы переводов
```

## AniLiberty

Kitsune работает на базе контента команды [AniLiberty](https://anilibria.top) — некоммерческого проекта по переводу и озвучке аниме.

- [Сайт](https://anilibria.top)
- [Telegram](https://t.me/anilibria)
- [VK](https://vk.com/anilibria)
- [API документация](https://anilibria.top/api/docs/v1)

## Лицензия

Kitsune распространяется по лицензии [GPL-3.0-or-later](LICENSE).

---

> При разработке проекта использовались средства ИИ.

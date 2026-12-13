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

- Python 3.12+
- GTK 4
- Libadwaita >= 1.6
- GStreamer >= 1.24 (с плагинами gtk4paintablesink, hlsdemux)
- Libsoup 3
- Meson 1.0+
- Blueprint Compiler
- python3-keyring (для хранения сессионного токена)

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

### Необязательный предпросмотр на Vala

Для разработки миграции доступен отдельный нативный предпросмотр на Vala. Уже реализованы фундамент core/api/storage/platform, настоящий read-only срез каталог→релиз, ядро локальной библиотеки и локальный интерфейс «Избранного» и тегов: пагинация каталога, постеры, навигация, обработка офлайна, изменение позиций просмотра, теги, индекс эпизодов, raw-кеш релизов, автоколлекции и локальный Library facade с проверкой отката в Python 1.0.0. Этап 4 добавляет авторизацию и синхронизацию аккаунта: вход по логину/паролю и OTP, постоянные сессии, синхронизацию избранного/коллекций/позиций через очередь, merge/pull/reindex, очистку данных аккаунта и функциональный интерфейс авторизации/профиля с проверкой отката в Python 1.0.0 и acceptance-тестами на фикстурах. Этап 5 добавляет настольный плеер: сменный интерфейс backend, воспроизведение через GStreamer playbin3, все элементы управления PlayerView и навигацию по сериям, поворот экрана Mutter, сохранение позиций через очередь и защищённую синхронизацию при закрытии, с acceptance-тестами HLS/EOS и отката в Python 1.0.0. Этап 6 добавляет поиск и навигацию (диалог поиска, навигация поиска, discovery API, действия над релизами, потоки эпизодов, гейтинг взрослого контента), окно параметров с использованием хранилища и акцентным цветом, а также локализацию; внутренности SyncEngine разделены на `SyncDrainDispatcher` (слив очереди с батчингом таймкодов) и `SyncPullMerger` (стратегии подтягивания/слияния с сервера). Медиаклавиши, специфичные для macOS, исключены; поддержка Android остаётся следующим этапом на основе интерфейса backend. Приложение на Python остаётся основным (`-Dvala=disabled`); предпросмотр включается опцией `-Dvala=enabled` и использует идентификатор `net.armatik.Kitsune.Devel`, поэтому он изолирован от стабильного приложения `net.armatik.Kitsune` и не обращается к его профилю.

Для сборки предпросмотра нужны компилятор Vala и нативные файлы разработки GTK4/Libadwaita:

```bash
meson setup _build-vala-native -Dvala=enabled
meson compile -C _build-vala-native
meson test -C _build-vala-native --print-errorlogs vala-version
tests/run-xwayland.sh meson test -C _build-vala-native --print-errorlogs vala_preview_smoke vala_slice_smoke
```

Исполняемый файл — `_build-vala-native/src/vala/kitsune-vala`. Скрипт Xwayland запускает отдельный дисплей 1920x1080, гарантирует эту геометрию (или завершается с ошибкой) и задаёт `GDK_BACKEND=x11` для смоук-тестов, которые работают в изолированных временных профилях и с локальным сервером-фикстурой — обращения к живому сервису нет. Acceptance-смоук авторизации/синхронизации дополнительно использует приватную сессию D-Bus и mock Secret Service в памяти, ограниченный Devel-приложением. В основном наборе Python 30 тестов; с `-Dvala=enabled` нативный набор Vala содержит 61 тест (56 без X11 + 5 с X11), всего 91 включённый тест. Тесты этапа 5: `vala_gst_player`, `vala_player_view`, `vala_display_rotate`, `vala_player_smoke` и `vala_rollback_player`; среди тестов этапа 6 — `vala_localization`, `vala_search_dialog`, `vala_search_navigation`, `vala_preferences_window`, `vala_discovery_api`, `vala_release_actions`, `vala_episode_flows`, `vala_adult_gating` и `vala_application_actions`. Без `-Dvala=enabled` инструменты Vala не требуются, а предпросмотр не собирается и не устанавливается.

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

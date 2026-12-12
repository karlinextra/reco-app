> **Implementation note (Dec 2026).** This is the original product brief. The audio core is now a custom C++ engine on Oboe, not JUCE, and the app targets Android first — see `architecture.md`. Current status is in `../TODO.md`.

Recorder — Полное техническое задание и дизайн‑спецификация
Кратко: мобильный многодорожечный рекордер под Android/iOS с ностальгической отсылкой к портативным рекордерам (Zoom/Tascam) и современным минималистичным интерфейсом в духе Elektron / Teenage Engineering. Стек: Flutter (UI) + JUCE (аудио на C++), коммуникация через FFI. Цель — профессиональный, лёгкий в использовании инструмент для записи и базовой обработки (crop, normalize, simple EQ, «tape» эмуляция).

1. Концепция продукта
   Позиционирование: карманный профессиональный рекордер — простой, надёжный и красивый. Целевая аудитория: музыканты, подкастеры, field recorders, мобильные инженеры звука, творческие пользователи, ценящие эстетичный промышленный дизайн.
   Ключевые идеи дизайна:
   Лёгкая винтажная эстетика: пикселизированные акценты в логотипах/иконках, тёплые анимации, намёк на аналоговость (виниловые/ленточные текстуры в микро-анимациях), но в целом — современный минимализм.

Чёткая визуальная иерархия: крупные элементы управления, минимальное количество действий для записи.

Цвета и формы в духе TE/Electron: строгие геометрические формы, лаконичный грид, приятные контрасты.

2. Цели и критерии успеха
   Быстрая и надёжная запись аудио с поддержкой USB‑интерфейсов и встроенных микрофонов. Задержка минимальна, пропуски недопустимы.

UX — пользователь запускает запись менее чем в 3 тапa.

Минимальный набор обработки: crop, fade in/out, normalize, simple EQ, tape emulation.

Приложение ощущается профессионально: информативные VU-метры, видимость выбранных входов, формат/битрейт, индикатор клиппинга.

Выпуск первой версии (MVP) на Android + iOS за 10–12 недель с командой 2‑4 человека (оценочно).

3. Технический стек
   Frontend / UI: Flutter (Dart)
   Аудио-ядро: JUCE (C++) — сборка в форму библиотеки для Android (NDK) и iOS (static lib / framework).
   Связь UI ↔ аудио: FFI (Dart FFI) или platform channels (если нужен мост для определённых задач). Предпочтение — FFI для минимальной латентности.
   Сторонние библиотеки / инструменты:
   Android: Gradle, NDK, CMake

iOS: Xcode, CocoaPods / Swift Package Manager (если нужно)

Build: GitHub Actions / Bitrise / Codemagic для CI/CD (сборки для iOS/Android)

Analytics: optional (Firebase Analytics)

Crash reporting: Sentry / Firebase Crashlytics

Форматы записи: WAV (PCM 16/24/32), FLAC (lossless), optional AAC for small previews.
Поддержка USB‑интерфейсов: через JUCE (обёртка) и платформенные API; тестирование с Soundcraft, Focusrite, Zoom.

4. Архитектура приложения
   Модули:
   AudioCore (JUCE C++): управление устройствами, потоками, маршрутизацией каналов, VU/метрики, запись в файл, эффекты (tape), преобразования.

Platform Glue (C/C++): сборка и адаптация к Android/iOS (JNI/ObjC++ мосты если нужно).

Flutter UI: экраны, навигация, анимации, управление настройками.

Persistence: SQLite / simple JSON file для метаданных записей, пользовательских пресетов.

File Manager: экспорт / импорт (share sheet, Files, cloud).

Коммуникация:
FFI-минимум: команды (startRecording, stopRecording, listDevices, setInput, getLevels, applyEffect, crop, export). События от C++ в Dart — callback/stream.

5. Функциональные требования (MVP и Roadmap)
   MVP (обязательное для 1-й версии)
   - Выбор аудио-устройства (USB / встроенный микрофон).
   - Многоканальная запись: каждый входной канал может быть записан в отдельный файл (переключаемо: стерео/моно/многоканал).
   - Отображение каналов: для каждого входа — отдельная вертикальная VU-индикация уровня, с цветовой индикацией клиппинга (как на Tascam Portacapture X6).
   - Управление каналами: mute/solo, gain trim для каждого входа, отображение названия/номера канала.
   - Кнопки REC / PAUSE / STOP, таймер записи, метка времени.
   - Мини-просмотр waveform в реальном времени (по master или выбранному каналу).
   - Простой менеджер записей: превью, переименование, экспорт (share), удаление.
   - Базовая обработка: crop, fade in/out, normalize.
   - Tape‑эмуляция (авторский эффект) с 2–3 пресетами (subtle, warm, lo-fi).
   - Настройки: sample rate (44.1/48/96k), bit depth (16/24), folder/storage.

Roadmap (v1.1 — v2.0)
Undo/redo для обработки.

Multitrack timeline (несколько take/дорожек) и simple mixdown.

Доп. эффекты: compressor, high-pass filter, simple reverb.

Advanced device routing (multi I/O routing matrix).

Integration with cloud storage (Dropbox, Google Drive).

6. UI/UX — страницы и вкладки (полное описание)
   Общая навигация
   Bottom navigation (3 вкладки): Record, Library, Process. Дополнительно — боковое меню/шторка с Settings, Help, About.

A. Record (главная)
Цель: быстрый доступ к записи, мониторингу входов и контролю параметров.
Компоненты:
Верх: название проекта/сессии, кнопка меню (сохранить/назвать/экспорт).

Панель устройств: dropdown или horizontal list с доступными audio devices (иконка USB если подключено), состояние (connected), sample rate и bit depth.

VU/Level view: отдельные вертикальные полосы уровня для каждого входного канала (по количеству входов), пикселизированная шкала (ретро-отсылка, как на Tascam Portacapture X6). При клиппинге — красная мигание/индикатор.

Метки входов: название/номер канала, gain trim (слайдер), mute/solo для каждого канала.

Central control: большая круглая кнопка REC (пикселированный контур при idle), PAUSE, STOP. Под ней — таймер (часы), индикатор записи (REC blinking) и прогресс бар на время записи/максимальный размер файла.

Mini waveform live preview: компактная лента waveform с прокруткой в реальном времени (по master или выбранному каналу).

Quick actions: set marker, add note, insert take.

B. Library
Цель: просмотр, управление и экспорт записей.
Компоненты:
Список с карточками записей: waveform preview, duration, date, format, tags.

Фильтры/сортировка: по дате, длительности, метке.

Bulk actions: export, delete, share.

Preview player: play/pause, scrubbing, simple level monitor.

C. Process (обработка)
Цель: простая и быстрая постобработка аудиозаписи.
Компоненты:
Timeline view с возможностью select/crop region (pinch-to-zoom), markers.

Toolbar: Crop, Fade In/Out, Normalize, Tape, EQ (simplified: Low/High shelf sliders), Undo/Redo.

Параметры эффекта в виде карточек: для Tape — amount, wow/flutter, saturation, noise. Для crop/fade — точные временные поля.

Preview A/B: dry / effect toggle, bypass.

Export button: render selection or full file (format & quality settings modal).

D. Settings / About
General: theme (light/dark), language, sample rate default, storage location.

Devices: device-specific settings, firmware notes.

Help: quick start guide, compatibility list (tested interfaces), support contact.

7. Дизайн-система и стиль (ТЗ для дизайнера)
   Вдохновение: Elektron, Teenage Engineering, классические Zoom/Tascam рекордеры.
   Principles: минимализм + industrial details.

   **Новый эталонный стиль (см. reference2.jpg):**

   - Черный фон (#0F1724), белый текст, крупные элементы управления.
   - Главный мастер-блок (master section) вынесен отдельно, красный акцент (#FF4D4F), содержит:
     - Название файла (editable/auto)
     - Таймер записи (белый текст на красном фоне)
     - Крупные кнопки управления: Record (REC), Pause, Stop
     - Мастер-уровни (VU) — отдельная вертикальная индикация, крупная, с ретро/пиксельным стилем, красная индикация клиппинга
   - Дорожки (tracks) визуально отделены от мастера, каждая дорожка — отдельный блок с:
     - Названием/номером канала
     - VU-метром (отдельно от мастера)
     - Управлением mute/solo/gain (крупные кнопки/слайдеры)
     - Pixel/retro детали, строгий грид, лаконичные формы
   - Мини-просмотр waveform — на черном фоне, белая/красная линия, ретро-отсылка
   - Все элементы — крупные, с хорошей читаемостью, контрастностью (WCAG AA)
   - Цвета:
     - Primary: #0F1724 (черный/графит)
     - Accent: #FF4D4F (красный, мастер-блок, клиппинг)
     - Secondary: #FFFFFF (белый текст), #A8B3C0 (серый)
     - Warm: #FFB86B (оранжевый для индикаторов)
   - Анимации: плавные, но с ретро-отсылкой (blink, pixel, analog-leak)
   - Мастер и дорожки — четко разделены визуально и функционально

   Цвета:
   Primary: #0F1724 (темный графит)

Accent warm: #FFB86B (винтажный оранжево‑жёлтый для индикаторов)

Secondary: #A8B3C0 (приглушённый холодный)

Error/Clip: #FF4D4F (красный)

Backgrounds: light (#F6F7F9) и dark (#0B0E12)

Типография:
Primary UI: Inter / System UI (прочитаемость)

Display / Logo: пикселизированный или моноширинный акцент (subtle) — для маленького ретро-логотипа.

Иконография:
Простые геометрические иконки; для ретро-отсылок — использовать пиксель‑варианты (8–12px grid) для логотипа и небольших декоративных элементов.

Анимации:
Микровзаимодействия: кнопка REC — плавное увеличение при нажатии + пиксельный «blink» в idle.

VU метры — сглаженные, с тонким «analog‑leak» эффектом (subtle glow).

Переходы между вкладками — slide + slight scale.

Мокапы: предоставить макеты для 3 экранов (Android 360dp, iPhone 390pt) в light/dark.
Accessibility:
Контрастность WCAG AA для текста.

Большие тап‑таргеты (не менее 44pt).

Поддержка VoiceOver/TalkBack для основных действий (REC/STOP/Save).

---

**Аудио/Сохранение:**

- При сохранении файлов использовать максимальный доступный битрейт/разряд (WAV 24/32bit, FLAC, auto-select best).
- Имя файла отображается в мастер-блоке, редактируемое или авто-генерируемое.
- Мастер-уровни и дорожки — раздельные, мастер всегда отображается отдельно.
- В UI предусмотреть отображение формата/битрейта текущей записи.

8. Аудио‑спецификации и требования

   - Поддержка sample rates 44.1kHz, 48kHz, 96kHz.
   - Bit depths: 16/24 (основное), 32-bit float — опционально.
   - Форматы: WAV (PCM), FLAC. Экспорт в AAC/MP3 для быстрых превью.
   - Многоканальная запись: каждый входной канал может быть записан в отдельный файл (имя файла с номером/названием канала).
   - Передача уровней сигнала (VU) и клиппинга по каждому каналу в UI (FFI, обновление не реже 30 Гц).
   - Запись напрямую на диск с буферизацией и предохранителем от потери данных при прерываниях.
   - Мониторинг без эха: hardware monitoring preferred, software monitoring optional (latency aware).
   - Threading: отдельный RT-аудио поток (в C++), минимальные операции в критической секции, все тяжёлые операции (кодирование, экспорт) в фоновых потоках.

9. Требования к тестированию и совместимости
   Платформы: Android 9+ (API 28+) и iOS 13+
   Совместимое оборудование (первоначально тестировать):
   Soundcraft (модель пользователя), Focusrite Scarlett (móvil), Zoom Hx/m/series, generic UAC1/UAC2 interfaces.

Тесты:
Unit tests для логики (Flutter + C++ где возможно).

Integration tests: device enumeration, start/stop recording, export, processing.

Performance: stress test записи 2/4/8 каналов на 96k/24bit — измерить CPU/memory/dropped buffers.

Battery/heat test: 1‑2 часа записи.

10. CI/CD и сборки
    GitHub repo с 2 main directories: /flutter_app и /audio_core.

GitHub Actions workflows:

Linting (Dart, C++), unit tests.

Android build (Debug/Release), iOS build (macOS runner) — automated artifact generation.

Distribution: TestFlight (iOS), Internal testing / Play Console (Android).

11. Роли и примерный план работ (MVP, 10–12 недель)
    Команда (рекомендуемая):
    1× Mobile Engineer (Flutter, Dart)

1× C++ Audio Engineer (JUCE, NDK, Xcode)

1× UI/UX Designer (mockups, icons, animation prototype)

1× QA / Tester (audio devices)

Частично: DevOps (CI/CD) — 0.2 FTE

Sprint план (пример):
Week 0: Project setup, repo, continuous integration, initial design direction.

Weeks 1–3: AudioCore MVP (device listing, input capture, simple WAV recording, VU meters).

Weeks 4–6: Flutter UI MVP (Record screen, device selection, FFI bridge). Integration testing on devices.

Weeks 7–8: Library + basic Process screen (crop/normalize/tape effect rudiments).

Weeks 9–10: Polish UI/animations, accessibility, export, bugfix.

Week 11–12: Testing, performance tuning, release prep (TestFlight / Play Internal).

12. Deliverables
    Исходники (Flutter app + C++ JUCE module) с README и инструкциями по сборке.

Дизайн assets: логотип в нескольких размерах, иконки, цветовая палитра, Figma / Sketch файлы с макетами.

Automated CI build pipelines.

Тестовые отчёты: performance & compatibility.

Документация API (FFI интерфейсы) и инструкции по подключению новых эффектов.

13. Риски и альтернативы
    Риски:
    Некоторая несовместимость JUCE с новейшими фичами Android low‑latency API (Oboe). Решение: при необходимости профильный модуль на Oboe для Android и использовать JUCE для общего DSP.

USB‑интерфейсы с проприетарными драйверами (редкие устройства) — нужно тестирование.

Альтернатива: если после прототипа обнаружится, что latency/compatibility критичны, можно мигрировать AudioCore для Android на Oboe, сохранив общую архитектуру.

14. Assets checklist для передачи дизайнеру/разработчику
    Логотипы (SVG, 3 sizes) — regular / pixel variant.

App icons (Android adaptive icons, iOS set).

UI kit (Figma) — компоненты: buttons, sliders, meters, timeline.

Micro animations (Lottie or small demo GIFs).

Color tokens, typography tokens, spacing system.

15. Техническое задание для реализации эффекта "Tape" (коротко)
    Цель: имитация старой магнитной ленты с мягкой сатурацией, легким wow/flutter, шипением/шумом и небольшим срезом высоких частот.
    Параметры:
    Saturation amount (0–1)

Wow/Flutter depth & speed

High-cut frequency (LP)

Tape noise level

Low-frequency hump (bass boost)

Реализация: DSP chain: input → gentle soft-clipping (tube/tanh) → small time modulation (LFO on delay in ms for wow/flutter) → LP filter → add noise (sampled tape hiss) → output gain.

16. Что дальше — действия на сегодня (шаги для старта)
1. Обновить архитектуру и TODO-лист под многоканальный режим, расширенные VU-метры и поканальную запись.
1. Реализовать в JUCE:
   - Получение списка устройств и каналов
   - Передачу уровней по каждому каналу (VU, clip)
   - Многоканальную запись (отдельные файлы)
   - Управление mute/solo/gain
1. В Flutter:
   - UI для отображения каналов, VU-метров, управления mute/solo/gain
   - Индикация клиппинга, waveform preview
   - Управление записью (REC/PAUSE/STOP)
1. Интеграция через FFI: команды управления, стриминг уровней и статусов
1. Обновить документацию и инструкции по сборке
1. Подготовить тесты (unit/integration) и CI

Если хочешь, я могу сразу сгенерировать README для репозитория с инструкциями по сборке (Android/iOS) и шаблоном FFI API — чтобы команда могла быстро начать. Напиши — и я добавлю это в отдельный файл.

// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

public enum AppLanguage: String, Codable, CaseIterable, Sendable {
    case en, ru

    /// Shown in the language picker in its own language.
    public var nativeName: String { self == .en ? "English" : "Русский" }
    public var locale: Locale { Locale(identifier: self == .en ? "en_US" : "ru_RU") }
}

/// Interface strings. Our own table (not .lproj) so the language switches live, without restart.
public enum L {
    /// Set by the app from settings; used when no language is passed explicitly.
    nonisolated(unsafe) public static var current: AppLanguage = .en

    public static func t(_ key: Key, _ language: AppLanguage = current) -> String {
        table(language)[key] ?? en[key] ?? key.rawValue
    }

    /// Formatted text: `%@` for strings, `%d` for integers.
    public static func f(_ key: Key, _ language: AppLanguage = current, _ args: CVarArg...) -> String {
        String(format: t(key, language), locale: language.locale, arguments: args)
    }

    /// Bytes as decimal gigabytes with one digit, in the language's notation («4.0» / «4,0»).
    public static func gigabytes(_ bytes: Int64, _ language: AppLanguage = current) -> String {
        String(format: "%.1f", locale: language.locale, Double(bytes) / 1_000_000_000)
    }

    /// A download error as shown to the user: no network → our own text in the interface language (the system's
    /// text comes in the macOS language); anything else keeps its own description.
    public static func downloadError(_ error: Error, _ language: AppLanguage = current) -> String {
        let e = error as NSError
        let offline = [NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorDataNotAllowed,
                       NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorTimedOut]
        if e.domain == NSURLErrorDomain, offline.contains(e.code) { return t(.errNoInternet, language) }
        return error.localizedDescription
    }

    private static func table(_ language: AppLanguage) -> [Key: String] {
        language == .en ? en : ru
    }

    public enum Key: String, CaseIterable, Sendable {
        // status & menu
        case loadingModel, loadingModelPercent, ready, readyNoHotkey, tapOrHold, holdOnly, recording, transcribing
        case hotkeyTaken, historyEmpty, recentHeader
        case menuSettings, menuOpenHistory, menuOpenLog, menuCheckForUpdates, menuGrantAccessibility, menuResetError, menuQuit
        case errModel, errMicrophone, errNoAccessibility, errTranscription, errModelNotLoaded
        case errNoMicrophone, errAudioConversion
        // hidden main menu
        case menuCloseWindow, menuEdit, menuUndo, menuRedo, menuCut, menuCopy, menuPaste, menuSelectAll
        // live bar
        case barSpeak, barRecognizing, barPolishing
        // settings window
        case settingsTitle, pageHome, pageVocabulary, pageShortcuts, pageSound, pageGeneral
        case statWPM, statWords, statApps, statSaved, recentRecordings, emptyHistory, copied, clickToCopy
        case vocabFrom, vocabTo, vocabAdd, vocabFooter, vocabHeader, vocabEmpty, vocabDeleteMarker
        case shortcutsHeader, roleToggle, roleToggleHint, rolePushToTalk, rolePushToTalkHint
        case roleCancel, roleCancelHint, roleSend, roleSendHint
        case shortcutPress, shortcutNotSet, shortcutChange, shortcutCancel, shortcutReset
        case validationNeedsModifier, validationAlreadyUsed
        case soundEffects, soundSet, themeSystem, themeSoft, themeOff
        case recordingSection, microphone, microphoneDefault, microphoneMissing
        case mediaWhileRecording, mediaPause, mediaNothing
        case recordingWindowSection, recordingWindowLabel, windowBar, windowNone
        case applicationSection, launchAtLogin, openLog, openDataFolder, language
        // speech models
        case speechModel, modelParakeet, modelTinyEnRuUk, modelTinyBgSrHrBsSlMk
        case errDownloadChecksum, errDownloadArchive, modelChoice
        case recognitionLanguages, recognitionLanguagesHint
        // text polish (R58)
        case textPolish, textPolishHint, polishDownloading, polishLoading, polishFailed, polishUnsupported, polishCancelDownload
        // polish instruction (R58, 2026-12-26)
        case polishInstruction, polishInstructionReset, polishInstructionCount, polishInstructionHint, polishAllowStyle
        case polishSetupCopy, polishSetupCopied
        // polish on by default, Welcome row (0.7.3)
        case polishWaiting, polishNoSpace, polishRetry, polishSkip, polishTurnOn
        case stepPolishTitle, stepPolishHint, stepPolishReady, stepPolishOff
        // permission guide next to System Settings (0.7.3)
        case guideTitle, guideNotInList, guideClose, guidePicture, errNoInternet, menuRetryPolish, polishProgressLabel
        // durations
        case durationUnderMinute, durationMinutes, durationHours, durationHoursMinutes
        // welcome checklist
        case menuHowToUse, welcomeTitle, welcomeSubtitle, stepMicTitle, stepMicHint, stepMicButton, stepMicDenied, openSystemSettings, stepAxTitle, stepAxHint, stepAxButton, stepAxWaiting, stepLockedHint, stepModelTitle, stepModelHint, stepModelFailed, stepDone, howToTitle, howToTap, howToHold, howToCancel, howToMore, tryTitle, tryPlaceholder, tryLocked, welcomeOpenSettings, welcomeFinish
    }

    private static let en: [Key: String] = [
        .loadingModel: "Loading model…",
        .loadingModelPercent: "Loading model… %d%%",
        .ready: "Ready — %@",
        .readyNoHotkey: "Ready — no shortcut set (Settings → Shortcuts)",
        .tapOrHold: "%@ (tap/hold)",
        .holdOnly: "%@ (hold)",
        .recording: "Recording…",
        .transcribing: "Transcribing…",
        .hotkeyTaken: "%@ is taken by another app (superwhisper?)",
        .historyEmpty: "History is empty",
        .recentHeader: "Recent (click to copy)",
        .menuSettings: "Settings…",
        .menuOpenHistory: "Open history (JSON)",
        .menuOpenLog: "Open log",
        .menuCheckForUpdates: "Check for Updates…",
        .menuGrantAccessibility: "Allow pasting (Accessibility)…",
        .menuResetError: "Reset error",
        .menuQuit: "Quit",
        .errModel: "Model: %@",
        .errMicrophone: "Microphone: %@",
        .errNoAccessibility: "No Accessibility access — text is on the clipboard",
        .errTranscription: "Transcription: %@",
        .errModelNotLoaded: "The model isn't loaded yet",
        .errNoMicrophone: "No microphone available",
        .errAudioConversion: "Couldn't set up audio conversion",
        .menuCloseWindow: "Close Window",
        .menuEdit: "Edit",
        .menuUndo: "Undo",
        .menuRedo: "Redo",
        .menuCut: "Cut",
        .menuCopy: "Copy",
        .menuPaste: "Paste",
        .menuSelectAll: "Select All",
        .barSpeak: "Speak…  (Esc to cancel)",
        .barRecognizing: "Recognizing speech",
        .barPolishing: "Polishing text",
        .settingsTitle: "Mynah — Settings",
        .pageHome: "Home",
        .pageVocabulary: "Vocabulary",
        .pageShortcuts: "Shortcuts",
        .pageSound: "Sound",
        .pageGeneral: "General",
        .statWPM: "words per minute",
        .statWords: "words total",
        .statApps: "apps",
        .statSaved: "saved vs typing at 40 WPM",
        .recentRecordings: "Recent recordings",
        .emptyHistory: "Nothing yet — press %@ and say something.",
        .copied: "Copied",
        .clickToCopy: "Click to copy",
        .vocabFrom: "Recognized as",
        .vocabTo: "Replace with",
        .vocabAdd: "Add",
        .vocabFooter: "Replacements are applied to the text before pasting: case-insensitive, whole words only.",
        .vocabHeader: "Replacements",
        .vocabEmpty: "No replacements yet",
        .vocabDeleteMarker: "(remove)",
        .shortcutsHeader: "Keyboard shortcuts",
        .roleToggle: "Record (tap / hold)",
        .roleToggleHint: "Tap to start/stop, hold to record while held",
        .rolePushToTalk: "Push to Talk",
        .rolePushToTalkHint: "Hold to record, release when done",
        .roleCancel: "Cancel recording",
        .roleCancelHint: "During a recording: discard without pasting",
        .roleSend: "Send",
        .roleSendHint: "During a recording: paste the text and press Return",
        .shortcutPress: "Press a shortcut…  ⌫ clears",
        .shortcutNotSet: "Not set",
        .shortcutChange: "Change",
        .shortcutCancel: "Cancel",
        .shortcutReset: "Restore default",
        .validationNeedsModifier: "Needs a modifier (⌃⌥⇧⌘) or an F-key — otherwise the key stops typing",
        .validationAlreadyUsed: "Already used: %@",
        .soundEffects: "Sound effects",
        .soundSet: "Set",
        .themeSystem: "System",
        .themeSoft: "Soft",
        .themeOff: "Off",
        .recordingSection: "Recording",
        .microphone: "Microphone",
        .microphoneDefault: "System default",
        .microphoneMissing: "Disconnected — using system default",
        .mediaWhileRecording: "Music while recording",
        .mediaPause: "Pause",
        .mediaNothing: "Do nothing",
        .recordingWindowSection: "Recording window",
        .recordingWindowLabel: "Show while recording",
        .windowBar: "Live bar",
        .windowNone: "No window",
        .applicationSection: "Application",
        .launchAtLogin: "Launch at login",
        .openLog: "Open log",
        .openDataFolder: "Open data folder",
        .language: "Language",
        .speechModel: "Speech model",
        .modelParakeet: "Parakeet v3 — 25 languages (default)",
        .modelTinyEnRuUk: "tinyasr — English, Russian, Ukrainian",
        .modelTinyBgSrHrBsSlMk: "tinyasr — Bulgarian, Serbian, Croatian, Bosnian, Slovenian, Macedonian",
        .errDownloadChecksum: "the downloaded file is damaged (checksum mismatch) — try again",
        .errDownloadArchive: "the downloaded file can't be unpacked — try again",
        .modelChoice: "%@ · ~%d MB",
        .recognitionLanguages: "Recognition languages",
        .recognitionLanguagesHint: "Mynah recognizes speech only in the checked languages. At least one stays checked.",
        .textPolish: "Text polish",
        .textPolishHint: "Before pasting, a local model adds punctuation and capitals and removes fillers (um, uh) and repeated words. By default it does not rephrase; it never translates, and the text stays on this Mac. Downloads a %@ GB model once. If the model is not ready or slow, the text is pasted as recognized.",
        .polishDownloading: "Downloading model… %d%%",
        .polishLoading: "Loading model…",
        .polishFailed: "Model error: %@",
        .polishUnsupported: "Needs a Mac with Apple Silicon",
        .polishCancelDownload: "Cancel download",
        .polishWaiting: "Starts after the speech model",
        .polishNoSpace: "Not enough disk space: needs %@ GB free, %@ GB available",
        .polishRetry: "Retry",
        .polishSkip: "Skip",
        .polishTurnOn: "Turn on",
        .stepPolishTitle: "Text polish model (%@ GB)",
        .stepPolishHint: "Until it is ready, text is pasted without polish.",
        .stepPolishReady: "Fixes punctuation and misheard words before pasting.",
        .stepPolishOff: "Off. You can turn it on in Settings → General.",
        .guideTitle: "Turn on Mynah in Privacy & Security → %@",
        .guideNotInList: "Not in the list? Click + below it, or drag this icon into the list.",
        .guideClose: "Close",
        .guidePicture: "Picture: System Settings, Privacy & Security, %@, the Mynah switch",
        .errNoInternet: "No internet connection",
        .menuRetryPolish: "Retry polish model download",
        .polishProgressLabel: "Text polish model download",
        .polishInstruction: "Polish instruction",
        .polishInstructionReset: "Reset to default",
        .polishInstructionCount: "%d / %d",
        .polishInstructionHint: "Tells the model how to edit your text. Without «Allow style changes» only punctuation and misheard words change, not the style.",
        .polishAllowStyle: "Allow style changes",
        .polishSetupCopy: "Copy setup prompt",
        .polishSetupCopied: "Copied. Paste it into ChatGPT or Claude, answer the questions, paste the result here.",
        .durationUnderMinute: "< 1 min",
        .durationMinutes: "%d min",
        .durationHours: "%d h",
        .durationHoursMinutes: "%d h %d min",
        .menuHowToUse: "How to use…",
        .welcomeTitle: "Welcome to Mynah",
        .welcomeSubtitle: "Dictate into any app. Speech is recognized right on this Mac — nothing leaves it.",
        .stepMicTitle: "Microphone",
        .stepMicHint: "So Mynah can hear you while the shortcut is active.",
        .stepMicButton: "Allow Microphone",
        .stepMicDenied: "Access was denied. Turn on Mynah in System Settings → Privacy & Security → Microphone.",
        .openSystemSettings: "Open System Settings",
        .stepAxTitle: "Accessibility",
        .stepAxHint: "So Mynah can paste the text into the app you're typing in. Turn Mynah on in the list.",
        .stepAxButton: "Allow Accessibility",
        .stepAxWaiting: "Waiting for Mynah to be turned on in System Settings…",
        .stepLockedHint: "Available after the previous step.",
        .stepModelTitle: "Speech model",
        .stepModelHint: "Downloads once (~%d MB), then everything works offline.",
        .stepModelFailed: "Download failed: %@",
        .stepDone: "Done",
        .howToTitle: "How to use",
        .howToTap: "Tap — start, tap again — stop",
        .howToHold: "Hold — records while held",
        .howToCancel: "Cancel recording",
        .howToMore: "Shortcuts, sounds, vocabulary and language are in Settings.",
        .tryTitle: "Try it here",
        .tryPlaceholder: "Click here, press %@ and say something…",
        .tryLocked: "Available when the steps above are done.",
        .welcomeOpenSettings: "Open Settings",
        .welcomeFinish: "Finish",
    ]

    private static let ru: [Key: String] = [
        .loadingModel: "Загрузка модели…",
        .loadingModelPercent: "Загрузка модели… %d%%",
        .ready: "Готово — %@",
        .readyNoHotkey: "Готово — хоткей не задан (Настройки → Горячие клавиши)",
        .tapOrHold: "%@ (нажать/удерживать)",
        .holdOnly: "%@ (удерживать)",
        .recording: "Запись…",
        .transcribing: "Распознавание…",
        .hotkeyTaken: "%@ занят другим приложением (superwhisper?)",
        .historyEmpty: "История пуста",
        .recentHeader: "Последние (клик — скопировать)",
        .menuSettings: "Настройки…",
        .menuOpenHistory: "Открыть историю (JSON)",
        .menuOpenLog: "Открыть лог",
        .menuCheckForUpdates: "Проверить обновления…",
        .menuGrantAccessibility: "Разрешить вставку (Accessibility)…",
        .menuResetError: "Сбросить ошибку",
        .menuQuit: "Выход",
        .errModel: "Модель: %@",
        .errMicrophone: "Микрофон: %@",
        .errNoAccessibility: "Нет доступа Accessibility — текст в буфере",
        .errTranscription: "Распознавание: %@",
        .errModelNotLoaded: "Модель ещё не загружена",
        .errNoMicrophone: "Нет доступного микрофона",
        .errAudioConversion: "Не удалось настроить конвертацию аудио",
        .menuCloseWindow: "Закрыть окно",
        .menuEdit: "Правка",
        .menuUndo: "Отменить",
        .menuRedo: "Повторить",
        .menuCut: "Вырезать",
        .menuCopy: "Копировать",
        .menuPaste: "Вставить",
        .menuSelectAll: "Выбрать все",
        .barSpeak: "Говорите…  (Esc — отмена)",
        .barRecognizing: "Идёт распознавание",
        .barPolishing: "Идёт полировка",
        .settingsTitle: "Mynah — настройки",
        .pageHome: "Главная",
        .pageVocabulary: "Словарь",
        .pageShortcuts: "Горячие клавиши",
        .pageSound: "Звук",
        .pageGeneral: "Общие",
        .statWPM: "слов в минуту",
        .statWords: "слов всего",
        .statApps: "приложений",
        .statSaved: "сэкономлено vs печать 40 WPM",
        .recentRecordings: "Недавние записи",
        .emptyHistory: "Пока пусто — нажмите %@ и скажите что-нибудь.",
        .copied: "Скопировано",
        .clickToCopy: "Клик — скопировать",
        .vocabFrom: "Что распозналось",
        .vocabTo: "На что заменить",
        .vocabAdd: "Добавить",
        .vocabFooter: "Замены применяются к тексту перед вставкой: без учёта регистра, только целые слова.",
        .vocabHeader: "Замены",
        .vocabEmpty: "Пока нет замен",
        .vocabDeleteMarker: "(удалить)",
        .shortcutsHeader: "Горячие клавиши",
        .roleToggle: "Запись (нажать / удерживать)",
        .roleToggleHint: "Нажать — старт/стоп, удерживать — запись, пока держишь",
        .rolePushToTalk: "Push to Talk",
        .rolePushToTalkHint: "Удерживать — запись, отпустить — готово",
        .roleCancel: "Отмена записи",
        .roleCancelHint: "Во время записи: отменить без вставки",
        .roleSend: "Отправить",
        .roleSendHint: "Во время записи: вставить текст и нажать Return",
        .shortcutPress: "Нажмите сочетание…  ⌫ — очистить",
        .shortcutNotSet: "Не задано",
        .shortcutChange: "Изменить",
        .shortcutCancel: "Отмена",
        .shortcutReset: "Вернуть по умолчанию",
        .validationNeedsModifier: "Нужен модификатор (⌃⌥⇧⌘) или F-клавиша — иначе клавиша перестанет печатать",
        .validationAlreadyUsed: "Уже занято: %@",
        .soundEffects: "Звуковые эффекты",
        .soundSet: "Набор",
        .themeSystem: "Системные",
        .themeSoft: "Мягкие",
        .themeOff: "Выкл",
        .recordingSection: "Запись",
        .microphone: "Микрофон",
        .microphoneDefault: "Системный (по умолчанию)",
        .microphoneMissing: "Отключён — используется системный",
        .mediaWhileRecording: "Музыка во время записи",
        .mediaPause: "Ставить на паузу",
        .mediaNothing: "Ничего не делать",
        .recordingWindowSection: "Окно записи",
        .recordingWindowLabel: "Во время записи показывать",
        .windowBar: "Живой бар",
        .windowNone: "Без окна",
        .applicationSection: "Приложение",
        .launchAtLogin: "Запускать при входе в систему",
        .openLog: "Открыть лог",
        .openDataFolder: "Открыть папку данных",
        .language: "Язык",
        .speechModel: "Модель распознавания",
        .modelParakeet: "Parakeet v3 — 25 языков (по умолчанию)",
        .modelTinyEnRuUk: "tinyasr — английский, русский, украинский",
        .modelTinyBgSrHrBsSlMk: "tinyasr — болгарский, сербский, хорватский, боснийский, словенский, македонский",
        .errDownloadChecksum: "скачанный файл повреждён (не совпала контрольная сумма) — попробуйте ещё раз",
        .errDownloadArchive: "скачанный файл не распаковывается — попробуйте ещё раз",
        .modelChoice: "%@ · ~%d МБ",
        .recognitionLanguages: "Языки распознавания",
        .recognitionLanguagesHint: "Mynah распознаёт речь только на отмеченных языках. Хотя бы один остаётся отмеченным.",
        .textPolish: "Полировка текста",
        .textPolishHint: "Перед вставкой локальная модель расставляет знаки препинания и заглавные буквы, убирает слова-паразиты (э, ну) и повторы. По умолчанию не перефразирует; никогда не переводит, текст не покидает этот Mac. Один раз скачивает модель на %@ ГБ. Если модель не готова или медлит, вставляется распознанный текст.",
        .polishDownloading: "Загрузка модели… %d%%",
        .polishLoading: "Загрузка модели…",
        .polishFailed: "Ошибка модели: %@",
        .polishUnsupported: "Нужен Mac с Apple Silicon",
        .polishCancelDownload: "Отменить загрузку",
        .polishWaiting: "Начнётся после модели распознавания",
        .polishNoSpace: "Мало места на диске: нужно %@ ГБ свободных, есть %@ ГБ",
        .polishRetry: "Повторить",
        .polishSkip: "Не нужна",
        .polishTurnOn: "Включить",
        .stepPolishTitle: "Модель полировки текста (%@ ГБ)",
        .stepPolishHint: "Пока она не готова, текст вставляется без полировки.",
        .stepPolishReady: "Исправляет пунктуацию и неверно распознанные слова перед вставкой.",
        .stepPolishOff: "Выключена. Включить можно в Настройках → Общие.",
        .guideTitle: "Включите Mynah в Privacy & Security → %@",
        .guideNotInList: "Нет в списке? Нажмите + под ним или перетащите эту иконку в список.",
        .guideClose: "Закрыть",
        .guidePicture: "Картинка: System Settings, Privacy & Security, %@, переключатель Mynah",
        .errNoInternet: "Нет подключения к интернету",
        .menuRetryPolish: "Повторить загрузку модели полировки",
        .polishProgressLabel: "Загрузка модели полировки",
        .polishInstruction: "Инструкция для полировки",
        .polishInstructionReset: "Сбросить",
        .polishInstructionCount: "%d / %d",
        .polishInstructionHint: "Говорит модели, как править текст. Без «Разрешить менять стиль» меняются только пунктуация и неверно распознанные слова, но не стиль.",
        .polishAllowStyle: "Разрешить менять стиль",
        .polishSetupCopy: "Скопировать промпт для настройки",
        .polishSetupCopied: "Скопировано. Вставь в ChatGPT или Claude, ответь на вопросы, результат вставь сюда.",
        .durationUnderMinute: "< 1 мин",
        .durationMinutes: "%d мин",
        .durationHours: "%d ч",
        .durationHoursMinutes: "%d ч %d мин",
        .menuHowToUse: "Как пользоваться…",
        .welcomeTitle: "Добро пожаловать в Mynah",
        .welcomeSubtitle: "Диктуйте в любое приложение. Речь распознаётся прямо на этом Mac — ничего не уходит в интернет.",
        .stepMicTitle: "Микрофон",
        .stepMicHint: "Чтобы Mynah слышал вас, пока активен хоткей.",
        .stepMicButton: "Разрешить микрофон",
        .stepMicDenied: "Доступ запрещён. Включите Mynah в Системных настройках → Конфиденциальность → Микрофон.",
        .openSystemSettings: "Открыть Системные настройки",
        .stepAxTitle: "Универсальный доступ",
        .stepAxHint: "Чтобы Mynah вставлял текст в приложение, где вы печатаете. Включите Mynah в списке.",
        .stepAxButton: "Разрешить доступ",
        .stepAxWaiting: "Ждём, пока Mynah включат в Системных настройках…",
        .stepLockedHint: "Станет доступно после предыдущего шага.",
        .stepModelTitle: "Модель распознавания",
        .stepModelHint: "Скачивается один раз (~%d МБ), потом всё работает без интернета.",
        .stepModelFailed: "Не удалось скачать: %@",
        .stepDone: "Готово",
        .howToTitle: "Как пользоваться",
        .howToTap: "Нажать — старт, ещё раз — стоп",
        .howToHold: "Удерживать — запись, пока держите",
        .howToCancel: "Отменить запись",
        .howToMore: "Хоткеи, звуки, словарь и язык — в настройках.",
        .tryTitle: "Попробуйте здесь",
        .tryPlaceholder: "Нажмите сюда, потом %@ и скажите что-нибудь…",
        .tryLocked: "Станет доступно, когда шаги выше будут готовы.",
        .welcomeOpenSettings: "Открыть настройки",
        .welcomeFinish: "Готово",
    ]
}

extension HotkeyRole {
    public func title(_ language: AppLanguage) -> String {
        switch self {
        case .toggle: return L.t(.roleToggle, language)
        case .pushToTalk: return L.t(.rolePushToTalk, language)
        case .cancel: return L.t(.roleCancel, language)
        case .send: return L.t(.roleSend, language)
        }
    }

    public func hint(_ language: AppLanguage) -> String {
        switch self {
        case .toggle: return L.t(.roleToggleHint, language)
        case .pushToTalk: return L.t(.rolePushToTalkHint, language)
        case .cancel: return L.t(.roleCancelHint, language)
        case .send: return L.t(.roleSendHint, language)
        }
    }
}

extension DurationFormat {
    public static func short(_ seconds: TimeInterval, language: AppLanguage) -> String {
        let minutes = Int(seconds) / 60
        if minutes < 1 { return L.t(.durationUnderMinute, language) }
        let h = minutes / 60, m = minutes % 60
        switch (h, m) {
        case (0, _): return L.f(.durationMinutes, language, m)
        case (_, 0): return L.f(.durationHours, language, h)
        default: return L.f(.durationHoursMinutes, language, h, m)
        }
    }
}

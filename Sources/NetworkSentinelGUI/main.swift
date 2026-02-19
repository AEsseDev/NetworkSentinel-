import SwiftUI
import SentinelCore
import Foundation
import AppKit

enum InterfaceMode: String, CaseIterable, Identifiable {
    case novice
    case expert

    var id: String { rawValue }

    var title: String {
        switch self {
        case .novice: return "Новичок"
        case .expert: return "Эксперт"
        }
    }
}

struct ProcessAdvice {
    let name: String
    let whatIsIt: String
    let normalWhen: String
    let checkWhen: String
}

struct SessionHistoryItem: Identifiable {
    let id: String
    let startedAt: Date
    let finishedAt: Date?
    let kind: String
    let status: String
    let sampleCount: Int
}

struct PermissionCheckItem: Identifiable {
    let id = UUID()
    let title: String
    let status: String
    let hint: String
}

@main
struct NetworkSentinelGUIApp: App {
    @StateObject private var vm = DashboardViewModel()

    var body: some Scene {
        WindowGroup("Network Sentinel", id: "dashboard") {
            SentinelDashboardView(vm: vm)
                .frame(minWidth: 1180, minHeight: 780)
        }

        MenuBarExtra("Sentinel", systemImage: "shield.lefthalf.filled") {
            MenuBarContent(vm: vm)
        }
    }
}

@MainActor
final class DashboardViewModel: ObservableObject {
    private final class BackgroundHooks: @unchecked Sendable {
        let operation: () throws -> Void
        let finalize: (() -> Void)?

        init(operation: @escaping () throws -> Void, finalize: (() -> Void)?) {
            self.operation = operation
            self.finalize = finalize
        }
    }

    @Published var captureDuration = "20s"
    @Published var reportDuration = "20m"
    @Published var watchDuration = "2m"
    @Published var explainDuration = "20m"
    @Published var explainQuery = "codex"
    @Published var selectedProfile: WatchProfile = .gaming

    @Published var isBusy = false
    @Published var statusLine = "Готово к работе"
    @Published var reportPath = ""
    @Published var casePath = ""
    @Published var explainBody = ""
    @Published var explainSummary = "Пока нет пояснения"
    @Published var explainRecommendation = "Выберите процесс и нажмите «Пояснить процесс»."
    @Published var explainProcessInfo = "Для популярных системных процессов здесь будут подсказки."
    @Published var showExplainDetails = false
    @Published var showExplainModal = false
    @Published var riskLevel = "Не оценён"
    @Published var riskHint = "Соберите отчёт, чтобы понять, есть ли проблема."
    @Published var reportPreview = ""
    @Published var alertsPreview = ""
    @Published var uiMode: InterfaceMode = .novice
    @Published var showReportDetails = false
    @Published var showAlertsDetails = false
    @Published var launchAtLogin = false
    @Published var activeTaskLine = ""
    @Published var activeTaskSeconds = 0
    @Published var showToast = false
    @Published var toastMessage = ""

    @Published var showOnboarding = false
    @Published var onboardingStep = 0
    @Published var onboardingDontShowAgain = false
    @Published var showQuickDiagnoseResult = false
    @Published var quickDiagnoseIssueFound = false
    @Published var quickDiagnoseSummary = ""
    @Published var showQuickDiagnoseProgress = false
    @Published var quickDiagnoseProgressText = "Подготовка..."
    @Published var showAutoFixConfirm = false
    @Published var lastAutoFixSummary = "Автоисправления пока не применялись."
    @Published var sessionHistory: [SessionHistoryItem] = []
    @Published var permissionChecks: [PermissionCheckItem] = []
    @Published var showPermissionGuide = false

    private let runtime = SentinelRuntime()
    private let storage = Storage()
    private let autoStart = AutoStartManager()

    private let onboardingHideKey = "ns_gui_hide_onboarding"
    private let uiModeKey = "ns_gui_mode"
    private var activityTimer: Timer?

    init() {
        launchAtLogin = autoStart.isEnabled()
        let hidden = UserDefaults.standard.bool(forKey: onboardingHideKey)
        showOnboarding = !hidden
        if let mode = InterfaceMode(rawValue: UserDefaults.standard.string(forKey: uiModeKey) ?? "") {
            uiMode = mode
        }
        hydrateLatestArtifacts()
        refreshSessionHistory()
        refreshPermissions()
        logGUI("init completed")
    }

    func setUIMode(_ mode: InterfaceMode) {
        uiMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: uiModeKey)
        statusLine = "Режим: \(mode.title)"
        pushToast(statusLine)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try autoStart.setEnabled(enabled)
            launchAtLogin = autoStart.isEnabled()
            statusLine = enabled ? "Автостарт включён" : "Автостарт отключён"
            pushToast(statusLine)
        } catch {
            launchAtLogin = autoStart.isEnabled()
            statusLine = "Ошибка автостарта: \(error.localizedDescription)"
            pushToast(statusLine)
        }
    }

    func onboardingNext() {
        onboardingStep = min(onboardingStep + 1, OnboardingContent.pages.count - 1)
    }

    func onboardingBack() {
        onboardingStep = max(onboardingStep - 1, 0)
    }

    func closeOnboarding() {
        if onboardingDontShowAgain {
            UserDefaults.standard.set(true, forKey: onboardingHideKey)
        }
        showOnboarding = false
    }

    func openOnboarding() {
        onboardingStep = 0
        onboardingDontShowAgain = false
        showOnboarding = true
    }

    func capture() {
        let durationInput = captureDuration
        runBackground(
            start: "Шаг 1/4: выполняю захват...",
            success: "Захват завершён"
        ) {
            let runtime = SentinelRuntime()
            let duration = try DurationParser.parse(durationInput)
            let result = try runtime.capture(duration: duration)
            DispatchQueue.main.async {
                self.ingestGeneratedReport(markdownPath: result.reportMarkdown.path)
            }
        }
    }

    func quickDiagnose() {
        showQuickDiagnoseProgress = true
        quickDiagnoseProgressText = "Собираю сетевую активность (20 секунд)..."
        let captureInput = "20s"
        let reportInput = "20m"
        runBackground(
            start: "Быстрая диагностика: захват + отчёт...",
            success: "Быстрая диагностика завершена",
            finalize: {
                self.showQuickDiagnoseProgress = false
            }
        ) {
            let runtime = SentinelRuntime()
            let capture = try DurationParser.parse(captureInput)
            let report = try DurationParser.parse(reportInput)
            _ = try runtime.capture(duration: capture)
            DispatchQueue.main.async {
                self.quickDiagnoseProgressText = "Строю отчёт и анализирую риск..."
            }
            let result = try runtime.report(last: report)
            let preview = Self.readPreview(file: result.reportMarkdown)
            let issueFound = Self.detectIssue(in: preview)
            let summary = Self.makeQuickDiagnoseSummary(preview: preview, issueFound: issueFound)
            DispatchQueue.main.async {
                self.ingestGeneratedReport(markdownPath: result.reportMarkdown.path)
                self.quickDiagnoseIssueFound = issueFound
                self.quickDiagnoseSummary = summary
                self.showQuickDiagnoseResult = true
            }
        }
    }

    func report() {
        let durationInput = reportDuration
        runBackground(
            start: "Шаг 2/4: строю отчёт...",
            success: "Отчёт готов"
        ) {
            let runtime = SentinelRuntime()
            let duration = try DurationParser.parse(durationInput)
            let result = try runtime.report(last: duration)
            DispatchQueue.main.async {
                self.ingestGeneratedReport(markdownPath: result.reportMarkdown.path)
            }
        }
    }

    func watch() {
        let durationInput = watchDuration
        let profile = selectedProfile
        let alertPath = storage.paths.alertLog.path
        runBackground(
            start: "Шаг 3/4: наблюдение запущено...",
            success: "Наблюдение завершено"
        ) {
            let runtime = SentinelRuntime()
            let duration = try DurationParser.parse(durationInput)
            try runtime.watch(config: WatchConfig(duration: duration, profile: profile))
            let alerts = Self.tailAlerts(alertLogPath: alertPath)
            DispatchQueue.main.async {
                self.alertsPreview = alerts
            }
        }
    }

    func explain() {
        let query = explainQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            statusLine = "Введите имя процесса или PID"
            pushToast(statusLine)
            return
        }
        let durationInput = explainDuration
        runBackground(
            start: "Шаг 4/4: собираю пояснение...",
            success: "Пояснение готово"
        ) {
            let runtime = SentinelRuntime()
            let duration = try DurationParser.parse(durationInput)
            let result = try runtime.explain(query: query, last: duration)
            DispatchQueue.main.async {
                let summary = Self.makeExplainSummary(title: result.title, body: result.body)
                let recommendation = Self.makeExplainRecommendation(body: result.body)
                let processInfo = Self.makeProcessInfo(query: query, title: result.title)
                self.explainBody = "# \(result.title)\n\n\(result.body)"
                self.explainSummary = summary
                self.explainRecommendation = recommendation
                self.explainProcessInfo = processInfo
                self.showExplainDetails = false
                self.showExplainModal = true
            }
        }
    }

    func exportCase() {
        let durationInput = reportDuration
        runBackground(
            start: "Экспорт кейса...",
            success: "Кейс экспортирован"
        ) {
            let runtime = SentinelRuntime()
            let duration = try DurationParser.parse(durationInput)
            let archive = try runtime.caseExport(last: duration)
            DispatchQueue.main.async {
                self.casePath = archive.path
                self.logGUI("case exported path=\(archive.path)")
            }
        }
    }

    func refreshAlerts() {
        alertsPreview = Self.tailAlerts(alertLogPath: storage.paths.alertLog.path)
        statusLine = "Список предупреждений обновлён"
        pushToast("Список предупреждений обновлён")
    }

    func openLatestReport() {
        if reportPath.isEmpty || !FileManager.default.fileExists(atPath: reportPath),
           let latest = Self.latestFile(in: storage.paths.reportDir, prefix: "report-", suffix: ".md") {
            reportPath = latest.path
            reportPreview = Self.readPreview(file: latest)
            updateRisk(from: reportPreview)
            logGUI("report path auto-recovered path=\(latest.path)")
        }
        guard !reportPath.isEmpty else {
            let msg = "Отчёт пока не создан"
            statusLine = msg
            pushToast(msg)
            return
        }
        openFile(path: reportPath)
    }

    func openLatestCase() {
        if casePath.isEmpty || !FileManager.default.fileExists(atPath: casePath),
           let latest = Self.latestFile(in: storage.paths.caseDir, prefix: "case-", suffix: ".tar.gz") {
            casePath = latest.path
            logGUI("case path auto-recovered path=\(latest.path)")
        }
        guard !casePath.isEmpty else {
            let msg = "Кейс пока не экспортирован"
            statusLine = msg
            pushToast(msg)
            return
        }
        openFile(path: casePath)
    }

    func requestAutoFix() {
        showAutoFixConfirm = true
    }

    func applySafeAutoFix() {
        let target = explainQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let blocked = ["riot", "league", "vanguard"]
        if blocked.contains(where: { target.contains($0) }) {
            let msg = "Автоисправление отключено для Riot/League/Vanguard."
            statusLine = msg
            pushToast(msg)
            return
        }

        do {
            let base = storage.loadRulesConfig() ?? WatchRulesConfig.defaults(profile: .gaming)
            var windows = base.suppressionWindows
            let processNeedle = target.isEmpty ? "podcast" : target
            let existing = windows.contains { ($0.processNameContains ?? []).contains(where: { $0.caseInsensitiveCompare(processNeedle) == .orderedSame }) }
            if !existing {
                let hour = Calendar.current.component(.hour, from: Date())
                let window = SuppressionWindow(
                    name: "AutoFix: suppress \(processNeedle)",
                    enabled: true,
                    weekdays: nil,
                    startHour: hour,
                    endHour: hour,
                    processNameContains: [processNeedle]
                )
                windows.append(window)
            }

            let newConfig = WatchRulesConfig(
                schemaVersion: base.schemaVersion,
                updatedAt: Date(),
                profile: .gaming,
                notificationsEnabled: base.notificationsEnabled,
                rules: base.rules,
                suppressionWindows: windows
            )
            try storage.saveRulesConfig(newConfig)
            selectedProfile = .gaming
            watchDuration = "2m"

            let stamp = ISO8601DateFormatter().string(from: Date())
            let line = "\(stamp) autofix applied target=\(processNeedle) profile=gaming action=add_suppression_window"
            let log = storage.paths.logDir.appendingPathComponent("autofix.log")
            try storage.appendTextLine(line, to: log)

            lastAutoFixSummary = "Добавлено безопасное правило подавления для «\(processNeedle)» на текущий час. Режим наблюдения переключен на игровой."
            statusLine = "Автоисправление применено (opt-in)"
            pushToast(statusLine)
        } catch {
            statusLine = "Ошибка автоисправления: \(error.localizedDescription)"
            pushToast(statusLine)
        }
    }

    func refreshSessionHistory() {
        let file = storage.paths.sessionJournalFile
        guard let data = try? Data(contentsOf: file),
              let text = String(data: data, encoding: .utf8)
        else {
            sessionHistory = []
            return
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var map: [String: (start: Date, end: Date?, kind: SessionKind, status: String, sampleCount: Int)] = [:]

        for line in text.split(separator: "\n") {
            guard let event = try? decoder.decode(SessionJournalEvent.self, from: Data(line.utf8)) else { continue }
            var row = map[event.sessionID] ?? (start: event.timestamp, end: nil, kind: event.kind, status: "В процессе", sampleCount: 0)
            row.start = min(row.start, event.timestamp)
            if let c = event.sampleCount {
                row.sampleCount = max(row.sampleCount, c)
            }
            if event.action == .end || event.action == .recoveredIncomplete {
                row.end = event.timestamp
                row.status = event.note ?? "Завершено"
            }
            map[event.sessionID] = row
        }

        sessionHistory = map.map { key, value in
            SessionHistoryItem(
                id: key,
                startedAt: value.start,
                finishedAt: value.end,
                kind: value.kind.rawValue,
                status: value.status,
                sampleCount: value.sampleCount
            )
        }
        .sorted { $0.startedAt > $1.startedAt }
        .prefix(10)
        .map { $0 }
    }

    func refreshPermissions() {
        var checks: [PermissionCheckItem] = []
        let fm = FileManager.default

        func addReadableDirCheck(title: String, path: String) {
            let readable = fm.isReadableFile(atPath: path)
            checks.append(
                PermissionCheckItem(
                    title: title,
                    status: readable ? "OK" : "Нужно проверить",
                    hint: readable ? "Доступ к каталогу есть." : "Нет доступа к чтению каталога."
                )
            )
        }

        addReadableDirCheck(title: "Доступ к ~/Library/LaunchAgents", path: NSHomeDirectory() + "/Library/LaunchAgents")
        addReadableDirCheck(title: "Доступ к /Library/LaunchAgents", path: "/Library/LaunchAgents")
        addReadableDirCheck(title: "Доступ к /Library/LaunchDaemons", path: "/Library/LaunchDaemons")

        let nettopOK = (try? Shell.run("/usr/sbin/nettop", args: ["-h"], timeout: 3).status) == 0
        checks.append(
            PermissionCheckItem(
                title: "Команда nettop",
                status: nettopOK ? "OK" : "Нужно проверить",
                hint: nettopOK ? "Утилита доступна." : "Не удалось вызвать nettop, проверьте окружение/права."
            )
        )

        do {
            let file = storage.paths.logDir.appendingPathComponent("permissions-check.log")
            try storage.appendTextLine("\(Date()) write check", to: file)
            checks.append(
                PermissionCheckItem(
                    title: "Запись логов NetworkSentinel",
                    status: "OK",
                    hint: "Логи записываются корректно."
                )
            )
        } catch {
            checks.append(
                PermissionCheckItem(
                    title: "Запись логов NetworkSentinel",
                    status: "Нужно проверить",
                    hint: "Не удалось записать лог: \(error.localizedDescription)"
                )
            )
        }

        permissionChecks = checks
    }

    private func runBackground(start: String, success: String, finalize: (() -> Void)? = nil, operation: @escaping () throws -> Void) {
        guard !isBusy else { return }
        let startedAt = Date()
        let hooks = BackgroundHooks(operation: operation, finalize: finalize)
        isBusy = true
        statusLine = start
        activeTaskLine = start
        activeTaskSeconds = 0
        pushToast(start)
        logGUI("task start '\(start)'")
        startActivityTimer()

        let worker = Thread {
            do {
                try hooks.operation()
                DispatchQueue.main.async {
                    self.statusLine = success
                    self.isBusy = false
                    self.stopActivityTimer()
                    self.activeTaskLine = ""
                    self.activeTaskSeconds = 0
                    self.pushToast(success)
                    self.refreshSessionHistory()
                    let took = Date().timeIntervalSince(startedAt)
                    self.logGUI(String(format: "task success '%@' in %.2fs", success, took))
                    hooks.finalize?()
                }
            } catch {
                DispatchQueue.main.async {
                    self.statusLine = "Ошибка: \(error.localizedDescription)"
                    self.isBusy = false
                    self.stopActivityTimer()
                    self.activeTaskLine = ""
                    self.activeTaskSeconds = 0
                    self.pushToast(self.statusLine)
                    self.refreshSessionHistory()
                    let took = Date().timeIntervalSince(startedAt)
                    self.logGUI(String(format: "task failed '%@' in %.2fs error=%@", start, took, error.localizedDescription))
                    hooks.finalize?()
                }
            }
        }
        worker.name = "NetworkSentinelGUI.background"
        worker.start()
    }

    private func startActivityTimer() {
        stopActivityTimer()
        activityTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isBusy else { return }
                self.activeTaskSeconds += 1
            }
        }
    }

    private func stopActivityTimer() {
        activityTimer?.invalidate()
        activityTimer = nil
    }

    private func pushToast(_ message: String) {
        toastMessage = message
        withAnimation(.easeInOut(duration: 0.2)) {
            showToast = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.3) {
            withAnimation(.easeInOut(duration: 0.2)) {
                self.showToast = false
            }
        }
    }

    nonisolated private static func makeExplainSummary(title: String, body: String) -> String {
        if body.lowercased().contains("no process matched query") {
            return "За выбранный период этот процесс не найден. Возможно, он не использовал сеть в это время."
        }
        let compact = body
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if compact.isEmpty { return "По запросу «\(title)» данных пока недостаточно." }
        return String(compact.prefix(180))
    }

    nonisolated private static func makeExplainRecommendation(body: String) -> String {
        let lower = body.lowercased()
        if lower.contains("sustained upload") || lower.contains("high upload") || lower.contains("upload") {
            return "Если это не игровой клиент и не ваш стрим/загрузка, временно закройте процесс и проверьте его автозапуск."
        }
        if lower.contains("rare endpoint") || lower.contains("endpoint") {
            return "Проверьте, знакомы ли вам адреса назначения. Неизвестные адреса лучше перепроверить через отчёт и подпись приложения."
        }
        if lower.contains("new process") || lower.contains("unknown") {
            return "Новый неизвестный процесс стоит проверить: источник установки, подпись и наличие в автозапуске."
        }
        return "Если процесс вам знаком и связан с игрой/системой, оставьте его. Если нет, проверьте подпись, автозапуск и сетевую активность в отчёте."
    }

    nonisolated private static func makeProcessInfo(query: String, title: String) -> String {
        let key = "\(query) \(title)".lowercased()
        if let advice = knownAdvice(for: key) {
            return "Что это: \(advice.whatIsIt)\nНормально, когда: \(advice.normalWhen)\nПроверить, если: \(advice.checkWhen)"
        }
        return "Типовой справки для этого процесса пока нет. Проверьте подпись, источник установки и автозапуск."
    }

    nonisolated private static func knownAdvice(for text: String) -> ProcessAdvice? {
        let db: [(match: String, advice: ProcessAdvice)] = [
            ("nsurlsessiond", ProcessAdvice(
                name: "nsurlsessiond",
                whatIsIt: "Системный сервис фоновых загрузок/синхронизаций macOS.",
                normalWhen: "идут обновления App Store, iCloud синхронизация, подкасты/медиа-загрузки.",
                checkWhen: "аплоад/трафик высокий во время игры без активных загрузок."
            )),
            ("cloudd", ProcessAdvice(
                name: "cloudd",
                whatIsIt: "Процесс iCloud для синхронизации данных приложений.",
                normalWhen: "после логина, изменения файлов, фото/документов.",
                checkWhen: "долго держит сеть и нагружает аплоад вне ваших действий."
            )),
            ("podcast", ProcessAdvice(
                name: "podcastsd",
                whatIsIt: "Фоновая активность приложения Подкасты.",
                normalWhen: "автозагрузка выпусков и синхронизация прогресса.",
                checkWhen: "вы не пользуетесь подкастами, но трафик регулярно высокий."
            )),
            ("chrome", ProcessAdvice(
                name: "Chrome",
                whatIsIt: "Браузер с фоновой сетевой активностью вкладок/расширений.",
                normalWhen: "вкладки с видео, облачные сервисы, синхронизация аккаунта.",
                checkWhen: "неиспользуемые вкладки/расширения стабильно грузят сеть."
            )),
            ("safari", ProcessAdvice(
                name: "Safari",
                whatIsIt: "Системный браузер, может держать фоновые сетевые соединения.",
                normalWhen: "открыты сайты с медиа, веб-уведомления, iCloud Tabs.",
                checkWhen: "браузер закрыт, но активность остаётся высокой."
            )),
            ("discord", ProcessAdvice(
                name: "Discord",
                whatIsIt: "Коммуникационный клиент (голос, чат, медиа).",
                normalWhen: "активный голосовой канал/стрим.",
                checkWhen: "нет звонка/стрима, но наблюдается высокий аплоад."
            ))
        ]
        return db.first(where: { text.contains($0.match) })?.advice
    }

    nonisolated private static func detectIssue(in preview: String) -> Bool {
        let lower = preview.lowercased()
        let signals = ["high", "sustained upload", "critical", "rare endpoint", "unknown", "risk", "alert", "anomaly"]
        return signals.contains { lower.contains($0) }
    }

    nonisolated private static func makeQuickDiagnoseSummary(preview: String, issueFound: Bool) -> String {
        let compact = preview
            .split(separator: "\n")
            .map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty && !$0.hasPrefix("#") }
            .prefix(6)
            .joined(separator: "\n")
        if compact.isEmpty {
            return issueFound ? "В отчёте есть потенциальные сигналы риска, но данных мало." : "Критичных сигналов не найдено. Можно продолжать наблюдение в фоне."
        }
        return compact
    }

    private func updateRisk(from preview: String) {
        let score = Self.extractRiskScore(from: preview)
        if let score {
            switch score {
            case ..<25:
                riskLevel = "Низкий"
                riskHint = "Сейчас сеть выглядит стабильно. Можно продолжать игру."
            case ..<50:
                riskLevel = "Средний"
                riskHint = "Есть умеренная фоновая активность. Рекомендуется понаблюдать."
            case ..<75:
                riskLevel = "Высокий"
                riskHint = "Есть заметная нетипичная активность. Проверьте процессы с самой большой отправкой данных."
            default:
                riskLevel = "Критичный"
                riskHint = "Высокая вероятность влияния на пинг. Нужна проверка процессов и адресов, куда идёт трафик."
            }
            return
        }

        let lower = preview.lowercased()
        if lower.contains("critical") || lower.contains("sustained upload") {
            riskLevel = "Критичный"
            riskHint = "Обнаружены сильные сигналы риска в трафике."
        } else if lower.contains("high") || lower.contains("rare endpoint") {
            riskLevel = "Высокий"
            riskHint = "Есть подозрительные признаки, рекомендуется проверка процессов."
        } else if lower.contains("warn") || lower.contains("alert") {
            riskLevel = "Средний"
            riskHint = "Есть отдельные сигналы. Следите за сетью в режиме наблюдения."
        } else {
            riskLevel = "Низкий"
            riskHint = "Явных признаков риска не найдено."
        }
    }

    nonisolated private static func extractRiskScore(from preview: String) -> Double? {
        let pattern = #"(?i)risk[^0-9]{0,20}([0-9]+(?:\.[0-9]+)?)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(preview.startIndex..<preview.endIndex, in: preview)
        guard let match = regex.firstMatch(in: preview, options: [], range: range),
              match.numberOfRanges > 1,
              let scoreRange = Range(match.range(at: 1), in: preview)
        else { return nil }
        return Double(preview[scoreRange])
    }

    func reportSummaryText() -> String {
        let text = reportPreview.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "После диагностики здесь появится короткая сводка." }
        let lines = text.split(separator: "\n").map(String.init)
        let filtered = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty && !$0.hasPrefix("#") }
        return filtered.prefix(8).joined(separator: "\n")
    }

    func reportSummaryForPeople() -> [String] {
        guard !reportPreview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return [
                "Отчёт пока не создан.",
                "Нажмите «Быстрая диагностика» и подождите завершения."
            ]
        }
        return [
            "Состояние: \(riskLevel).",
            riskHint,
            "Откройте полный отчёт, если хотите увидеть детали по процессам."
        ]
    }

    func alertsSummaryText() -> String {
        let text = alertsPreview.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "Предупреждений пока нет. Это нормально, если сеть стабильна." }
        let lines = text.split(separator: "\n")
        let count = lines.count
        if let last = lines.last {
            return "Всего предупреждений: \(count)\nПоследнее: \(last)"
        }
        return "Всего предупреждений: \(count)"
    }

    func alertsSummaryForPeople() -> [String] {
        let text = alertsPreview.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            return [
                "Сейчас всё спокойно: предупреждений нет.",
                "Это нормальная ситуация при стабильной сети."
            ]
        }
        let count = text.split(separator: "\n").count
        return [
            "Есть предупреждения: \(count).",
            "Проверьте, не идёт ли фоновая загрузка/синхронизация во время игры.",
            "Если лаги повторяются, запустите быструю диагностику ещё раз."
        ]
    }

    nonisolated private static func readPreview(file: URL) -> String {
        guard let data = try? Data(contentsOf: file),
              let text = String(data: data, encoding: .utf8)
        else { return "Нет данных" }
        return text.split(separator: "\n").prefix(90).joined(separator: "\n")
    }

    nonisolated private static func tailAlerts(alertLogPath path: String) -> String {
        guard let data = FileManager.default.contents(atPath: path),
              let text = String(data: data, encoding: .utf8)
        else { return "Предупреждений пока нет" }
        return text.split(separator: "\n").suffix(35).joined(separator: "\n")
    }

    private func openFile(path: String) {
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: url.path) else {
            let msg = "Файл не найден: \(url.lastPathComponent)"
            statusLine = msg
            pushToast(msg)
            logGUI("open file failed missing path=\(url.path)")
            return
        }
        let opened = NSWorkspace.shared.open(url)
        logGUI("open file path=\(url.path) opened=\(opened)")
        if !opened {
            let msg = "Не удалось открыть файл"
            statusLine = msg
            pushToast(msg)
        }
    }

    private func hydrateLatestArtifacts() {
        if let latestReport = Self.latestFile(in: storage.paths.reportDir, prefix: "report-", suffix: ".md") {
            reportPath = latestReport.path
            reportPreview = Self.readPreview(file: latestReport)
            updateRisk(from: reportPreview)
        }
        if let latestCase = Self.latestFile(in: storage.paths.caseDir, prefix: "case-", suffix: ".tar.gz") {
            casePath = latestCase.path
        }
        alertsPreview = Self.tailAlerts(alertLogPath: storage.paths.alertLog.path)
    }

    private func ingestGeneratedReport(markdownPath: String) {
        let url = URL(fileURLWithPath: markdownPath)
        reportPath = url.path
        reportPreview = Self.readPreview(file: url)
        updateRisk(from: reportPreview)
        logGUI("report ingested path=\(url.path)")
    }

    nonisolated private static func latestFile(in dir: URL, prefix: String, suffix: String) -> URL? {
        guard let list = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) else {
            return nil
        }
        let filtered = list.filter { $0.lastPathComponent.hasPrefix(prefix) && $0.lastPathComponent.hasSuffix(suffix) }
        let sorted = filtered.sorted { lhs, rhs in
            let l = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let r = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return l > r
        }
        return sorted.first
    }

    private func logGUI(_ line: String) {
        let ts = ISO8601DateFormatter().string(from: Date())
        try? FileManager.default.createDirectory(at: storage.paths.logDir, withIntermediateDirectories: true)
        let file = storage.paths.logDir.appendingPathComponent("gui.log")
        try? storage.appendTextLine("\(ts) \(line)", to: file)
    }
}

struct SentinelDashboardView: View {
    @ObservedObject var vm: DashboardViewModel

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.02, green: 0.12, blue: 0.17), Color(red: 0.02, green: 0.25, blue: 0.23)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            GeometryReader { geo in
                let compact = geo.size.width < 1400
                let stacked = geo.size.width < 1180

                VStack(spacing: 14) {
                    header(compact: compact)
                    activityStrip

                    if stacked {
                        VStack(spacing: 14) {
                            scenarioColumn(compact: true)
                            outputColumn
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    } else {
                        HStack(spacing: 14) {
                            scenarioColumn(compact: false)
                                .frame(maxWidth: min(560, geo.size.width * 0.44), alignment: .topLeading)
                            outputColumn
                                .frame(maxWidth: .infinity, alignment: .topLeading)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.horizontal, 18)
                .padding(.bottom, 18)
                .padding(.top, compact ? 28 : 36)
            }

            if vm.showOnboarding {
                OnboardingOverlay(vm: vm)
                    .transition(.opacity)
                    .zIndex(10)
            }

            if vm.showQuickDiagnoseResult {
                QuickDiagnoseResultOverlay(vm: vm)
                    .transition(.opacity)
                    .zIndex(11)
            }

            if vm.showPermissionGuide {
                PermissionGuideOverlay(vm: vm)
                    .transition(.opacity)
                    .zIndex(12)
            }

            if vm.showExplainModal {
                ExplainProcessOverlay(vm: vm)
                    .transition(.opacity)
                    .zIndex(12)
            }

            if vm.showQuickDiagnoseProgress {
                QuickDiagnoseProgressOverlay(vm: vm)
                    .transition(.opacity)
                    .zIndex(13)
            }

            if vm.showToast {
                ToastBanner(text: vm.toastMessage)
                    .padding(.top, 18)
                    .padding(.trailing, 18)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(20)
            }
        }
        .alert("Применить безопасное автоисправление?", isPresented: $vm.showAutoFixConfirm) {
            Button("Отмена", role: .cancel) {}
            Button("Применить") { vm.applySafeAutoFix() }
        } message: {
            Text("Будет добавлено только безопасное правило подавления шума и включен игровой профиль. Процессы Riot/League/Vanguard не затрагиваются.")
        }
    }

    private func header(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 10 : 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Network Sentinel")
                        .font(.system(size: compact ? 28 : 34, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                    Text("Понятный мониторинг сети для игры и расследования")
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.78))
                }
                Spacer()
                if !compact {
                    controlsRow
                } else {
                    Text(vm.statusLine)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.white.opacity(0.18), in: Capsule())
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
            }

            if compact {
                ScrollView(.horizontal, showsIndicators: false) {
                    controlsRow
                }
            }
        }
    }

    private var controlsRow: some View {
        HStack(spacing: 10) {
            Button("Справка") { vm.openOnboarding() }
                .buttonStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.white.opacity(0.2), in: Capsule())
                .foregroundStyle(.white)
            Picker("Режим", selection: Binding(get: { vm.uiMode }, set: { vm.setUIMode($0) })) {
                ForEach(InterfaceMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 190)
            Toggle("Автостарт", isOn: Binding(get: { vm.launchAtLogin }, set: { vm.setLaunchAtLogin($0) }))
                .toggleStyle(.switch)
                .foregroundStyle(.white)
            Text(vm.statusLine)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.white.opacity(0.18), in: Capsule())
                .foregroundStyle(.white)
                .lineLimit(1)
        }
    }

    private var activityStrip: some View {
        HStack(spacing: 8) {
            if vm.isBusy {
                ProgressView()
                    .controlSize(.small)
                    .tint(.white)
                Text("Сейчас выполняется: \(vm.activeTaskLine) • \(vm.activeTaskSeconds)с")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
            } else {
                Text("Состояние: ожидание команд")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.84))
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func scenarioColumn(compact: Bool) -> some View {
        ScrollView {
            VStack(spacing: 12) {
                QuickStartCard(vm: vm)

                if vm.uiMode == .novice {
                    NoviceWorkflowCard(vm: vm)
                } else {
                    StepCard(
                        number: "1",
                        title: "Сделать захват",
                        subtitle: "Собрать сетевую активность за короткий период",
                        tip: "Обычно достаточно 20-60 секунд в момент лагов.") {
                            HStack {
                                LabeledInput(label: "Длительность", text: $vm.captureDuration)
                                actionButton("Запустить захват", action: vm.capture)
                            }
                        }

                    StepCard(
                        number: "2",
                        title: "Построить отчёт",
                        subtitle: "Посмотреть, кто грузит сеть и почему",
                        tip: "Интервал — за какой период брать события (например 20m).") {
                            HStack {
                                LabeledInput(label: "Отчёт за", text: $vm.reportDuration)
                                actionButton("Построить отчёт", action: vm.report)
                            }
                            HStack {
                                actionButton("Экспорт кейса (.tar.gz)", action: vm.exportCase)
                                if !vm.casePath.isEmpty {
                                    Text(vm.casePath)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.white.opacity(0.82))
                                        .lineLimit(2)
                                }
                            }
                        }

                    StepCard(
                        number: "3",
                        title: "Наблюдение и предупреждения",
                        subtitle: "Запустить наблюдение в фоне на нужном профиле",
                        tip: "Игровой профиль — мягче, режим расследования — чувствительнее.") {
                            HStack {
                                LabeledInput(label: "Длительность", text: $vm.watchDuration)
                                Picker("Профиль", selection: $vm.selectedProfile) {
                                    Text("Игровой").tag(WatchProfile.gaming)
                                    Text("Сбалансированный").tag(WatchProfile.balanced)
                                    Text("Расследование").tag(WatchProfile.investigation)
                                }
                                .labelsHidden()
                                .frame(width: 180)
                                actionButton("Старт наблюдения", action: vm.watch)
                            }
                            actionButton("Обновить предупреждения", action: vm.refreshAlerts)
                        }

                    StepCard(
                        number: "4",
                        title: "Понять конкретный процесс",
                        subtitle: "Почему этот процесс может быть подозрительным",
                        tip: "Можно PID (5060) или часть имени (nsurlsessiond).") {
                            HStack {
                                LabeledInput(label: "Процесс", text: $vm.explainQuery)
                                LabeledInput(label: "Интервал", text: $vm.explainDuration)
                                actionButton("Пояснить процесс", action: vm.explain)
                            }
                        }
                }

                GlassCard(title: "Что делать при лагах") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("1. Нажмите «Быстрая диагностика».")
                        Text("2. Проверьте в отчёте: кто больше всего отправляет данных и есть ли редкие адреса.")
                        Text("3. Если есть подозрительный процесс, используйте «Пояснить процесс».")
                        Text("4. Для длинной игровой сессии включите «Наблюдение и предупреждения» с игровым профилем.")
                    }
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.92))
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var outputColumn: some View {
        ScrollView {
            VStack(spacing: 12) {
            GlassCard(title: "Уровень риска") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(vm.riskLevel)
                            .font(.system(size: 22, weight: .black, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(riskColor(for: vm.riskLevel), in: Capsule())
                        Text(vm.riskHint)
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.93))
                        Spacer()
                    }
                    HStack(spacing: 8) {
                        Button("Исправить автоматически (opt-in)") { vm.requestAutoFix() }
                            .buttonStyle(.plain)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(.white.opacity(0.18), in: Capsule())
                            .foregroundStyle(.white)
                        Text(vm.lastAutoFixSummary)
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(0.9))
                            .lineLimit(3)
                    }
                }
            }

            GlassCard(title: "Кратко по отчёту") {
                Group {
                    if vm.uiMode == .novice {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(vm.reportSummaryForPeople(), id: \.self) { line in
                                HStack(alignment: .top, spacing: 8) {
                                    Text("•")
                                    Text(line)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .font(.system(size: 12, weight: .medium, design: .rounded))
                                .foregroundStyle(.white.opacity(0.93))
                            }
                            HStack(spacing: 8) {
                                Button("Открыть полный отчёт") { vm.openLatestReport() }
                                    .buttonStyle(.plain)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(.white.opacity(0.18), in: Capsule())
                                    .foregroundStyle(.white)
                                Button("Экспорт кейса") { vm.exportCase() }
                                    .buttonStyle(.plain)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(.white.opacity(0.18), in: Capsule())
                                    .foregroundStyle(.white)
                            }
                        }
                    } else {
                        ScrollView {
                            Text(vm.reportPreview.isEmpty ? "Пока нет отчёта" : vm.reportPreview)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.93))
                                .textSelection(.enabled)
                        }
                    }
                }
                .frame(maxHeight: 260)
            }

            GlassCard(title: "Список предупреждений") {
                Group {
                    if vm.uiMode == .novice {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(vm.alertsSummaryForPeople(), id: \.self) { line in
                                HStack(alignment: .top, spacing: 8) {
                                    Text("•")
                                    Text(line)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .font(.system(size: 12, weight: .medium, design: .rounded))
                                .foregroundStyle(.white.opacity(0.93))
                            }
                            HStack(spacing: 8) {
                                Button("Обновить предупреждения") { vm.refreshAlerts() }
                                    .buttonStyle(.plain)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(.white.opacity(0.18), in: Capsule())
                                    .foregroundStyle(.white)
                                Button("Запустить наблюдение") {
                                    vm.selectedProfile = .gaming
                                    vm.watchDuration = "2m"
                                    vm.watch()
                                }
                                .buttonStyle(.plain)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(.white.opacity(0.18), in: Capsule())
                                .foregroundStyle(.white)
                            }
                        }
                    } else {
                        ScrollView {
                            Text(vm.alertsPreview.isEmpty ? "Предупреждений пока нет" : vm.alertsPreview)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.93))
                                .textSelection(.enabled)
                        }
                    }
                }
            }

            if vm.uiMode == .expert {
            GlassCard(title: "Последние проверки") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Button("Обновить историю") { vm.refreshSessionHistory() }
                            .buttonStyle(.plain)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(.white.opacity(0.18), in: Capsule())
                            .foregroundStyle(.white)
                        if !vm.reportPath.isEmpty {
                            Button("Открыть последний отчёт") { vm.openLatestReport() }
                                .buttonStyle(.plain)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(.white.opacity(0.18), in: Capsule())
                                .foregroundStyle(.white)
                        }
                        if !vm.casePath.isEmpty {
                            Button("Открыть последний кейс") { vm.openLatestCase() }
                                .buttonStyle(.plain)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(.white.opacity(0.18), in: Capsule())
                                .foregroundStyle(.white)
                        }
                        Spacer()
                    }
                    if vm.sessionHistory.isEmpty {
                        Text("История пока пуста.")
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(0.9))
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(vm.sessionHistory) { item in
                                    Text("\(iso(item.startedAt)) • \(item.kind) • \(item.status) • samples: \(item.sampleCount)")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.white.opacity(0.92))
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 120)
                    }
                }
            }

            GlassCard(title: "Права и доступы") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Button("Проверить снова") { vm.refreshPermissions() }
                            .buttonStyle(.plain)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(.white.opacity(0.18), in: Capsule())
                            .foregroundStyle(.white)
                        Button("Как выдать доступ") { vm.showPermissionGuide = true }
                            .buttonStyle(.plain)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(.white.opacity(0.18), in: Capsule())
                            .foregroundStyle(.white)
                        Spacer()
                    }
                    ForEach(vm.permissionChecks) { check in
                        HStack(alignment: .top, spacing: 8) {
                            Circle()
                                .fill(check.status == "OK" ? Color.green : Color.yellow)
                                .frame(width: 9, height: 9)
                                .padding(.top, 4)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(check.title)
                                    .font(.system(size: 12, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                                Text("\(check.status): \(check.hint)")
                                    .font(.system(size: 11, weight: .medium, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.9))
                            }
                        }
                    }
                }
            }
            }
        }
        }
    }

    private func riskColor(for level: String) -> Color {
        switch level {
        case "Низкий": return Color.green.opacity(0.7)
        case "Средний": return Color.orange.opacity(0.75)
        case "Высокий": return Color.red.opacity(0.75)
        case "Критичный": return Color.red.opacity(0.95)
        default: return Color.gray.opacity(0.6)
        }
    }

    private func actionButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.white.opacity(vm.isBusy ? 0.2 : 0.30), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .foregroundStyle(.white)
            .opacity(vm.isBusy ? 0.88 : 1)
            .disabled(vm.isBusy)
    }

    private func iso(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        return f.string(from: date)
    }

}

struct MenuBarContent: View {
    @ObservedObject var vm: DashboardViewModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Network Sentinel")
                .font(.headline)
            Text(vm.statusLine)
                .font(.caption)
                .foregroundStyle(.secondary)

            Divider()

            Button("Открыть основное окно") { openWindow(id: "dashboard") }
            Button("Быстрая диагностика") { vm.quickDiagnose() }
            Button("Быстрый отчёт (20m)") {
                vm.reportDuration = "20m"
                vm.report()
            }
            Button("Быстрый захват (20s)") {
                vm.captureDuration = "20s"
                vm.capture()
            }
            Button("Обновить предупреждения") { vm.refreshAlerts() }

            Divider()
            Toggle("Автостарт", isOn: Binding(get: { vm.launchAtLogin }, set: { vm.setLaunchAtLogin($0) }))

            Divider()
            Button("Справка") { vm.openOnboarding() }
            Button("Выход") { NSApplication.shared.terminate(nil) }
        }
        .padding(10)
        .frame(width: 290)
    }
}

struct OnboardingOverlay: View {
    @ObservedObject var vm: DashboardViewModel

    var body: some View {
        ZStack {
            Color.black.opacity(0.55)
                .ignoresSafeArea()

            let page = OnboardingContent.pages[vm.onboardingStep]
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Первый запуск")
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.75))
                        Text(page.title)
                            .font(.system(size: 30, weight: .black, design: .rounded))
                            .foregroundStyle(.white)
                    }
                    Spacer()
                    Button("Закрыть") { vm.closeOnboarding() }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.white.opacity(0.16), in: Capsule())
                        .foregroundStyle(.white)
                }

                Text(page.body)
                    .font(.system(size: 15, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.95))
                    .lineSpacing(4)

                if !page.points.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(page.points, id: \.self) { point in
                            HStack(alignment: .top, spacing: 8) {
                                Text("•")
                                Text(point)
                            }
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.9))
                        }
                    }
                    .padding(12)
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                Divider().overlay(.white.opacity(0.2))

                HStack {
                    Text("Шаг \(vm.onboardingStep + 1) из \(OnboardingContent.pages.count)")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.8))
                    Spacer()
                    Toggle("Больше не показывать", isOn: $vm.onboardingDontShowAgain)
                        .toggleStyle(.checkbox)
                        .foregroundStyle(.white)
                }

                HStack {
                    Button("Назад") { vm.onboardingBack() }
                        .disabled(vm.onboardingStep == 0)
                    Spacer()
                    if vm.onboardingStep < OnboardingContent.pages.count - 1 {
                        Button("Дальше") { vm.onboardingNext() }
                    } else {
                        Button("Понятно, начать работу") { vm.closeOnboarding() }
                    }
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(24)
            .frame(maxWidth: 760)
            .background(Color(red: 0.07, green: 0.16, blue: 0.20).opacity(0.96), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(.white.opacity(0.32), lineWidth: 1)
            )
            .padding(30)
        }
    }
}

enum OnboardingContent {
    static let pages: [OnboardingPage] = [
        OnboardingPage(
            title: "Добро пожаловать в Network Sentinel",
            body: "Это понятный помощник для контроля сети на Mac. Он показывает, какие приложения используют интернет, и помогает найти причину лагов в игре.",
            points: [
                "Подходит для игровых сессий, когда важен стабильный пинг.",
                "Не отключает защиту macOS и не использует private API.",
                "Опасные действия по умолчанию не выполняются."
            ]
        ),
        OnboardingPage(
            title: "Что делает приложение",
            body: "Программа собирает сетевую активность по процессам, строит отчёты и предупреждает о подозрительном трафике.",
            points: [
                "Показывает: кто, куда, сколько и когда передавал данных.",
                "Помогает быстро найти «прожорливые» фоновые процессы.",
                "Даёт базовую форензику для разбора инцидентов."
            ]
        ),
        OnboardingPage(
            title: "Как пользоваться: 3 простых шага",
            body: "Если вы впервые здесь, начните с кнопки «Быстрая диагностика». Это самый простой и безопасный путь.",
            points: [
                "1) Нажмите «Быстрая диагностика» и дождитесь отчёта.",
                "2) Проверьте, кто больше всего отправляет данных и есть ли редкие адреса.",
                "3) Для длинной игровой сессии включите «Наблюдение и предупреждения» (игровой профиль)."
            ]
        ),
        OnboardingPage(
            title: "Что важно по безопасности",
            body: "Приложение создано для наблюдения и анализа. Оно не должно ломать систему и не трогает Riot/League/Vanguard по умолчанию.",
            points: [
                "Автостарт можно включить или выключить в шапке окна.",
                "Для некоторых системных данных macOS может запросить дополнительные права.",
                "При необходимости соберите архив через «Экспорт кейса»."
            ]
        )
    ]
}

struct OnboardingPage {
    let title: String
    let body: String
    let points: [String]
}

struct QuickStartCard: View {
    @ObservedObject var vm: DashboardViewModel

    var body: some View {
        GlassCard(title: "Быстрый старт для новичка") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Если не знаете, с чего начать, используйте готовый сценарий ниже.")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.9))

                HStack(spacing: 8) {
                    quickButton("Быстрая диагностика", action: vm.quickDiagnose)
                    quickButton("Старт наблюдения (игровой)") {
                        vm.selectedProfile = .gaming
                        vm.watchDuration = "2m"
                        vm.watch()
                    }
                    quickButton("Открыть справку") { vm.openOnboarding() }
                }
            }
        }
    }

    private func quickButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(.white.opacity(vm.isBusy ? 0.2 : 0.28), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .foregroundStyle(.white)
            .disabled(vm.isBusy)
    }
}

struct NoviceWorkflowCard: View {
    @ObservedObject var vm: DashboardViewModel

    var body: some View {
        GlassCard(title: "Простые действия") {
            VStack(alignment: .leading, spacing: 10) {
                Text("В режиме «Новичок» используются безопасные параметры по умолчанию.")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.9))

                Button("Проверить сеть (20с + отчёт 20м)") {
                    vm.quickDiagnose()
                }
                .buttonStyle(.borderedProminent)

                Button("Включить наблюдение (игровой, 2м)") {
                    vm.selectedProfile = .gaming
                    vm.watchDuration = "2m"
                    vm.watch()
                }
                .buttonStyle(.borderedProminent)

                HStack {
                    TextField("Введите имя процесса (например: nsurlsessiond)", text: $vm.explainQuery)
                        .textFieldStyle(.roundedBorder)
                    Button("Пояснить") {
                        vm.explainDuration = "20m"
                        vm.explain()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
    }
}

struct StepCard<Content: View>: View {
    let number: String
    let title: String
    let subtitle: String
    let tip: String
    @State private var showTip = false
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(number)
                    .font(.system(size: 14, weight: .black, design: .rounded))
                    .frame(width: 26, height: 26)
                    .background(.white.opacity(0.26), in: Circle())
                    .foregroundStyle(.white)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text(subtitle)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.8))
                }
                Spacer()
                Button(action: { withAnimation(.easeInOut(duration: 0.2)) { showTip.toggle() } }) {
                    Text("?")
                        .font(.system(size: 12, weight: .black, design: .rounded))
                        .frame(width: 20, height: 20)
                        .background(.white.opacity(0.25), in: Circle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
            }

            if showTip {
                Text(tip)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.88))
                    .padding(8)
                    .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            content
        }
        .padding(14)
        .background(.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(.white.opacity(0.22), lineWidth: 1)
        )
    }
}

struct GlassCard<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
            content
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(.white.opacity(0.16), lineWidth: 1)
        )
    }
}

struct ToastBanner: View {
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "bolt.fill")
                .foregroundStyle(.white)
            Text(text)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(2)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(red: 0.11, green: 0.26, blue: 0.20).opacity(0.95), in: Capsule())
        .overlay(
            Capsule()
                .stroke(.white.opacity(0.25), lineWidth: 1)
        )
    }
}

struct QuickDiagnoseResultOverlay: View {
    @ObservedObject var vm: DashboardViewModel

    var body: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 12) {
                Text(vm.quickDiagnoseIssueFound ? "Диагностика: проблема найдена" : "Диагностика: явных проблем не найдено")
                    .font(.system(size: 24, weight: .black, design: .rounded))
                    .foregroundStyle(.white)

                Text(vm.quickDiagnoseIssueFound
                     ? "Обнаружены признаки нетипичной сетевой активности. Рекомендуется проверить детали."
                     : "Сеть выглядит стабильно. Для уверенности можно включить наблюдение на время игры.")
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.92))

                Text(vm.quickDiagnoseSummary)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.92))
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                HStack(spacing: 8) {
                    Button("Открыть отчёт") {
                        vm.openLatestReport()
                        vm.showReportDetails = true
                        vm.showQuickDiagnoseResult = false
                    }
                    .buttonStyle(.borderedProminent)

                    Button("Запустить наблюдение") {
                        vm.selectedProfile = .gaming
                        vm.watchDuration = "2m"
                        vm.showQuickDiagnoseResult = false
                        vm.watch()
                    }
                    .buttonStyle(.borderedProminent)

                    Button("Экспорт кейса") {
                        vm.showQuickDiagnoseResult = false
                        vm.exportCase()
                    }
                    .buttonStyle(.borderedProminent)

                    Spacer()
                    Button("Закрыть") { vm.showQuickDiagnoseResult = false }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(.white.opacity(0.16), in: Capsule())
                        .foregroundStyle(.white)
                }
            }
            .padding(22)
            .frame(maxWidth: 820)
            .background(Color(red: 0.09, green: 0.17, blue: 0.2).opacity(0.97), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(.white.opacity(0.25), lineWidth: 1)
            )
            .padding(24)
        }
    }
}

struct ExplainProcessOverlay: View {
    @ObservedObject var vm: DashboardViewModel

    var body: some View {
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 12) {
                Text("Пояснение по процессу")
                    .font(.system(size: 24, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                Text(vm.explainSummary)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.95))
                Text("Что сделать:")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.92))
                Text(vm.explainRecommendation)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.9))
                Text(vm.explainProcessInfo)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(8)
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                HStack(spacing: 8) {
                    Button(vm.showExplainDetails ? "Скрыть техподробности" : "Показать техподробности") {
                        withAnimation(.easeInOut(duration: 0.2)) { vm.showExplainDetails.toggle() }
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.white.opacity(0.18), in: Capsule())
                    .foregroundStyle(.white)
                    Spacer()
                    Button("Закрыть") { vm.showExplainModal = false }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.white.opacity(0.18), in: Capsule())
                        .foregroundStyle(.white)
                }
                if vm.showExplainDetails {
                    ScrollView {
                        Text(vm.explainBody.isEmpty ? "Подробностей пока нет" : vm.explainBody)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.93))
                            .textSelection(.enabled)
                    }
                    .frame(maxHeight: 220)
                }
            }
            .padding(22)
            .frame(maxWidth: 820)
            .background(Color(red: 0.09, green: 0.17, blue: 0.2).opacity(0.97), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(.white.opacity(0.25), lineWidth: 1)
            )
            .padding(24)
        }
    }
}

struct PermissionGuideOverlay: View {
    @ObservedObject var vm: DashboardViewModel

    var body: some View {
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 12) {
                Text("Как выдать нужные доступы")
                    .font(.system(size: 24, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                Text("1. Откройте Системные настройки → Конфиденциальность и безопасность.\n2. При необходимости выдайте Full Disk Access для NetworkSentinel.\n3. Разрешите уведомления для предупреждений (опционально).\n4. Перезапустите приложение и нажмите «Проверить снова».")
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.95))
                Button("Понятно") { vm.showPermissionGuide = false }
                    .buttonStyle(.borderedProminent)
            }
            .padding(20)
            .frame(maxWidth: 700)
            .background(Color(red: 0.09, green: 0.17, blue: 0.2).opacity(0.97), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(.white.opacity(0.25), lineWidth: 1)
            )
            .padding(24)
        }
    }
}

struct QuickDiagnoseProgressOverlay: View {
    @ObservedObject var vm: DashboardViewModel

    var body: some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.regular)
                        .tint(.white)
                    Text("Быстрая диагностика")
                        .font(.system(size: 18, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                }
                Text(vm.quickDiagnoseProgressText)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.95))
                Text("Пожалуйста, подождите. Окно закроется автоматически.")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.82))
            }
            .padding(18)
            .frame(maxWidth: 420)
            .background(Color(red: 0.09, green: 0.17, blue: 0.2).opacity(0.98), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(.white.opacity(0.25), lineWidth: 1)
            )
            .padding(24)
        }
    }
}

struct LabeledInput: View {
    let label: String
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.8))
            TextField(label, text: $text)
                .textFieldStyle(.plain)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(.white.opacity(0.2), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .foregroundStyle(.white)
        }
    }
}

struct AutoStartManager {
    private let label = "com.antonesse.networksentinel.gui"

    private var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(label).plist")
    }

    func isEnabled() -> Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try installAgent()
        } else {
            try uninstallAgent()
        }
    }

    private func installAgent() throws {
        let fm = FileManager.default
        let dir = plistURL.deletingLastPathComponent()
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        guard let exec = Bundle.main.executableURL?.path else {
            throw NSError(domain: "AutoStartManager", code: 1, userInfo: [NSLocalizedDescriptionKey: "Не найден исполняемый файл приложения"])
        }

        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [exec],
            "RunAtLoad": true,
            "KeepAlive": false,
            "ProcessType": "Background"
        ]

        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: plistURL)

        _ = try? Shell.run("/bin/launchctl", args: ["bootout", "gui/\(getuid())", plistURL.path], timeout: 5)
        _ = try? Shell.run("/bin/launchctl", args: ["bootstrap", "gui/\(getuid())", plistURL.path], timeout: 5)
    }

    private func uninstallAgent() throws {
        _ = try? Shell.run("/bin/launchctl", args: ["bootout", "gui/\(getuid())", plistURL.path], timeout: 5)
        if FileManager.default.fileExists(atPath: plistURL.path) {
            try FileManager.default.removeItem(at: plistURL)
        }
    }
}

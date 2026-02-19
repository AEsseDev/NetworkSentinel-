import Foundation

public struct Reporter {
    private let detector: Detector
    private let normalizer: ProcessNormalizer

    public init(detector: Detector = Detector(), normalizer: ProcessNormalizer = ProcessNormalizer()) {
        self.detector = detector
        self.normalizer = normalizer
    }

    public func makeReport(
        from samples: [ProcessRateSample],
        endpoints: [EndpointObservation],
        contexts: [ProcessIdentity: ProcessContext],
        persistenceHintsByProcess: [ProcessIdentity: [String]] = [:],
        endpointEnrichment: [String: String] = [:],
        baseline: BaselineStore?,
        now: Date = Date()
    ) -> Report {
        guard let minTs = samples.map(\.timestamp).min(), let maxTs = samples.map(\.timestamp).max() else {
            return Report(
                schemaVersion: 1,
                generatedAt: now,
                rangeStart: now,
                rangeEnd: now,
                sampleCount: 0,
                endpointObservations: endpoints.count,
                topTalkers: [],
                topUploaders: [],
                rareOrNewProcesses: [],
                endpointSummary: [:],
                qualitySummary: [:],
                trustLimitedProcesses: 0,
                persistenceSummary: [:],
                endpointEnrichment: [:]
            )
        }

        var normalizedByProcess: [ProcessIdentity: String] = [:]
        for sample in samples {
            if normalizedByProcess[sample.process] == nil {
                let ctx = contexts[sample.process]
                normalizedByProcess[sample.process] = normalizer.normalizedIdentity(process: sample.process, context: ctx)
            }
        }
        let endpointsByProcess = Dictionary(grouping: endpoints, by: { $0.process })
        let endpointFrequency = Dictionary(grouping: endpoints, by: { $0.endpoint }).mapValues(\.count)

        var metricsList: [ProcessMetrics] = []
        let groupedByNormalized = Dictionary(grouping: samples, by: { normalizedByProcess[$0.process] ?? $0.process.key })
        for (normalizedID, groupedSamples) in groupedByNormalized {
            let representative = groupedSamples.max(by: { $0.timestamp < $1.timestamp })?.process ?? groupedSamples[0].process
            let relatedProcesses = Set(groupedSamples.map(\.process))
            let totalIn = groupedSamples.reduce(Int64(0), { $0 + max(0, $1.deltaBytesIn) })
            let totalOut = groupedSamples.reduce(Int64(0), { $0 + max(0, $1.deltaBytesOut) })
            let peakOut = groupedSamples.map(\.outBytesPerSecond).max() ?? 0
            let peakTalk = groupedSamples.map(\.talkBytesPerSecond).max() ?? 0
            let processEndpoints = Array(Set(relatedProcesses.flatMap { endpointsByProcess[$0] ?? [] }.map(\.endpoint))).sorted()

            metricsList.append(
                ProcessMetrics(
                    process: representative,
                    normalizedIdentity: normalizedID,
                    totalBytesIn: totalIn,
                    totalBytesOut: totalOut,
                    peakUploadBps: peakOut,
                    peakTalkBps: peakTalk,
                    avgUploadBps: groupedSamples.reduce(0.0, { $0 + $1.outBytesPerSecond }) / Double(max(1, groupedSamples.count)),
                    avgTalkBps: groupedSamples.reduce(0.0, { $0 + $1.talkBytesPerSecond }) / Double(max(1, groupedSamples.count)),
                    endpoints: processEndpoints
                )
            )
        }

        let baselineModel = BaselineModel(store: baseline)
        let currentHour = Calendar.current.component(.hour, from: now)
        let currentWeekday = Calendar.current.component(.weekday, from: now)

        let aggregates: [ProcessAggregate] = metricsList.map { metric in
            let context = contexts[metric.process]
            let risk = detector.assess(
                aggregate: metric,
                context: context,
                baseline: baselineModel,
                endpointFrequency: endpointFrequency,
                activeHour: currentHour,
                activeWeekday: currentWeekday
            )

            return ProcessAggregate(
                process: metric.process,
                normalizedIdentity: metric.normalizedIdentity,
                bundleID: context?.bundleID,
                executablePath: context?.executablePath,
                totalBytesIn: metric.totalBytesIn,
                totalBytesOut: metric.totalBytesOut,
                peakUploadBps: metric.peakUploadBps,
                peakTalkBps: metric.peakTalkBps,
                endpointCount: metric.endpoints.count,
                endpoints: metric.endpoints,
                riskScore: risk.score,
                riskReasons: risk.reasons + [String(format: "confidence=%.2f", risk.confidence)]
            )
        }

        let talkers = aggregates.sorted(by: { ($0.totalBytesIn + $0.totalBytesOut) > ($1.totalBytesIn + $1.totalBytesOut) })
        let uploaders = aggregates.sorted(by: { $0.totalBytesOut > $1.totalBytesOut })

        let rareOrNew = aggregates
            .filter {
                let unknown = !baselineModel.isKnown($0.process.name)
                let hasRare = $0.endpoints.contains { endpointFrequency[$0, default: 0] <= 2 }
                return unknown || hasRare
            }
            .sorted(by: { $0.riskScore > $1.riskScore })

        let qualitySummary = Dictionary(grouping: samples, by: { $0.quality.rawValue }).mapValues(\.count)
        let trustLimited = contexts.values.filter {
            (($0.codeSignature ?? "").contains("permissions-limited")) || (($0.spctlAssessment ?? "").contains("permissions-limited"))
        }.count

        var persistenceSummary: [String: [String]] = [:]
        for (proc, hints) in persistenceHintsByProcess where !hints.isEmpty {
            persistenceSummary[proc.key] = hints
        }

        return Report(
            schemaVersion: 1,
            generatedAt: now,
            rangeStart: minTs,
            rangeEnd: maxTs,
            sampleCount: samples.count,
            endpointObservations: endpoints.count,
            topTalkers: Array(talkers.prefix(10)),
            topUploaders: Array(uploaders.prefix(10)),
            rareOrNewProcesses: Array(rareOrNew.prefix(10)),
            endpointSummary: endpointFrequency,
            qualitySummary: qualitySummary,
            trustLimitedProcesses: trustLimited,
            persistenceSummary: persistenceSummary,
            endpointEnrichment: endpointEnrichment
        )
    }

    public func renderMarkdown(_ report: Report) -> String {
        var lines: [String] = []
        lines.append("# macOS Network Sentinel Report")
        lines.append("")
        lines.append("- Generated: \(iso(report.generatedAt))")
        lines.append("- Range: \(iso(report.rangeStart)) .. \(iso(report.rangeEnd))")
        lines.append("- Samples: \(report.sampleCount)")
        lines.append("- Endpoint observations: \(report.endpointObservations)")
        if report.qualitySummary.isEmpty {
            lines.append("- Data quality: no samples")
        } else {
            let qualityText = report.qualitySummary.sorted(by: { $0.key < $1.key }).map { "\($0.key)=\($0.value)" }.joined(separator: ", ")
            lines.append("- Data quality: \(qualityText)")
        }
        lines.append("")

        lines.append("## Простыми словами")
        lines += renderHumanSummary(report)
        lines.append("")

        lines.append("## Top Talkers")
        lines += renderProcessTable(report.topTalkers, metric: "total")
        lines.append("")

        lines.append("## Top Uploaders")
        lines += renderProcessTable(report.topUploaders, metric: "upload")
        lines.append("")

        lines.append("## New / Rare Processes")
        if report.rareOrNewProcesses.isEmpty {
            lines.append("No new or rare processes in this window.")
        } else {
            for item in report.rareOrNewProcesses {
                lines.append("- \(item.process.name) (pid \(item.process.pid)) risk=\(item.riskScore) reasons=\(item.riskReasons.joined(separator: ", "))")
            }
        }
        lines.append("")

        lines.append("## Endpoint Summary")
        if report.endpointSummary.isEmpty {
            lines.append("No endpoints observed.")
        } else {
            for (endpoint, count) in report.endpointSummary.sorted(by: { $0.value > $1.value }).prefix(20) {
                lines.append("- \(endpoint): \(count)")
            }
        }
        if !report.endpointEnrichment.isEmpty {
            lines.append("")
            lines.append("### Endpoint Enrichment (opt-in)")
            for (endpoint, info) in report.endpointEnrichment.sorted(by: { $0.key < $1.key }) {
                lines.append("- \(endpoint): \(info)")
            }
        }

        lines.append("")
        lines.append("## Correlation Snapshot")
        if report.topTalkers.isEmpty {
            lines.append("No process correlation data.")
        } else {
            for item in report.topTalkers.prefix(10) {
                let bundle = item.bundleID ?? "unknown-bundle"
                let endpointPreview = item.endpoints.prefix(3).joined(separator: ", ")
                lines.append("- process=\(item.process.name).\(item.process.pid) norm=\(item.normalizedIdentity) bundle=\(bundle) bytes_in=\(item.totalBytesIn) bytes_out=\(item.totalBytesOut) endpoints=[\(endpointPreview)]")
            }
        }

        lines.append("")
        lines.append("## Safety Notes")
        lines.append("- No private APIs are used.")
        lines.append("- No process termination is performed by default.")
        lines.append("- Some endpoint/socket details may require sudo or Full Disk Access for full visibility.")
        if report.trustLimitedProcesses > 0 {
            lines.append("- Trust visibility is partial for \(report.trustLimitedProcesses) process(es) due to permissions.")
        }
        if !report.persistenceSummary.isEmpty {
            lines.append("- Persistence hints detected for \(report.persistenceSummary.count) process(es).")
            for (proc, hits) in report.persistenceSummary.sorted(by: { $0.key < $1.key }).prefix(8) {
                lines.append("  - \(proc): \(hits.prefix(2).joined(separator: ", "))")
            }
        }

        return lines.joined(separator: "\n")
    }

    private func renderProcessTable(_ rows: [ProcessAggregate], metric: String) -> [String] {
        guard !rows.isEmpty else {
            return ["No data."]
        }

        var out: [String] = ["| Process | PID | In MB | Out MB | Peak Up MB/s | Risk |", "|---|---:|---:|---:|---:|---:|"]
        for r in rows {
            out.append("| \(r.process.name) | \(r.process.pid) | \(mb(r.totalBytesIn)) | \(mb(r.totalBytesOut)) | \(String(format: "%.2f", r.peakUploadBps / 1_000_000)) | \(r.riskScore) |")
        }
        return out
    }

    private func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        return formatter.string(from: date)
    }

    private func mb(_ bytes: Int64) -> String {
        String(format: "%.2f", Double(bytes) / 1_000_000)
    }

    private func renderHumanSummary(_ report: Report) -> [String] {
        guard report.sampleCount > 0 else {
            return [
                "За выбранный период данных мало, поэтому сделать надёжный вывод нельзя.",
                "",
                "**Что сделать:**",
                "1. Запустите захват в момент лагов хотя бы на 20-60 секунд.",
                "2. Постройте отчёт за последние 10-20 минут.",
                "3. Повторите проверку и сравните результат."
            ]
        }

        let maxRisk = report.topTalkers.map(\.riskScore).max() ?? 0
        let riskLabel = russianRiskLabel(score: maxRisk)
        let topUploader = report.topUploaders.first
        let hasRare = !report.rareOrNewProcesses.isEmpty
        let lowQuality = (report.qualitySummary["limitedPermissions"] ?? 0) > 0

        var out: [String] = []
        out.append("### Что не так")
        out.append("Оценка ситуации: **\(riskLabel)** (макс. риск \(maxRisk)/100).")

        if let topUploader {
            out.append("Главный кандидат на нагрузку сети: **\(topUploader.process.name)** (PID \(topUploader.process.pid)), отправлено \(mb(topUploader.totalBytesOut)) MB.")
        } else {
            out.append("Явного «виновника» по аплоаду не найдено.")
        }

        if hasRare {
            let rare = report.rareOrNewProcesses.prefix(3).map { $0.process.name }.joined(separator: ", ")
            out.append("Обнаружены новые/редкие процессы: \(rare). Их стоит проверить в первую очередь.")
        } else {
            out.append("Новых или редких процессов в этом окне не найдено.")
        }

        if lowQuality {
            out.append("Внимание: часть данных собрана с ограничениями прав, поэтому точность отчёта может быть ниже.")
        }

        out.append("")
        out.append("### Почему это происходит")
        if let topUploader {
            out.append("Скорее всего пинг растёт из-за фоновой отправки данных процессом \(topUploader.process.name).")
        } else {
            out.append("Явного источника нагрузки не видно: вероятно, всплеск был коротким или вне окна захвата.")
        }
        out.append("")
        out.append("### Как починить")
        if maxRisk >= 75 {
            out.append("1. Закройте или ограничьте неигровые приложения с высоким аплоадом (облака, загрузки, медиа).")
            out.append("2. Включите `watch` с профилем `gaming` и проверьте, возвращаются ли всплески.")
            out.append("3. Если процесс незнакомый — проверьте подпись и автозапуск, затем экспортируйте кейс.")
        } else if maxRisk >= 25 {
            out.append("1. Проверьте Top Uploaders и отключите фоновую синхронизацию на время игры.")
            out.append("2. Запустите наблюдение на 2-5 минут в игровом режиме.")
            out.append("3. Если лаги повторяются, сделайте повторный захват прямо в момент проблемы.")
        } else {
            out.append("1. Критичных признаков не видно, сеть в целом стабильна.")
            out.append("2. Для подстраховки оставьте наблюдение в профиле `gaming` во время матча.")
            out.append("3. При новом всплеске пинга повторите быструю диагностику.")
        }

        return out
    }

    private func russianRiskLabel(score: Int) -> String {
        switch score {
        case ..<25: return "Низкий риск"
        case ..<50: return "Средний риск"
        case ..<75: return "Высокий риск"
        default: return "Критичный риск"
        }
    }
}

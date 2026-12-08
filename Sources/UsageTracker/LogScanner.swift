import Foundation

struct UsageEntry {
    let timestamp: Date
    /// The start of the entry's day, worked out once when it's read: calendar maths on every
    /// entry at every refresh was the scanner's biggest recurring cost.
    let day: Date
    let session: String
    let model: String
    let project: String
    let temporary: Bool
    let input: Int
    let output: Int
    let cacheWrite: Int
    let cacheRead: Int
    let cost: Double

    var tokens: Int { input + output + cacheWrite + cacheRead }
}

struct Totals {
    var cost = 0.0
    var input = 0
    var output = 0
    var cacheWrite = 0
    var cacheRead = 0
    var requests = 0

    var tokens: Int { input + output + cacheWrite + cacheRead }

    mutating func add(_ e: UsageEntry) {
        cost += e.cost
        input += e.input
        output += e.output
        cacheWrite += e.cacheWrite
        cacheRead += e.cacheRead
        requests += 1
    }

    mutating func merge(_ other: Totals) {
        cost += other.cost
        input += other.input
        output += other.output
        cacheWrite += other.cacheWrite
        cacheRead += other.cacheRead
        requests += other.requests
    }
}

struct DayUsage: Identifiable {
    let date: Date
    var totals: Totals
    var id: Date { date }
}

struct NamedUsage: Identifiable {
    let name: String
    var totals: Totals
    var isTemporary = false
    var id: String { "\(isTemporary)\(name)" }
}

/// The first time a model shows up in the logs, for the forecast's markers.
struct ModelDebut: Identifiable {
    let date: Date
    let model: String
    var id: String { model }
}

enum Projects {
    /// Folders Claude creates for throwaway work (scratch workspaces, side-session notes, temp dirs).
    private static let temporaryMarkers = [
        "/Library/Application Support/Claude/", "/private/tmp/", "/private/var/folders/", "/tmp/",
    ]

    static func classify(cwd: String?) -> (name: String, temporary: Bool) {
        guard let cwd else { return ("Unknown", false) }
        if temporaryMarkers.contains(where: cwd.contains) {
            return (URL(fileURLWithPath: cwd).lastPathComponent, true)
        }
        // Claude Code worktrees count toward the repo they came from.
        if let r = cwd.range(of: "/.claude/worktrees/") {
            return (URL(fileURLWithPath: String(cwd[..<r.lowerBound])).lastPathComponent, false)
        }
        return (URL(fileURLWithPath: cwd).lastPathComponent, false)
    }
}

/// A rolling 5-hour usage window, mirroring how Claude plan limits reset.
struct SessionBlock {
    static let length: TimeInterval = 5 * 3600
    let start: Date
    var lastActivity: Date
    var totals = Totals()
    var hitLimit = false
    var end: Date { start.addingTimeInterval(Self.length) }
}

struct SessionLimit {
    enum Source { case custom, calibrated, peak }
    let cost: Double
    let source: Source
}

struct UsageSnapshot {
    var today = Totals()
    var week = Totals()
    var month = Totals()
    /// The last 35 days, oldest first, ending today.
    var days: [DayUsage] = []
    var models: [NamedUsage] = []
    var projects: [NamedUsage] = []
    var activeBlock: SessionBlock?
    /// What the active window was spent on, by project, biggest first.
    var blockProjects: [NamedUsage] = []
    var peakBlockCost = 0.0
    var peakBlockTokens = 0
    var limitHitCost: Double?
    var live: LiveRun?
    var debuts: [ModelDebut] = []
    var updated = Date()

    /// The 5-hour budget to measure against: your own setting, else the cost of a
    /// session where Claude reported hitting the limit, else your busiest past session.
    func limit(custom: Double) -> SessionLimit? {
        if custom > 0 { return SessionLimit(cost: custom, source: .custom) }
        if let hit = limitHitCost, hit > 0 { return SessionLimit(cost: hit, source: .calibrated) }
        if peakBlockCost > 0 { return SessionLimit(cost: peakBlockCost, source: .peak) }
        return nil
    }
}

/// Incrementally tails Claude Code's JSONL transcripts in ~/.claude/projects.
actor LogScanner {
    private var offsets: [String: UInt64] = [:]
    private var entries: [UsageEntry] = []
    private var indexByKey: [String: Int] = [:]
    private var limitHits: [Date] = []
    private var events: [ActivityEvent] = []
    private var eventKeys: Set<String> = []
    private var sessionTitles: [String: String] = [:]
    private var sessionFiles: [String: String] = [:]
    private var sessionProjects: [String: String] = [:]
    private var debuts: [String: Date] = [:]

    private let roots: [URL] = {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            home.appendingPathComponent(".claude/projects"),
            home.appendingPathComponent(".config/claude/projects"),
        ]
    }()

    private let isoFrac: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private let iso = ISO8601DateFormatter()
    private let calendar = Calendar.current
    private let decoder = JSONDecoder()

    /// `knownReset` pins one session window to end at that time (e.g. the reset time shown on
    /// Claude's usage page); other windows are inferred from activity.
    func snapshot(now: Date = Date(), knownReset: Date? = nil) -> UsageSnapshot {
        scan()
        return aggregate(now: now, knownReset: knownReset)
    }

    // MARK: - Scanning

    private func scan() {
        let fm = FileManager.default
        for root in roots where fm.fileExists(atPath: root.path) {
            guard let walker = fm.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey]) else { continue }
            for case let url as URL in walker where url.pathExtension == "jsonl" {
                autoreleasepool { read(url) }
            }
        }
    }

    private func read(_ url: URL) {
        let size = UInt64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        var start = offsets[url.path] ?? 0
        if size < start { start = 0 }  // file was rewritten; dedupe keys protect us
        // Memory-mapped, so a multi-gigabyte transcript is paged in as it's read rather than loaded.
        guard size > start, let mapped = try? Data(contentsOf: url, options: .alwaysMapped) else { return }
        let data = mapped[Int(start)...]
        guard let lastNewline = data.lastIndex(of: 0x0A) else { return }
        let length = lastNewline - data.startIndex + 1

        // Transcripts run to gigabytes, mostly tool output in user lines, so lines are split and
        // filtered with memchr/memmem; only the few that can matter are decoded.
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.baseAddress else { return }
            var position = 0
            while position < length {
                let lineEnd = memchr(base + position, 0x0A, length - position).map { base.distance(to: $0) } ?? length
                let count = lineEnd - position
                if count > 0, Self.markers.contains(where: { memmem(base + position, count, $0, $0.count) != nil }) {
                    ingest(Data(bytes: base + position, count: count), file: url.path)
                }
                position = lineEnd + 1
            }
        }
        offsets[url.path] = start + UInt64(length)
    }

    /// Lines worth decoding: responses with usage, limit notices, and session titles.
    private static let markers: [[UInt8]] = ["\"usage\"", "<synthetic>", "\"custom-title\""].map { Array($0.utf8) }

    private func ingest(_ line: Data, file: String) {
        guard let log = try? decoder.decode(LogLine.self, from: line) else { return }
        if log.type == "custom-title", let session = log.sessionId, let title = log.customTitle {
            sessionTitles[session] = title
            return
        }
        guard log.type == "assistant",
              let message = log.message, let model = message.model,
              let ts = log.timestamp,
              let date = isoFrac.date(from: ts) ?? iso.date(from: ts)
        else { return }

        // Claude Code writes a synthetic assistant message when you hit a usage limit.
        if model == "<synthetic>" {
            let text = message.content?.compactMap(\.text).joined(separator: " ").lowercased() ?? ""
            if text.contains("limit") { limitHits.append(date) }
            return
        }
        guard let usage = message.usage else { return }

        let project = Projects.classify(cwd: log.cwd)
        let session = log.sessionId ?? file
        recordActivity(message, session: session, project: project.name, file: file, at: date)
        if debuts[model].map({ date < $0 }) ?? true { debuts[model] = date }

        let input = usage.input_tokens ?? 0
        let output = usage.output_tokens ?? 0
        let cacheRead = usage.cache_read_input_tokens ?? 0
        let write1h = usage.cache_creation?.ephemeral_1h_input_tokens ?? 0
        let write5m = usage.cache_creation?.ephemeral_5m_input_tokens
            ?? max(0, (usage.cache_creation_input_tokens ?? 0) - write1h)

        var cost = 0.0
        if let p = Pricing.price(for: model) {
            cost = (Double(input) * p.input
                + Double(output) * p.output
                + Double(cacheRead) * p.cacheRead
                + Double(write5m) * p.cacheWrite5m
                + Double(write1h) * p.cacheWrite1h) / 1_000_000
            if usage.speed == "fast" { cost *= 2 }
        }

        let entry = UsageEntry(timestamp: date, day: calendar.startOfDay(for: date), session: session, model: model, project: project.name,
                               temporary: project.temporary, input: input, output: output,
                               cacheWrite: write5m + write1h, cacheRead: cacheRead, cost: cost)

        // A single response is logged once per content block; keep the most complete copy.
        if let id = message.id {
            let key = "\(id):\(log.requestId ?? "")"
            if let i = indexByKey[key] {
                if entry.output > entries[i].output { entries[i] = entry }
                return
            }
            indexByKey[key] = entries.count
        }
        entries.append(entry)
    }

    /// Tool steps and turn ends, for the live card. Each log line carries one content block.
    private func recordActivity(_ message: LogLine.Message, session: String, project: String, file: String, at date: Date) {
        sessionFiles[session] = file
        sessionProjects[session] = project
        for block in message.content ?? [] where block.type == "tool_use" {
            guard let name = block.name else { continue }
            let key = block.id ?? "\(message.id ?? UUID().uuidString):\(name)"
            guard eventKeys.insert(key).inserted else { continue }
            let input = (block.input ?? [:]).compactMapValues(\.string)
            let described = ToolLabel.describe(name: name, input: input)
            events.append(ActivityEvent(time: date, session: session,
                                        kind: .tool(name: name, symbol: described.symbol, label: ToolLabel.tidy(described.label))))
        }
        if message.stop_reason == "end_turn", let id = message.id, eventKeys.insert("\(id):end").inserted {
            events.append(ActivityEvent(time: date, session: session, kind: .endTurn))
        }
    }

    // MARK: - Aggregation

    private func aggregate(now: Date, knownReset: Date?) -> UsageSnapshot {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let weekStart = cal.date(byAdding: .day, value: -6, to: today)!
        let monthStart = cal.date(byAdding: .day, value: -29, to: today)!
        let daysStart = cal.date(byAdding: .day, value: -34, to: today)!

        var snap = UsageSnapshot(updated: now)
        var days: [Date: Totals] = [:]
        var models: [String: Totals] = [:]
        var projects: [ProjectKey: Totals] = [:]
        var blocks: [SessionBlock] = []
        var blockEntries: [UsageEntry] = []
        let pinnedStart = knownReset?.addingTimeInterval(-SessionBlock.length)

        for e in entries.sorted(by: { $0.timestamp < $1.timestamp }) {
            let t = e.timestamp
            if t >= today { snap.today.add(e) }
            if t >= weekStart { snap.week.add(e) }
            if t >= monthStart {
                snap.month.add(e)
                models[Pricing.displayName(for: e.model), default: Totals()].add(e)
                projects[ProjectKey(name: e.project, temporary: e.temporary), default: Totals()].add(e)
            }
            if t >= daysStart { days[e.day, default: Totals()].add(e) }

            if let pinned = pinnedStart, t >= pinned, t < pinned.addingTimeInterval(SessionBlock.length),
               blocks.last?.start != pinned {
                // Entering the known window: it starts exactly here, cutting short any guessed one.
                blocks.append(SessionBlock(start: pinned, lastActivity: t))
                blockEntries = []
            } else if let last = blocks.last, t < last.end {
                blocks[blocks.count - 1].lastActivity = t
            } else {
                // A new window opens at the exact time of the first request after the previous one ended,
                // as Claude's own windows do (they start mid-hour, e.g. 20:41).
                blocks.append(SessionBlock(start: t, lastActivity: t))
                blockEntries = []
            }
            blocks[blocks.count - 1].totals.add(e)
            blockEntries.append(e)
        }

        for hit in limitHits {
            if let i = blocks.lastIndex(where: { $0.start <= hit && hit < $0.end }) { blocks[i].hitLimit = true }
        }
        var completed = blocks[...]
        if let b = blocks.last, now < b.end {
            snap.activeBlock = b
            completed = completed.dropLast()
            var byProject: [ProjectKey: Totals] = [:]
            for e in blockEntries { byProject[ProjectKey(name: e.project, temporary: e.temporary), default: Totals()].add(e) }
            snap.blockProjects = byProject.map { NamedUsage(name: $0.key.name, totals: $0.value, isTemporary: $0.key.temporary) }
                .sorted { $0.totals.cost > $1.totals.cost }
        }
        if let peak = completed.max(by: { $0.totals.cost < $1.totals.cost }) {
            snap.peakBlockCost = peak.totals.cost
            snap.peakBlockTokens = peak.totals.tokens
        }
        snap.limitHitCost = blocks.filter(\.hitLimit).map(\.totals.cost).max()

        snap.days = (0..<35).map { i in
            let d = cal.date(byAdding: .day, value: i, to: daysStart)!
            return DayUsage(date: d, totals: days[d] ?? Totals())
        }
        snap.models = models.map { NamedUsage(name: $0.key, totals: $0.value) }.sorted { $0.totals.cost > $1.totals.cost }
        snap.projects = projects.map { NamedUsage(name: $0.key.name, totals: $0.value, isTemporary: $0.key.temporary) }.sorted { $0.totals.cost > $1.totals.cost }
        snap.debuts = debuts.map { ModelDebut(date: $0.value, model: Pricing.displayName(for: $0.key)) }.sorted { $0.date < $1.date }
        snap.live = liveRun()
        return snap
    }

    /// The latest run in the most recently active session.
    private func liveRun() -> LiveRun? {
        guard let latest = events.max(by: { $0.time < $1.time }) else { return nil }
        let session = latest.session
        let mine = events.filter { $0.session == session }.sorted { $0.time < $1.time }
        var first = mine.count - 1
        while first > 0, mine[first].time.timeIntervalSince(mine[first - 1].time) < LiveRun.pause { first -= 1 }
        let run = mine[first...]
        let start = run.first!.time

        var totals = Totals()
        var model = ""
        for e in entries where e.session == session && e.timestamp >= start {
            totals.add(e)
            model = e.model
        }
        var steps: [LiveRun.Step] = []
        for event in run {
            if case let .tool(_, symbol, label) = event.kind {
                steps.append(LiveRun.Step(id: steps.count, time: event.time, symbol: symbol, label: label))
            }
        }
        var endedTurn = false
        if case .endTurn = run.last!.kind { endedTurn = true }
        return LiveRun(session: session, title: sessionTitles[session], project: sessionProjects[session] ?? "",
                       model: model, file: sessionFiles[session], start: start, last: run.last!.time,
                       totals: totals, steps: steps, endedTurn: endedTurn)
    }
}

private struct ProjectKey: Hashable {
    let name: String
    let temporary: Bool
}

private struct LogLine: Decodable {
    let type: String?
    let timestamp: String?
    let requestId: String?
    let sessionId: String?
    let customTitle: String?
    let cwd: String?
    let message: Message?

    struct Message: Decodable {
        let id: String?
        let model: String?
        let usage: Usage?
        let content: [Content]?
        let stop_reason: String?

        enum CodingKeys: String, CodingKey { case id, model, usage, content, stop_reason }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try? c.decode(String.self, forKey: .id)
            model = try? c.decode(String.self, forKey: .model)
            usage = try? c.decode(Usage.self, forKey: .usage)
            content = try? c.decode([Content].self, forKey: .content)
            stop_reason = try? c.decode(String.self, forKey: .stop_reason)
        }
    }

    struct Content: Decodable {
        let type: String?
        let id: String?
        let text: String?
        let name: String?
        let input: [String: Field]?

        enum CodingKeys: String, CodingKey { case type, id, text, name, input }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            type = try? c.decode(String.self, forKey: .type)
            id = try? c.decode(String.self, forKey: .id)
            text = try? c.decode(String.self, forKey: .text)
            name = try? c.decode(String.self, forKey: .name)
            input = try? c.decode([String: Field].self, forKey: .input)
        }
    }

    /// A tool input value: kept when it's a string, ignored otherwise.
    enum Field: Decodable {
        case string(String), other

        init(from decoder: Decoder) throws {
            if let s = try? decoder.singleValueContainer().decode(String.self) { self = .string(s) } else { self = .other }
        }

        var string: String? {
            if case let .string(s) = self { return s }
            return nil
        }
    }

    struct Usage: Decodable {
        let input_tokens: Int?
        let output_tokens: Int?
        let cache_creation_input_tokens: Int?
        let cache_read_input_tokens: Int?
        let cache_creation: CacheCreation?
        let speed: String?
    }

    struct CacheCreation: Decodable {
        let ephemeral_5m_input_tokens: Int?
        let ephemeral_1h_input_tokens: Int?
    }
}

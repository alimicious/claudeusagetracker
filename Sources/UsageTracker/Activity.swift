import Foundation

/// One thing Claude did, read from a transcript: a tool step, or the end of a turn.
struct ActivityEvent {
    enum Kind {
        case tool(name: String, symbol: String, label: String)
        case endTurn
    }

    let time: Date
    let session: String
    let kind: Kind
}

/// The most recent stretch of work in the most recently active session: what the live card shows.
/// A run starts after a pause of 15 minutes or more.
struct LiveRun {
    struct Step: Identifiable {
        let id: Int
        let time: Date
        let symbol: String
        let label: String
    }

    enum State { case running, done, idle }

    static let pause: TimeInterval = 15 * 60

    let session: String
    let title: String?
    let project: String
    let model: String
    let file: String?
    let start: Date
    let last: Date
    let totals: Totals
    let steps: [Step]
    /// The last thing logged was the end of a turn, so Claude is waiting for you.
    let endedTurn: Bool

    /// Running while a turn is open (a tool can take minutes, so up to 10 minutes of quiet) or
    /// for a minute after any activity; done for half an hour after a finished turn; else idle.
    func state(at now: Date = Date()) -> State {
        let quiet = now.timeIntervalSince(last)
        if !endedTurn && quiet < 600 { return .running }
        if endedTurn && quiet < 1800 { return .done }
        return .idle
    }

    /// How long each step took: until the next step, and the last until the run's end (or now).
    func duration(of index: Int, now: Date = Date()) -> TimeInterval {
        let end = index + 1 < steps.count ? steps[index + 1].time : (state(at: now) == .running ? now : last)
        return max(0, end.timeIntervalSince(steps[index].time))
    }
}

/// Plain-English labels and SF Symbols for Claude Code's tools.
enum ToolLabel {
    static func describe(name: String, input: [String: String]) -> (symbol: String, label: String) {
        func file(_ key: String = "file_path") -> String {
            input[key].map { URL(fileURLWithPath: $0).lastPathComponent } ?? "a file"
        }
        switch name {
        case "Bash":
            if let d = input["description"], !d.isEmpty { return ("terminal", d) }
            let command = input["command"]?.split(separator: " ").first.map(String.init) ?? "a command"
            return ("terminal", "Running \(command)")
        case "Read": return ("doc.text", "Reading \(file())")
        case "Edit", "MultiEdit": return ("pencil", "Editing \(file())")
        case "Write": return ("square.and.pencil", "Writing \(file())")
        case "NotebookEdit": return ("pencil", "Editing \(file("notebook_path"))")
        case "Grep": return ("magnifyingglass", "Searching for \u{201C}\(input["pattern"] ?? "text")\u{201D}")
        case "Glob": return ("folder", "Finding \(input["pattern"] ?? "files")")
        case "WebFetch":
            let host = input["url"].flatMap { URL(string: $0)?.host } ?? "a page"
            return ("globe", "Reading \(host)")
        case "WebSearch": return ("globe", "Searching the web")
        case "Task", "Agent": return ("person.2", input["description"].map { "Agent: \($0)" } ?? "Running an agent")
        case "TodoWrite", "mcp__ccd_turn__update_plan": return ("checklist", "Updating the plan")
        case "mcp__ccd_turn__wrap_up": return ("checkmark.circle", "Wrapping up")
        case "AskUserQuestion": return ("questionmark.bubble", "Asking you a question")
        case "ToolSearch": return ("wrench.and.screwdriver", "Loading tools")
        case "Skill": return ("book", input["skill"].map { "Using \($0)" } ?? "Using a skill")
        default:
            // mcp__server__action → "Server: action words"; long generated server ids are dropped.
            if name.hasPrefix("mcp__") {
                let pieces = name.dropFirst(5).components(separatedBy: "__")
                let action = (pieces.last ?? name).replacingOccurrences(of: "_", with: " ")
                let server = pieces.count > 1 ? pieces[0] : ""
                let readable = server.count < 24 && !server.contains("-") ? server.replacingOccurrences(of: "_", with: " ") + ": " : ""
                return ("puzzlepiece.extension", readable + action)
            }
            return ("wrench", name)
        }
    }

    /// One line, and not so long that it can't be read at a glance.
    static func tidy(_ text: String) -> String {
        let line = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        return line.count > 70 ? String(line.prefix(69)) + "…" : line
    }
}

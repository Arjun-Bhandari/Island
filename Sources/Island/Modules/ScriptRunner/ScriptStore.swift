import Foundation
import Observation
import Darwin
import KeyboardShortcuts

@Observable
final class ScriptStore {
    private static let filename = "scripts.json"

    var scripts: [ScriptItem] = []
    var statuses: [UUID: ScriptRunStatus] = [:]

    /// Processes currently running, so a dev-server-style command (one that
    /// never exits on its own) can be stopped from the UI instead of leaving
    /// it orphaned — which is exactly what caused the EADDRINUSE problem.
    private var runningProcesses: [UUID: Process] = [:]

    /// Output of the most recent run per script, read live off the pipe as
    /// it's produced. Lives on the store (not view-local @State) so it
    /// survives the notch collapsing/expanding — DynamicNotchKit recreates
    /// the expanded view on every hover, which would otherwise wipe it.
    private(set) var logs: [UUID: [String]] = [:]
    /// Which script rows have their log console expanded — same
    /// persistence reasoning as `logs`.
    var expandedLogs: Set<UUID> = []
    private var logCarry: [UUID: String] = [:]
    private let maxLogLines = 300

    /// A run only finishes once BOTH the pipe has hit EOF and the process
    /// has exited — reading either alone is racy and can finalize status
    /// before the last chunk of output has been read.
    private var pipeClosed: [UUID: Bool] = [:]
    private var pendingExitCode: [UUID: Int32] = [:]

    init() {
        scripts = Persistence.load([ScriptItem].self, from: Self.filename, default: [])
        registerRunShortcuts()
    }

    /// Per-script shortcut, recordable right on its row — no default, since
    /// there's no sane default for a user-defined, unbounded list. Registers
    /// harmlessly even if the user never assigns one.
    static func runShortcutName(for id: UUID) -> KeyboardShortcuts.Name {
        .init("runScript_\(id.uuidString)")
    }

    private func registerRunShortcuts() {
        for item in scripts {
            KeyboardShortcuts.onKeyUp(for: Self.runShortcutName(for: item.id)) { [weak self] in
                self?.toggle(item)
            }
        }
    }

    /// Same run/stop toggle the row's button does, so one shortcut both
    /// starts a script and later stops it — no separate stop binding needed.
    func toggle(_ item: ScriptItem) {
        // Shortcut closures capture the item as it was at registration; run the edited version.
        guard let item = scripts.first(where: { $0.id == item.id }) else { return }
        if isRunning(item) {
            stop(item)
        } else {
            run(item)
        }
    }

    /// `id` lets the form record a shortcut for a script before it's saved.
    func add(id: UUID = UUID(), name: String, command: String, workingDirectory: String = NSHomeDirectory(), icon: String? = nil) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedCommand = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, !trimmedCommand.isEmpty else { return }
        let item = ScriptItem(id: id, name: trimmedName, command: trimmedCommand, workingDirectory: workingDirectory, icon: icon)
        scripts.append(item)
        KeyboardShortcuts.onKeyUp(for: Self.runShortcutName(for: item.id)) { [weak self] in
            self?.toggle(item)
        }
        persist()
    }

    func update(_ item: ScriptItem, name: String, command: String, workingDirectory: String, icon: String?) {
        guard let index = scripts.firstIndex(where: { $0.id == item.id }) else { return }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedCommand = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, !trimmedCommand.isEmpty else { return }
        scripts[index].name = trimmedName
        scripts[index].command = trimmedCommand
        scripts[index].workingDirectory = workingDirectory
        scripts[index].icon = icon
        persist()
    }

    func delete(_ item: ScriptItem) {
        stop(item) // never leave a running process orphaned behind a deleted entry
        scripts.removeAll { $0.id == item.id }
        statuses[item.id] = nil
        logs[item.id] = nil
        expandedLogs.remove(item.id)
        logCarry[item.id] = nil
        pipeClosed[item.id] = nil
        pendingExitCode[item.id] = nil
        KeyboardShortcuts.reset(Self.runShortcutName(for: item.id)) // free the keybinding
        persist()
    }

    func status(for item: ScriptItem) -> ScriptRunStatus {
        statuses[item.id] ?? .idle
    }

    func isRunning(_ item: ScriptItem) -> Bool {
        runningProcesses[item.id] != nil
    }

    func logLines(for item: ScriptItem) -> [String] {
        logs[item.id] ?? []
    }

    func toggleLogVisibility(_ item: ScriptItem) {
        if expandedLogs.contains(item.id) {
            expandedLogs.remove(item.id)
        } else {
            expandedLogs.insert(item.id)
        }
    }

    /// Drives the running-script indicator on the collapsed pill, so a
    /// long-running script stays visible even with the notch closed.
    var hasRunningScript: Bool {
        !runningProcesses.isEmpty
    }

    /// Runs the command through the user's login shell so aliases/PATH from
    /// their profile resolve the same way they would in Terminal. Output is
    /// read asynchronously off the pipe as it's produced (not just captured
    /// at exit), so the log console can show it live while the script runs.
    func run(_ item: ScriptItem) {
        guard runningProcesses[item.id] == nil else { return }
        let id = item.id
        statuses[id] = .running
        logs[id] = []
        logCarry[id] = ""
        pipeClosed[id] = false
        pendingExitCode[id] = nil

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-l", "-c", item.command]
        process.currentDirectoryURL = URL(fileURLWithPath: item.workingDirectory)

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            DispatchQueue.main.async {
                guard let self else { return }
                if data.isEmpty {
                    handle.readabilityHandler = nil
                    self.pipeClosed[id] = true
                    self.finalizeIfReady(id)
                } else if let chunk = String(data: data, encoding: .utf8) {
                    self.ingest(chunk, for: id)
                }
            }
        }

        process.terminationHandler = { [weak self] proc in
            DispatchQueue.main.async {
                guard let self else { return }
                self.runningProcesses[id] = nil
                self.pendingExitCode[id] = proc.terminationStatus
                self.finalizeIfReady(id)
            }
        }

        do {
            try process.run()
            runningProcesses[id] = process
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            statuses[id] = .failed(error.localizedDescription)
            appendLog(["Failed to start: \(error.localizedDescription)"], for: id)
        }
    }

    private func ingest(_ chunk: String, for id: UUID) {
        let (newLines, newCarry) = ScriptLogBuffer.splitLines(from: chunk, carry: logCarry[id] ?? "")
        logCarry[id] = newCarry
        appendLog(newLines, for: id)
    }

    /// Finalizes status only once the pipe has hit EOF AND the process has
    /// exited — whichever arrives second triggers this. Finalizing on exit
    /// alone can race ahead of the last chunk of buffered output.
    private func finalizeIfReady(_ id: UUID) {
        guard pipeClosed[id] == true, let exitCode = pendingExitCode[id] else { return }
        pendingExitCode[id] = nil

        let remainder = logCarry[id] ?? ""
        if !remainder.isEmpty {
            appendLog([remainder], for: id)
            logCarry[id] = ""
        }

        if exitCode == 0 {
            statuses[id] = .succeeded
        } else {
            appendLog(["Exit \(exitCode)"], for: id)
            statuses[id] = .failed("Exit code \(exitCode)")
        }
    }

    private func appendLog(_ newLines: [String], for id: UUID) {
        var lines = logs[id] ?? []
        ScriptLogBuffer.appendBounded(newLines, to: &lines, max: maxLogLines)
        logs[id] = lines
    }

    /// Stops a running script. Sends SIGTERM first (lets dev servers clean
    /// up / free their port), then escalates to SIGKILL after a grace period
    /// if it hasn't exited.
    func stop(_ item: ScriptItem) {
        guard let process = runningProcesses[item.id] else { return }
        let pid = process.processIdentifier
        process.terminate()

        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard self?.runningProcesses[item.id] != nil else { return }
            kill(pid, SIGKILL)
        }
    }

    private func persist() {
        Persistence.save(scripts, to: Self.filename)
    }
}

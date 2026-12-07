import Foundation

/// Pure line-buffering logic for streaming a script's output, kept separate
/// from `ScriptStore` so it's testable without spawning a process.
enum ScriptLogBuffer {
    /// Splits a raw chunk into complete lines, carrying over any trailing
    /// partial line (no newline yet) for the next chunk.
    static func splitLines(from chunk: String, carry: String) -> (lines: [String], carry: String) {
        var parts = (carry + chunk).components(separatedBy: "\n")
        let newCarry = parts.removeLast() // text after the last "\n" (or everything, if there was none)
        return (parts, newCarry)
    }

    /// Appends `newLines` to `lines`, keeping at most `max` most-recent lines.
    static func appendBounded(_ newLines: [String], to lines: inout [String], max: Int) {
        guard !newLines.isEmpty else { return }
        lines.append(contentsOf: newLines)
        if lines.count > max {
            lines.removeFirst(lines.count - max)
        }
    }
}

import Foundation

/// Server-sent events, byte by byte (WHATWG event-stream rules): lines end in
/// LF, CR or CRLF; `:` lines are comments (keepalives); `data:` lines of one
/// event are joined with newlines and the event is dispatched at the blank
/// line that ends it. Bytes are only decoded once a whole line is in, so a
/// UTF-8 character split across network chunks arrives intact.
struct SSEParser {
    /// A line longer than this is dropped instead of growing without bound.
    static let maxLineBytes = 8 * 1024 * 1024

    private var line: [UInt8] = []
    private var overflowed = false
    private var lastWasCR = false
    private var data: [String] = []

    /// Feeds one byte; returns an event's data when this byte completes one.
    mutating func feed(_ byte: UInt8) -> String? {
        switch byte {
        case 0x0A where lastWasCR:
            lastWasCR = false
            return nil
        case 0x0A, 0x0D:
            lastWasCR = byte == 0x0D
            return endLine()
        default:
            lastWasCR = false
            if line.count < Self.maxLineBytes {
                line.append(byte)
            } else {
                overflowed = true
            }
            return nil
        }
    }

    mutating func feed(_ bytes: some Sequence<UInt8>) -> [String] {
        bytes.compactMap { feed($0) }
    }

    /// The stream ended: a last event that never got its blank line still counts.
    mutating func finish() -> String? {
        if !line.isEmpty, let event = endLine() { return event }
        return dispatch()
    }

    private mutating func endLine() -> String? {
        defer {
            line.removeAll(keepingCapacity: true)
            overflowed = false
        }
        if line.isEmpty { return dispatch() }
        if overflowed || line.first == UInt8(ascii: ":") { return nil }
        let text = String(decoding: line, as: UTF8.self)
        let field: Substring
        var value: Substring
        if let colon = text.firstIndex(of: ":") {
            field = text[..<colon]
            value = text[text.index(after: colon)...]
            if value.first == " " { value = value.dropFirst() }
        } else {
            field = text[...]
            value = ""
        }
        if field == "data" { data.append(String(value)) }
        return nil
    }

    private mutating func dispatch() -> String? {
        guard !data.isEmpty else { return nil }
        defer { data.removeAll() }
        return data.joined(separator: "\n")
    }
}

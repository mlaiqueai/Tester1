import Foundation

/// Turns a call's transcript into the file names, Google Doc (via HTML) and plain text we save.
enum TranscriptDocument {
    static func baseName(for call: CallRecord) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm"
        var name = "Call \(formatter.string(from: call.date))"
        if !call.label.isEmpty { name += " – \(call.label)" }
        return name.replacingOccurrences(of: "/", with: "-")
    }

    static func plainText(for call: CallRecord) -> String {
        var lines = [
            call.title,
            "\(call.date.formatted(date: .complete, time: .shortened)) · \(call.durationText)",
        ]
        if let engine = call.engine { lines.append("Transcribed by \(engine)") }
        lines.append("")
        lines.append(call.transcript ?? "")
        return lines.joined(separator: "\n")
    }

    /// HTML that Google Drive converts into a nicely formatted Google Doc.
    static func html(for call: CallRecord) -> String {
        var out = "<!DOCTYPE html><html><head><meta charset=\"utf-8\"><title>\(escape(call.title))</title></head><body>"
        out += "<h1>\(escape(call.title))</h1>"
        out += "<p><b>When:</b> \(escape(call.date.formatted(date: .complete, time: .shortened)))"
        out += "<br><b>Length:</b> \(escape(call.durationText))"
        if let engine = call.engine { out += "<br><b>Transcribed by:</b> \(escape(engine))" }
        out += "</p>"

        let body = call.transcript ?? ""
        if !body.contains("## ") { out += "<h2>Transcript</h2>" }

        var inList = false
        for rawLine in body.components(separatedBy: .newlines) {
            let line = rawLine.replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespaces)
            let isBullet = line.hasPrefix("- ") || line.hasPrefix("• ")
            if inList && !isBullet {
                out += "</ul>"
                inList = false
            }
            if line.isEmpty { continue }
            if line.hasPrefix("#") {
                out += "<h2>\(escape(line.trimmingCharacters(in: CharacterSet(charactersIn: "# "))))</h2>"
            } else if isBullet {
                if !inList {
                    out += "<ul>"
                    inList = true
                }
                out += "<li>\(escape(String(line.dropFirst(2))))</li>"
            } else {
                out += "<p>\(formatLine(line, speakers: call.hasSpeakerLabels))</p>"
            }
        }
        if inList { out += "</ul>" }
        out += "</body></html>"
        return out
    }

    /// "[01:23] Name: words" → grey timestamp and (for speaker-labelled transcripts) a bold name.
    private static func formatLine(_ line: String, speakers: Bool) -> String {
        guard line.hasPrefix("["), let close = line.firstIndex(of: "]") else { return escape(line) }
        let stamp = String(line[...close])
        let rest = line[line.index(after: close)...].trimmingCharacters(in: .whitespaces)
        var html = "<span style=\"color:#888888\">\(escape(stamp))</span> "
        if speakers, let colon = rest.firstIndex(of: ":") {
            let name = String(rest[..<colon])
            if !name.isEmpty, name.count <= 40, name.split(separator: " ").count <= 4 {
                let words = rest[rest.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                html += "<b>\(escape(name)):</b> \(escape(words))"
                return html
            }
        }
        return html + escape(rest)
    }

    static func escape(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

import AppKit
import UniformTypeIdentifiers

/// One explicit conversion. No clipboard observer, web view or external resources.
enum ChatFormatter {
    @MainActor
    static func convert(_ board: NSPasteboard) -> Bool {
        let revision = board.changeCount
        guard let items = board.pasteboardItems, items.count == 1, let item = items.first,
              !item.types.contains(where: { $0 == .fileURL || UTType($0.rawValue)?.conforms(to: .image) == true }),
              let html = item.string(forType: .html), let text = format(html),
              board.changeCount == revision else { return false }
        let output = NSPasteboardItem()
        guard output.setString(text, forType: .string) else { return false }
        board.clearContents()
        return board.writeObjects([output])
    }

    static func format(_ html: String) -> String? {
        // Clipboard fragments often start with a meta tag or several sibling elements.
        guard !html.isEmpty, html.utf8.count <= 1_000_000,
              !html.localizedCaseInsensitiveContains("<!ENTITY") else { return nil }
        let source = "<html><head><meta charset='utf-8'></head><body>" + html + "</body></html>"
        guard let doc = try? XMLDocument(xmlString: source, options: [
            .documentTidyHTML, .nodeLoadExternalEntitiesNever, .nodePreserveWhitespace
        ]), let body = doc.rootElement()?.elements(forName: "body").first else { return nil }
        let text = render(body).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    private static func render(_ node: XMLNode, depth: Int = 0, bold: Bool = false) -> String {
        if node.kind == .text {
            return (node.stringValue ?? "").replacingOccurrences(of: #"[\s\u00a0]+"#, with: " ", options: .regularExpression)
        }
        guard let element = node as? XMLElement else { return "" }
        let tag = element.name?.lowercased() ?? ""
        switch tag {
        case "head", "style", "script", "noscript", "template", "svg", "button", "iframe", "object": return ""
        case "br": return "\n"
        case "pre":
            let code = (element.stringValue ?? "").trimmingCharacters(in: .newlines)
            return code.isEmpty ? "" : "\n\n```\n\(code)\n```\n\n"
        case "table": return table(element)
        case "ul", "ol":
            let start = Int(element.attribute(forName: "start")?.stringValue ?? "") ?? 1
            let rows = element.elements(forName: "li").enumerated().compactMap { index, item -> String? in
                let content = render(item, depth: depth + 1).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !content.isEmpty else { return nil }
                let marker = tag == "ol" ? "\(start &+ index). " : "• "
                return String(repeating: "  ", count: depth) + marker + content
            }
            return "\n" + rows.joined(separator: "\n") + "\n"
        default: break
        }

        let heading = ["h1", "h2", "h3", "h4", "h5", "h6"].contains(tag)
        let strong = tag == "b" || tag == "strong"
        // Coalesce whitespace between blocks without changing whitespace inside code.
        var content = ""
        for child in element.children ?? [] {
            var part = render(child, depth: depth, bold: bold || heading || strong)
            if part.hasPrefix("\n") {
                while content.last == " " { content.removeLast() }
                if child.name != "br", content.last == "\n" {
                    if content.hasSuffix("\n\n") && part.hasPrefix("\n\n") { part.removeFirst() }
                    part.removeFirst()
                }
            } else if content.hasSuffix("\n"), child.kind == .text, part.first == " " {
                part.removeFirst()
            }
            content += part
        }
        let text = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return content }
        if heading { return "\n\n*\(text)*\n\n" }
        if strong && !bold { return "*\(text)*" }
        switch tag {
        case "p": return "\n\n" + text + "\n\n"
        case "div": return "\n" + text + "\n"
        case "i", "em": return "_\(text)_"
        case "s", "del", "strike": return "~\(text)~"
        case "code": return "`\(text)`"
        case "a":
            guard let href = element.attribute(forName: "href")?.stringValue,
                  let url = URL(string: href), ["http", "https"].contains(url.scheme?.lowercased()),
                  url.host != nil, href != text else { return content }
            return "\(text) (\(href))"
        default: return content
        }
    }

    /// Keep a simple rectangular table readable in a monospaced chat block.
    private static func table(_ element: XMLElement) -> String {
        let rows = (try? element.nodes(forXPath: ".//tr")) ?? []
        let cells = rows.map { row in
            (row.children ?? []).filter { $0.name == "td" || $0.name == "th" }.map {
                ($0.stringValue ?? "").split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            }
        }.filter { !$0.isEmpty }
        guard !cells.isEmpty else { return "" }
        var widths: [Int: Int] = [:]
        for row in cells {
            for (i, cell) in row.enumerated() { widths[i] = max(widths[i] ?? 0, min(80, cell.count)) }
        }
        let lines = cells.map { row in
            row.enumerated().map { i, cell in
                let padding = i == row.count - 1 ? 0 : max(0, (widths[i] ?? 0) - cell.count)
                return cell + String(repeating: " ", count: padding)
            }.joined(separator: " | ")
        }
        return "\n\n```\n" + lines.joined(separator: "\n") + "\n```\n\n"
    }
}

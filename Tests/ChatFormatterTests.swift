import AppKit

@main
struct ChatFormatterTests {
    @MainActor static func main() {
        func expect(_ html: String, _ expected: String?, line: UInt = #line) {
            let actual = ChatFormatter.format(html)
            precondition(actual == expected, "Line \(line): got \(String(describing: actual))")
        }

        // Representative selections with the tag structures observed on the Mac.
        expect("""
            <meta charset="utf-8"><h2><span>Mein Vorschlag</span></h2>
            <ul><li><strong><span>Heute:</span></strong><span> Gleich testen.</span></li>
            <li><strong>Morgen:</strong> Gemeinsam prüfen.</li></ul>
            """, "*Mein Vorschlag*\n\n• *Heute:* Gleich testen.\n• *Morgen:* Gemeinsam prüfen.")
        expect("""
            <p>Es geht los.</p><ul><li><p><strong>Start.</strong> Nutze <code>local_job</code>.</p></li>
            <li><p><strong>Ende.</strong> Siehe <code>scripts/check</code>.</p></li></ul><p>Fertig.</p>
            """, "Es geht los.\n\n• *Start.* Nutze `local_job`.\n• *Ende.* Siehe `scripts/check`.\n\nFertig.")
        expect("<h3><b>Stand</b> heute</h3><ul><li><strong>Commit</strong> <code>62d0db69</code></li></ul>",
               "*Stand heute*\n\n• *Commit* `62d0db69`")
        expect("<ol start='3'><li>eins</li><li>zwei<ul><li>drei</li></ul></li></ol>", "3. eins\n4. zwei\n  • drei")
        expect("<p>A &amp; B<br><i>OK</i> <s>weg</s></p>", "A & B\n_OK_ ~weg~")
        expect("<a href='https://example.org/a'>Doku</a>", "Doku (https://example.org/a)")
        expect("<a href='https://example.org'>https://example.org</a>", "https://example.org")
        expect("<a href='file:///tmp/test'>Datei</a>", "Datei")
        expect("<pre><code><span>if</span> a &lt; b {\n    a += 1\n}</code></pre>", "```\nif a < b {\n    a += 1\n}\n```")
        expect("""
            <table><thead><tr><th>App</th><th>Test</th></tr></thead>
            <tbody><tr><td>Codex</td><td>OK</td></tr><tr><td>Mac</td><td>OK</td></tr></tbody></table>
            """, "```\nApp   | Test\nCodex | OK\nMac   | OK\n```")
        expect("<style>p{color:red}</style><script>hidden</script><img src='x'>", nil)
        expect("", nil)

        // Never access the user's clipboard in tests.
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        func put(_ items: [NSPasteboardItem]) {
            board.clearContents()
            precondition(board.writeObjects(items))
        }
        func unchanged() {
            let before = board.changeCount
            precondition(!ChatFormatter.convert(board))
            precondition(board.changeCount == before)
        }
        let rich = NSPasteboardItem()
        rich.setData(Data("<p>Hallo <strong>Welt</strong>!</p>".utf8), forType: .html)
        rich.setString("Hallo Welt!", forType: .string)
        put([rich])
        precondition(ChatFormatter.convert(board))
        precondition(board.string(forType: .string) == "Hallo *Welt*!")
        precondition(board.data(forType: .html) == nil)
        unchanged()
        for type in [NSPasteboard.PasteboardType.png, .tiff, .fileURL] {
            let item = NSPasteboardItem()
            item.setData(Data([1, 2, 3]), forType: type)
            item.setString("<b>Bild</b>", forType: .html)
            put([item])
            unchanged()
        }
        let empty = NSPasteboardItem()
        empty.setString("<p></p>", forType: .html)
        put([empty])
        unchanged()
        print("Chat formatting and isolated clipboard tests passed.")
    }
}

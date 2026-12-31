import Foundation
import Testing
@testable import DCUKit

/// The app and the website share one set of colours and sizes. The stylesheet is where they are decided.
@Suite struct DesignTests {
    /// Every `--bm-name:value` in the light part or the dark part
    func values(dark: Bool) throws -> [String: String] {
        let sheet = try String(contentsOf: repository.appending(path: "esp32/web/design.css"), encoding: .utf8)
        let start = try #require(sheet.range(of: dark ? "@media (prefers-color-scheme:dark){:root{" : ":root{"))
        let block = sheet[start.upperBound...].prefix { $0 != "}" }
        return Dictionary(block.matches(of: #/--bm-([a-z0-9-]+):([^;]+)/#).map { (String($0.1), $0.2.trimmingCharacters(in: .whitespacesAndNewlines)) }) { $1 }
    }

    @Test func coloursMatchTheStylesheet() throws {
        let light = try values(dark: false), dark = try values(dark: true)
        func number(_ text: String?) -> UInt32? {
            guard var hex = text, hex.hasPrefix("#") else { return nil }
            hex.removeFirst()
            if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
            return UInt32(hex, radix: 16)
        }
        #expect(light.count > 60 && dark.count > 50)
        for tone in Design.tones {
            #expect(number(light[tone.name]) == tone.light, "\(tone.name), light")
            #expect(number(dark[tone.name] ?? light[tone.name]) == tone.dark, "\(tone.name), dark")
        }
        #expect(Set(Design.tones.map(\.name)).count == Design.tones.count)
    }

    @Test func sizesMatchTheStylesheet() throws {
        let sheet = try values(dark: false)
        for (name, size) in Design.sizes { #expect(sheet[name] == "\(Int(size))px", "\(name)") }
    }

    /// No raw colours, gradients, glows or glass anywhere else in the app. A shadow only on the graph's pop-up.
    @Test func nothingElseMakesItsOwnColours() throws {
        let folder = repository.appending(path: "mac/Sources/Softkey")
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) where file.pathExtension == "swift" && file.lastPathComponent != "Snapshot.swift" {
            let text = try String(contentsOf: file, encoding: .utf8), name = file.lastPathComponent
            for word in ["Color(red", "Color(white", "Gradient", ".glass", "glassEffect", "(.black", "(.white", "Color.black", "Color.white", ".orange", ".green", ".fontWeight(.medium", "weight: .medium", ".bold"] { #expect(!text.contains(word), "\(name) has \(word)") }
            #expect(text.components(separatedBy: ".shadow(").count - 1 == (name == "Graph.swift" ? 1 : 0), "\(name)")
            for match in text.matches(of: #/0x[0-9a-fA-F]{6}/#) { Issue.record("\(name) has \(match.0)") }
        }
    }

    @Test func wordsCanBeRead() {
        func light(_ hex: UInt32) -> Double {
            let parts = [16, 8, 0].map { shift -> Double in let c = Double(hex >> UInt32(shift) & 255) / 255; return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
            return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]
        }
        func contrast(_ a: UInt32, _ b: UInt32) -> Double { let (x, y) = (light(a), light(b)); return (max(x, y) + 0.05) / (min(x, y) + 0.05) }
        let words = [Design.text1, Design.text2, Design.text3, Design.blueText, Design.goodText, Design.warnText, Design.badText, Design.incomingText, Design.outgoingText]
        for word in words { for ground in [Design.bg, Design.panel] {
            #expect(contrast(word.light, ground.light) >= 4.5 && contrast(word.dark, ground.dark) >= 4.5, "\(word.name) on \(ground.name)")
        } }
        for (word, ground) in [(Design.onSolid, Design.blue), (.init("", 0xffffff, 0xf9fafa), Design.tip), (Design.tipText2, Design.tip), (Design.padMark, Design.padKey), (Design.padInk, Design.padScreen), (Design.text1, Design.blueTint2)] {
            #expect(contrast(word.light, ground.light) >= 4.5 && contrast(word.dark, ground.dark) >= 4.5, "\(word.name) on \(ground.name)")
        }
        for line in [Design.c1, Design.c2, Design.incoming, Design.outgoing] { #expect(contrast(line.light, Design.bg.light) >= 3 && contrast(line.dark, Design.bg.dark) >= 3, "\(line.name)") }
    }
}

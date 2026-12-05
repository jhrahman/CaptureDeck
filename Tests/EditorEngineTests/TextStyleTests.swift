import CoreGraphics
import CoreModels
import Foundation
import Testing
@testable import EditorEngine

private let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
private let W = 320, H = 120

/// Draws `text` in black on white and returns the RGBA bytes (row 0 is the top).
private func render(_ text: String, _ style: AnnotationStyle, width: CGFloat = 300) -> [UInt8] {
    var data = [UInt8](repeating: 255, count: W * H * 4)
    let ctx = CGContext(data: &data, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.translateBy(x: 0, y: CGFloat(H)); ctx.scaleBy(x: 1, y: -1)
    TextRenderer.draw(text, in: CGRect(x: 10, y: 10, width: width, height: 100), style: style, verticallyCentered: false, in: ctx)
    return data
}

private func inkCount(_ d: [UInt8], rows: ClosedRange<Int>, where test: (Int, Int, Int) -> Bool = { r, g, b in r < 140 && g < 140 && b < 140 }) -> Int {
    var n = 0
    for y in rows { for x in 0..<W {
        let i = (y * W + x) * 4
        if test(Int(d[i]), Int(d[i + 1]), Int(d[i + 2])) { n += 1 }
    } }
    return n
}

private func base() -> AnnotationStyle {
    AnnotationStyle(strokeColor: RGBAColor(red: 0, green: 0, blue: 0), fontName: "Helvetica Neue", fontSize: 40)
}

@Suite struct TextStyleTests {
    @Test func oldFilesWithoutTheNewFieldsLookTheSame() throws {
        let json = #"{"strokeColor":{"red":0,"green":0,"blue":0,"alpha":1},"fontSize":30,"bold":true}"#
        let style = try JSONDecoder().decode(AnnotationStyle.self, from: Data(json.utf8))
        #expect(!style.underline && !style.strikethrough && !style.textShadow)
        #expect(style.textOutlineWidth == 0 && style.lineSpacing == 0 && style.letterSpacing == 0)
        #expect(style.bold && style.fontSize == 30)
    }

    @Test func newFieldsSurviveSaving() throws {
        var style = base()
        style.underline = true; style.strikethrough = true; style.textShadow = true
        style.textOutlineWidth = 3; style.textOutlineColor = RGBAColor(red: 1, green: 0, blue: 0)
        style.lineSpacing = 6; style.letterSpacing = 2
        let back = try JSONDecoder().decode(AnnotationStyle.self, from: JSONEncoder().encode(style))
        #expect(back == style)
    }

    @Test func nonsenseValuesAreClamped() {
        let style = AnnotationStyle(strokeColor: .black, textOutlineWidth: .nan, lineSpacing: 9999, letterSpacing: -9999)
        #expect(style.textOutlineWidth == 0 && style.lineSpacing == 200 && style.letterSpacing == -20)
    }

    @Test func underlineAddsInkBelowTheLettersOnly() {
        // "HHHH" has no descenders, so ink under the baseline can only be the underline.
        var plain = base(); plain.underline = false
        var under = base(); under.underline = true
        let a = render("HHHH", plain), b = render("HHHH", under)
        let below = 49...58                       // the letters end at y 47; an underline sits just under them
        #expect(inkCount(a, rows: below) == 0)
        #expect(inkCount(b, rows: below) > 40, "an underline spans the word")
        #expect(inkCount(a, rows: 14...47) == inkCount(b, rows: 14...47), "the letters themselves do not change")
    }

    @Test func strikethroughCrossesTheMiddleOfTheLetters() {
        var plain = base(), struck = base()
        struck.strikethrough = true
        let a = render("IIII", plain), b = render("IIII", struck)
        #expect(inkCount(b, rows: 14...70) > inkCount(a, rows: 14...70) + 40, "a bar joins the four thin letters")
    }

    @Test func outlineIsDrawnInItsOwnColor() {
        var style = base()
        style.strokeColor = RGBAColor(red: 1, green: 1, blue: 1)
        style.textOutlineWidth = 3; style.textOutlineColor = RGBAColor(red: 1, green: 0, blue: 0)
        let red = inkCount(render("HHH", style), rows: 0...(H - 1)) { r, g, b in r > 180 && g < 90 && b < 90 }
        #expect(red > 150, "a red outline around white letters")
        style.textOutlineWidth = 0
        #expect(inkCount(render("HHH", style), rows: 0...(H - 1)) { r, g, b in r > 180 && g < 90 && b < 90 } == 0)
    }

    @Test func shadowFallsBelowAndToTheRight() {
        var style = base(); style.fontSize = 40
        var shadowed = style; shadowed.textShadow = true
        let plain = render("HI", style), shaded = render("HI", shadowed)
        let soft: (Int, Int, Int) -> Bool = { r, g, b in r < 245 && r > 100 && abs(r - g) < 6 && abs(g - b) < 6 }
        // The letters span y 20...47. Under them (y 48...56) only a shadow can leave grey; above them (y 8...18) nothing should.
        #expect(inkCount(plain, rows: 49...56, where: soft) == 0)
        #expect(inkCount(shaded, rows: 49...56, where: soft) > 30, "grey under the letters")
        #expect(inkCount(shaded, rows: 8...17, where: soft) < 5, "next to nothing above them (the blur edge may reach a pixel or two)")
    }

    @Test func spacingChangesTheLayout() {
        let text = "Hello\nWorld"
        let plain = base()
        var lines = base(); lines.lineSpacing = 20
        var letters = base(); letters.letterSpacing = 8
        let h0 = TextRenderer.suggestedSize(of: text, style: plain, width: 400)
        #expect(TextRenderer.suggestedSize(of: text, style: lines, width: 400).height > h0.height + 15)
        #expect(TextRenderer.suggestedSize(of: "Hello", style: letters, width: 400).width > TextRenderer.suggestedSize(of: "Hello", style: plain, width: 400).width + 25)
    }

    @Test func textBoxGrowsWithSpacingSoNothingIsClipped() {
        var lines = base(); lines.lineSpacing = 30
        let tight = TextShape.fittingRect(origin: .zero, width: 300, text: "a\nb\nc", style: base())
        let loose = TextShape.fittingRect(origin: .zero, width: 300, text: "a\nb\nc", style: lines)
        #expect(loose.height > tight.height + 50)
    }

    @Test func installedFontsListIsUsable() {
        #expect(TextFonts.installed.count > 10)
        #expect(!TextFonts.installed.contains { $0.hasPrefix(".") })
        let menu = TextFonts.menu(including: "Some Missing Font")
        #expect(menu.others.first == "Some Missing Font")
        #expect(Set(menu.pinned).isDisjoint(with: menu.others))
        #expect(TextFonts.menu(including: "Helvetica Neue").pinned.contains("Helvetica Neue"))
    }
}

import SwiftUI

nonisolated private struct SVGPathParser {
    private let characters: [Character]
    private var index = 0
    private var command: Character = " "
    private var currentPoint = CGPoint.zero

    init(_ data: String) {
        characters = Array(data)
    }

    mutating func append(to path: inout Path) {
        while true {
            skipSeparators()
            guard index < characters.count else { return }
            if characters[index].isLetter {
                command = characters[index]
                index += 1
            }
            guard appendCommand(to: &path) else { return }
        }
    }

    private mutating func appendCommand(to path: inout Path) -> Bool {
        switch command {
        case "M": return appendMove(to: &path)
        case "L": return appendLine(to: &path)
        case "H": return appendHorizontalLine(to: &path)
        case "V": return appendVerticalLine(to: &path)
        case "C": return appendCurve(to: &path)
        default:
            return false
        }
    }

    private mutating func appendMove(to path: inout Path) -> Bool {
        guard let point = point() else { return false }
        path.move(to: point)
        currentPoint = point
        command = "L"
        return true
    }

    private mutating func appendLine(to path: inout Path) -> Bool {
        guard let point = point() else { return false }
        path.addLine(to: point)
        currentPoint = point
        return true
    }

    private mutating func appendHorizontalLine(to path: inout Path) -> Bool {
        guard let x = number() else { return false }
        currentPoint = CGPoint(x: x, y: currentPoint.y)
        path.addLine(to: currentPoint)
        return true
    }

    private mutating func appendVerticalLine(to path: inout Path) -> Bool {
        guard let y = number() else { return false }
        currentPoint = CGPoint(x: currentPoint.x, y: y)
        path.addLine(to: currentPoint)
        return true
    }

    private mutating func appendCurve(to path: inout Path) -> Bool {
        guard let control1 = point(), let control2 = point(), let point = point() else { return false }
        path.addCurve(to: point, control1: control1, control2: control2)
        currentPoint = point
        return true
    }

    private mutating func skipSeparators() {
        while index < characters.count,
              characters[index] == " " || characters[index] == "," {
            index += 1
        }
    }

    private mutating func number() -> CGFloat? {
        skipSeparators()
        let start = index
        if index < characters.count,
           characters[index] == "-" || characters[index] == "+" {
            index += 1
        }
        var seenDot = false
        var seenDigit = false
        while index < characters.count {
            let character = characters[index]
            if character == "." {
                if seenDot { break }
                seenDot = true
            } else if character >= "0", character <= "9" {
                seenDigit = true
            } else {
                break
            }
            index += 1
        }
        guard seenDigit else {
            index = start
            return nil
        }
        var text = String(characters[start..<index])
        if text.hasPrefix(".") { text = "0" + text }
        if text.hasPrefix("-.") { text = "-0" + text.dropFirst() }
        guard let value = Double(text) else {
            index = start
            return nil
        }
        return CGFloat(value)
    }

    private mutating func point() -> CGPoint? {
        guard let x = number(), let y = number() else { return nil }
        return CGPoint(x: x, y: y)
    }
}

nonisolated extension Path {
    init(svgPathData data: String) {
        self.init()
        var parser = SVGPathParser(data)
        parser.append(to: &self)
    }
}

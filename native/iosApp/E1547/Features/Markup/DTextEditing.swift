import Foundation

enum DTextEditing {
    struct Result: Equatable { let text: String; let cursorUTF16: Int }
    static func boundedSelection(_ selection: NSRange, in text: String) -> NSRange {
        let count = text.utf16.count
        let start = selection.location == NSNotFound ? count : min(max(selection.location, 0), count)
        return NSRange(location: start, length: min(max(selection.length, 0), count - start))
    }
    static func formattingSelection(_ selection: NSRange, in text: String) -> NSRange {
        let range = boundedSelection(selection, in: text)
        let value = text as NSString
        if range.length > 0 { return value.rangeOfComposedCharacterSequences(for: range) }
        guard range.location < value.length else { return range }
        // An old or programmatic UTF-16 offset may fall inside an emoji or a
        // combining sequence. Formatting must never split that character.
        return NSRange(location: value.rangeOfComposedCharacterSequence(at: range.location).location, length: 0)
    }
    static func enclose(_ text: String, selection: NSRange, opening: String, closing: String, emptyText: String = "") -> Result {
        let value = text as NSString
        let range = formattingSelection(selection, in: text)
        let start = range.location
        let end = start + range.length
        let selected = start == end ? emptyText : value.substring(with: NSRange(location: start, length: end - start))
        let prefix = value.substring(to: start) + opening + selected
        return Result(text: prefix + closing + value.substring(from: end), cursorUTF16: prefix.utf16.count)
    }
}

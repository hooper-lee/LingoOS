import Foundation

/// AX ranges are UTF-16 offsets. A replacement keeps every unselected character intact.
struct WriteBackPlan {
    let range: NSRange
    let payload: String
    let expectedValue: String

    init(original: String, selectedText: String?, selection: CFRange?, text: String, mode: WriteBackSession.Mode) throws {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Self.failure("译文为空，未写入。") }
        let value = original as NSString
        let range: NSRange
        if mode == .replaceInput {
            range = NSRange(location: 0, length: value.length)
        } else {
            guard let selection, selection.location >= 0, selection.length > 0,
                  selection.location <= value.length, selection.length <= value.length - selection.location else {
                throw Self.failure("原文字选区已丢失，请重新选中文字后再替换。")
            }
            let selected = NSRange(location: selection.location, length: selection.length)
            guard let selectedText, !selectedText.isEmpty, value.substring(with: selected) == selectedText else {
                throw Self.failure("选区范围与原文不一致，未写入。请重新选中文字。")
            }
            range = mode == .insertAfterSelection ? NSRange(location: NSMaxRange(selected), length: 0) : selected
        }
        self.range = range
        payload = mode == .insertAfterSelection ? "\n" + text : text
        expectedValue = value.replacingCharacters(in: range, with: payload)
    }

    func matches(range observed: CFRange?, selectedText: String?, original: String) -> Bool {
        guard let observed, observed.location == range.location, observed.length == range.length else { return false }
        return range.length == 0 || selectedText == (original as NSString).substring(with: range)
    }

    private static func failure(_ message: String) -> Error { CaptureError.providerUnavailable(message) }
}

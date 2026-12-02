import Foundation

/// A deliberately narrow test of the exact written form taught by the app,
/// not an automated semantic translation judge. Accent marks matter; case,
/// whitespace and terminal sentence punctuation are not assessed.
enum NativeWrittenRecall {
    static func normalise(_ value: String) -> String {
        var cleaned = value.precomposedStringWithCanonicalMapping
            .lowercased(with: Locale(identifier: "pl_PL"))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        while let last = cleaned.last, ".!?".contains(last) { cleaned.removeLast() }
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func usable(_ value: String) -> Bool {
        (1...160).contains(value.count) &&
            normalise(value).contains(where: { $0.isLetter || $0.isNumber })
    }

    static func matches(_ value: String, taught: String) -> Bool {
        usable(value) && usable(taught) && normalise(value) == normalise(taught)
    }

    static func formsByMeaning(lessons: [Lesson]) -> [String: Set<String>] {
        var forms = [String: Set<String>]()
        for item in lessons.filter({ $0.kind == "vocabulary" }).flatMap(\.items) {
            let meaning = normalise(item.english), form = normalise(item.polish)
            if !meaning.isEmpty && !form.isEmpty {
                forms[meaning, default: []].insert(form)
            }
        }
        return forms
    }

    static func eligible(_ item: LessonItem, forms: [String: Set<String>]) -> Bool {
        let form = normalise(item.polish), meaning = normalise(item.english)
        // Initial written practice covers compact source forms only. Avoid
        // slash-delimited alternatives, long sentences and open-ended glosses.
        return usable(item.polish) && usable(item.english) &&
            form.split(separator: " ").count <= 2 &&
            !item.polish.contains("/") && !item.english.contains("/") &&
            forms[meaning] == Set([form])
    }
}

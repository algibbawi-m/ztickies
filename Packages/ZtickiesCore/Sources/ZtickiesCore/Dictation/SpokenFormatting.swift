import Foundation

/// Plain text shared by every dictation destination. Interpret commands after the engine settles on its
/// final wording, so an interim guess or a command split across speech segments cannot edit a note twice.
public enum SpokenFormatting {
    public static func format(_ transcript: String) -> String {
        let punctuated = formatBreaks(in: transcript)
        return punctuated.components(separatedBy: "\n").map(formatList).joined(separator: "\n")
    }

    /// What a paper shows while the words are still coming: the formatting the save will apply, split into the
    /// settled words and the guess. Display only. The saved text is always `format` of the finished transcript,
    /// so a guess that the engine later changes never reaches a note. The settled part is what the settled
    /// words already fix; a command still half in the guess shows in the guess's ink until it settles.
    public static func live(confirmed: String, provisional: String) -> (confirmed: String, provisional: String) {
        let whole = format(confirmed + DictationText.separator(between: confirmed, and: provisional) + provisional)
        var settled = whole.commonPrefix(with: format(confirmed))
        while let last = settled.last, last == " " || last == "\t" { settled.removeLast() }
        // The views put their own space between the two inks (`DictationText.separator`).
        let guess = whole.dropFirst(settled.count).drop(while: { $0 == " " || $0 == "\t" })
        return (settled, String(guess))
    }

    private static let horizontal = CharacterSet.whitespaces
    private static let afterCommand = CharacterSet(charactersIn: " \t.,;:!?")

    /// Ignore punctuation the recognizer attached to a spoken command. The point in ".5" is part of the value.
    private static func skipSeparators(in text: String, from start: String.Index,
                                       separators: CharacterSet) -> String.Index {
        var index = start
        while index < text.endIndex, text[index].unicodeScalars.allSatisfy(separators.contains),
              !DictationText.startsWithDecimalFraction(text[index...]) {
            index = text.index(after: index)
        }
        return index
    }

    private static let nounIntroducers: Set<String> = [
        "a", "an", "the", "another", "each", "every", "this", "that", "my", "our", "your", "its",
        "word", "words", "phrase", "say", "says", "said", "called", "named", "literal"
    ]
    private static func followsNounIntroducer(_ before: Substring) -> Bool {
        nounIntroducers.contains(wordBefore(before))
    }
    private static func wordBefore(_ before: Substring) -> String {
        let preceding = before.reversed().drop(while: { $0 == " " || $0 == "\t" })
        return String(preceding.prefix(while: \.isLetter).reversed()).lowercased()
    }

    /// In clinical speech a "new line" is an IV or central line: "placed new line", "new line placement".
    private static let lineVerbs: Set<String> = [
        "placed", "place", "placing", "needs", "need", "needed", "requires", "require", "required", "insert",
        "inserted", "inserting", "discussed", "discuss", "got", "get", "gets", "has", "have", "had", "want", "wants",
        "wanted", "for", "of", "with", "without", "via"
    ]

    /// "new line" breaks the line, unless the words around it name a line put in a patient.
    private static func isNewLineCommand(_ range: Range<String.Index>, in text: String) -> Bool {
        let followers = /\h*(?:placement|placed|inserted|insertion|infection|site|access|(?:was|is|will\h+be|to\h+be)\h+(?:placed|inserted|needed|required|removed|changed))\b/.ignoresCase()
        return isCommand(range, in: text) && !lineVerbs.contains(wordBefore(text[..<range.lowerBound])) &&
            text[range.upperBound...].prefixMatch(of: followers) == nil
    }

    /// "a full stop", "the words question mark", quoted names and hyphenated compounds are ordinary prose.
    private static func isCommand(_ range: Range<String.Index>, in text: String) -> Bool {
        let before = text[..<range.lowerBound], after = text[range.upperBound...]
        return !followsNounIntroducer(before) &&
            before.last.map({ "\"“‘-".contains($0) }) != true &&
            after.first.map({ "\"”’-".contains($0) }) != true
    }

    private static func formatBreaks(in text: String) -> String {
        let breaks = /\b(full\h+stop|new\h+paragraph|question\h+mark|exclamation\h+(?:mark|point)|comma)\b/.ignoresCase()
        var result = ""
        var cursor = text.startIndex
        var capitalize = false
        for match in text.matches(of: breaks) where isCommand(match.range, in: text) {
            let chunk = String(text[cursor..<match.range.lowerBound])
            result += capitalize ? sentenceStart(chunk) : chunk
            let name = match.1.lowercased()
            // A spoken mark replaces the period or comma the recognizer guessed in its place.
            let replaced = name.hasPrefix("full") || name.hasPrefix("new") ? " \t,;:" : " \t,;:."
            while let last = result.last, replaced.contains(last) { result.removeLast() }
            let mark: Character? = name.hasPrefix("full") ? "." : name.hasPrefix("question") ? "?" :
                name.hasPrefix("exclamation") ? "!" : name == "comma" ? "," : nil
            if let mark {
                if result.last != mark { result.append(mark) }
            } else {
                result += "\n\n"
            }
            cursor = skipSeparators(in: text, from: match.range.upperBound, separators: afterCommand)
            if let last = result.last, ".?!,".contains(last), cursor < text.endIndex, !text[cursor].isNewline {
                result += " "
            }
            capitalize = mark != ","
        }
        let rest = String(text[cursor...])
        return result + (capitalize ? sentenceStart(rest) : rest)
    }

    /// Keep the model's spelling for names such as iPhone and eGFR.
    private static func sentenceStart(_ words: String) -> String {
        guard let first = words.first, first.isLowercase, words.dropFirst().first?.isUppercase != true else {
            return words
        }
        return first.uppercased() + words.dropFirst()
    }

    private static let ordinals = ["first", "second", "third", "fourth", "fifth", "sixth", "seventh",
                                   "eighth", "ninth", "tenth"]
    private static let itemEdges = CharacterSet(charactersIn: " \t,;:")
    private static let afterCue = CharacterSet(charactersIn: " \t,;:.)")

    private static func firstCommand<Output>(of regex: Regex<Output>, in text: String) -> Regex<Output>.Match? {
        text.matches(of: regex).first { isCommand($0.range, in: text) }
    }

    /// One paragraph of the transcript. "new line" breaks the line, except inside a spoken list, where it
    /// starts the next item. "end list" closes a spoken list and means nothing outside one.
    private static func formatList(_ line: String) -> String {
        let listCommand = /\b(?:make\h+a\h+(?:(check\h*list|to(?:-|\h*)do\h+list)|(numbered\h+list)|(bullet(?:ed)?\h+list)|list)|(new\h+list))\b(?:\h+of\b)?/.ignoresCase()
        let command = line.matches(of: listCommand).first { match in
            let intro = line[..<match.range.lowerBound].trimmingCharacters(in: horizontal)
            return intro.isEmpty || intro.last.map { ".!?".contains($0) } == true
        }
        if let newLine = line.matches(of: /\bnew\h*line\b/.ignoresCase()).first(where: { isNewLineCommand($0.range, in: line) }),
           command.map({ newLine.range.lowerBound < $0.range.lowerBound }) ?? true {
            var head = String(line[..<newLine.range.lowerBound])
            while let last = head.last, " \t,;:".contains(last) { head.removeLast() }
            let next = skipSeparators(in: line, from: newLine.range.upperBound, separators: afterCommand)
            let tail = String(line[next...])
            return implicitList(in: head) + "\n" +
                (tail.isEmpty ? "" : formatList(sentenceStart(tail)))
        }
        guard let command else { return implicitList(in: line) }

        let explicitBullet = command.3 != nil || command.4 != nil
        let kind: ListKind? = command.1 != nil ? .checkbox : command.2 != nil ? .number : explicitBullet ? .bullet : nil
        let start = skipSeparators(in: line, from: command.range.upperBound, separators: afterCommand)
        var body = String(line[start...]), rest = ""
        if let end = firstCommand(of: /\bend\h+(?:of\h+)?list\b/.ignoresCase(), in: body) {
            let next = skipSeparators(in: body, from: end.range.upperBound, separators: afterCommand)
            rest = String(body[next...])
            body = String(body[..<end.range.lowerBound])
        }
        while let last = body.last, " \t,;:".contains(last) { body.removeLast() }
        // "make a list of differentials: ACS, PE": the words up to the colon name the list, on a line of their own.
        var heading = ""
        if line[command.range].lowercased().hasSuffix("of"), let colon = body.firstIndex(of: ":"),
           !body[..<colon].contains(","), !body[..<colon].trimmingCharacters(in: horizontal).isEmpty {
            heading = sentenceStart(body[..<colon].trimmingCharacters(in: horizontal)) + ":\n"
            body = body[body.index(after: colon)...].trimmingCharacters(in: horizontal)
        }
        guard !body.isEmpty else { return line }

        let items = markedItems(in: body, explicit: true, kind: kind) ?? namedItems(in: body, kind: kind)
        guard let items else { return line }
        let intro = line[..<command.range.lowerBound].trimmingCharacters(in: horizontal)
        return (intro.isEmpty ? "" : intro + "\n") + heading + items +
            (rest.isEmpty ? "" : "\n" + formatList(sentenceStart(rest)))
    }

    private static let ordinaryFirstPhrases: Set<String> = [
        "line", "degree", "time", "dose", "day", "week", "month", "year", "episode", "generation",
        "trimester", "step", "pass", "choice", "attempt", "visit", "look", "name", "half", "one", "thing", "of", "and"
    ]

    private static func implicitList(in line: String) -> String {
        if let strict = markedItems(in: line, explicit: false, kind: nil) { return strict }
        // The recognizer sometimes misses this first comma. Keep every later clause and ordinal check.
        guard let opening = line.prefixMatch(of: /^(first)\h+(\p{L}+)\b/.ignoresCase()),
              !ordinaryFirstPhrases.contains(opening.2.lowercased()) else { return line }
        var punctuated = line
        punctuated.insert(",", at: opening.1.endIndex)
        return markedItems(in: punctuated, explicit: false, kind: nil) ?? line
    }

    /// Once an explicit list starts, markers may be spoken without a pause. With no command, require
    /// punctuated, consecutive ordinal cues at clause boundaries ("First, ... Second, ..."). A spoken kind
    /// ("make a checklist") sets the markers, so every cue only separates items.
    private static func markedItems(in body: String, explicit: Bool, kind: ListKind?) -> String? {
        let itemCue = /\b(bullet\h+point|next\h+item|new\h*line|first|second|third|fourth|fifth|sixth|seventh|eighth|ninth|tenth|\d{1,2}(?:st|nd|rd|th)|\d{1,2}(?=[.)](?:\h|$)))\b(?![-’'])/.ignoresCase()
        var items: [String] = []
        var start = body.startIndex
        var numbered: Bool?
        for cue in body.matches(of: itemCue) {
            let name = cue.1.lowercased()
            let number = ordinals.firstIndex(of: name).map { $0 + 1 } ?? Int(name.prefix(while: \.isNumber))
            let before = String(body[start..<cue.range.lowerBound])
            guard !followsNounIntroducer(body[..<cue.range.lowerBound]) else { continue }
            if number != nil {
                guard kind != nil || numbered != false, number == items.count + (numbered == nil ? 1 : 2) else { continue }
                // In "record 1.2. Second, ..." the 2 belongs to the measurement. A numeric
                // marker inside a line starts a fresh clause, including after a spoken pause.
                if name.first?.isNumber == true, !before.isEmpty {
                    guard before.last?.isWhitespace == true,
                          before.trimmingCharacters(in: horizontal).last.map({ ".,;:!?".contains($0) }) == true
                    else { continue }
                }
                if !explicit {
                    guard body[cue.range.upperBound...].first.map({ ",.)".contains($0) }) == true,
                          before.isEmpty || before.trimmingCharacters(in: horizontal).last.map({ ".,;:!?".contains($0) }) == true
                    else { continue }
                }
            } else if name.hasPrefix("new") {
                guard explicit, isNewLineCommand(cue.range, in: body) else { continue }
            } else {
                guard kind != nil || numbered != true,
                      explicit || name.hasPrefix("bullet") || numbered == false else { continue }
            }
            let item = before.trimmingCharacters(in: itemEdges)
            if numbered == nil, !item.isEmpty, number != nil || !explicit { return nil }
            if !item.isEmpty { items.append(item) }
            if numbered == nil { numbered = number != nil }
            start = skipSeparators(in: body, from: cue.range.upperBound, separators: afterCue)
        }
        guard let numbered else { return nil }
        let last = String(body[start...]).trimmingCharacters(in: horizontal)
        guard !last.isEmpty else { return nil }
        items.append(last)
        guard items.count >= 2 || explicit && !numbered else { return nil }
        return listLines(items, kind: kind ?? (numbered ? .number : .bullet))
    }

    /// A comma-separated enumeration after "make a list". Keep thousands separators, decimals and compound
    /// items ("tea and coffee, next item ...") together. An unmarked sentence stays as dictated.
    private static func namedItems(in body: String, kind: ListKind?) -> String? {
        var parts = body.components(separatedBy: ", ")
        guard parts.count >= 2, let tail = parts.popLast() else { return nil }
        if tail.lowercased().hasPrefix("and ") {
            parts.append(String(tail.dropFirst(4)))
        } else if let and = tail.range(of: " and ", options: [.caseInsensitive, .backwards]),
                  !endsInNumber(tail[..<and.lowerBound]) {
            parts.append(String(tail[..<and.lowerBound]))
            parts.append(String(tail[and.upperBound...]))
        } else {
            parts.append(tail)
        }
        let items = parts.map { $0.trimmingCharacters(in: horizontal) }
        guard items.allSatisfy({ !$0.isEmpty && !$0.lowercased().hasPrefix("not ") }) else { return nil }
        return listLines(items, kind: kind ?? .bullet)
    }

    private static let numberWords = Set("""
        zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen
        sixteen seventeen eighteen nineteen twenty thirty forty fifty sixty seventy eighty ninety
        hundred thousand million billion trillion
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    private static func endsInNumber(_ text: Substring) -> Bool {
        let last = text.split(whereSeparator: { $0.isWhitespace || $0 == "-" }).last
        return last?.last?.isNumber == true || last.map { numberWords.contains($0.lowercased()) } == true
    }

    private static func listLines(_ items: [String], kind: ListKind) -> String {
        items.enumerated().map { index, item in
            let marker: ListMarker = switch kind {
            case .number: .number(index + 1)
            case .bullet: .bullet
            case .checkbox: .unchecked
            }
            return marker.text + listItem(item)
        }.joined(separator: "\n")
    }

    /// An item reads as a line, not a sentence: it starts with a capital and drops its one closing period.
    /// An item of several sentences keeps its punctuation.
    private static func listItem(_ item: String) -> String {
        var line = sentenceStart(item)
        if line.hasSuffix("."), !line.dropLast().hasSuffix("."),
           ![". ", "? ", "! "].contains(where: line.contains) {
            line.removeLast()
        }
        return line
    }
}

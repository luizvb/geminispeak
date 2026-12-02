import Foundation

/// Splits long selections cleanly on paragraph, sentence, or word boundaries
/// so Gemini TTS can stream long documents without hitting output limits.
public enum TextChunker {
    public static func chunk(_ rawText: String, maxCharacters: Int = 1800) -> [String] {
        let normalized = rawText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !normalized.isEmpty else { return [] }
        guard maxCharacters > 0, normalized.count > maxCharacters else {
            return [normalized]
        }

        let paragraphs = normalized
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var chunks: [String] = []
        var current = ""

        for paragraph in paragraphs {
            if paragraph.count <= maxCharacters {
                if current.isEmpty {
                    current = paragraph
                } else if current.count + 2 + paragraph.count <= maxCharacters {
                    current += "\n\n" + paragraph
                } else {
                    chunks.append(current)
                    current = paragraph
                }
            } else {
                if !current.isEmpty {
                    chunks.append(current)
                    current = ""
                }
                let sentenceChunks = splitLongBlock(paragraph, maxCharacters: maxCharacters)
                chunks.append(contentsOf: sentenceChunks)
            }
        }

        if !current.isEmpty {
            chunks.append(current)
        }

        return chunks
    }

    private static func splitLongBlock(_ text: String, maxCharacters: Int) -> [String] {
        var sentences: [String] = []
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .bySentences) { substring, _, _, _ in
            if let s = substring?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                sentences.append(s)
            }
        }

        if sentences.isEmpty {
            sentences = [text]
        }

        var result: [String] = []
        var buffer = ""

        for sentence in sentences {
            if sentence.count <= maxCharacters {
                if buffer.isEmpty {
                    buffer = sentence
                } else if buffer.count + 1 + sentence.count <= maxCharacters {
                    buffer += " " + sentence
                } else {
                    result.append(buffer)
                    buffer = sentence
                }
            } else {
                if !buffer.isEmpty {
                    result.append(buffer)
                    buffer = ""
                }
                result.append(contentsOf: splitByWords(sentence, maxCharacters: maxCharacters))
            }
        }

        if !buffer.isEmpty {
            result.append(buffer)
        }

        return result
    }

    private static func splitByWords(_ text: String, maxCharacters: Int) -> [String] {
        let words = text.split(whereSeparator: { $0.isWhitespace })
        var result: [String] = []
        var buffer = ""

        for wordSub in words {
            let word = String(wordSub)
            if word.count > maxCharacters {
                if !buffer.isEmpty {
                    result.append(buffer)
                    buffer = ""
                }
                var index = word.startIndex
                while index < word.endIndex {
                    let end = word.index(index, offsetBy: maxCharacters, limitedBy: word.endIndex) ?? word.endIndex
                    result.append(String(word[index..<end]))
                    index = end
                }
            } else if buffer.isEmpty {
                buffer = word
            } else if buffer.count + 1 + word.count <= maxCharacters {
                buffer += " " + word
            } else {
                result.append(buffer)
                buffer = word
            }
        }

        if !buffer.isEmpty {
            result.append(buffer)
        }

        return result
    }
}

import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(correctable: true)
struct TrailingWhitespaceRule: Rule {
    var configuration = TrailingWhitespaceConfiguration()

    static let description = RuleDescription(
        identifier: "trailing_whitespace",
        name: "Trailing Whitespace",
        description: "Lines should not have trailing whitespace",
        kind: .style,
        nonTriggeringExamples: #examples([
            "let name: String\n", "//\n", "// \n",
            "let name: String //\n", "let name: String // \n",
            "let stringWithSpace = \"hello \"\n",
            "let multiline = \"\"\"\n    line with spaces    \n    \"\"\"   \n"
                .asExample(configuration: ["ignores_literals": true]),
        ]),
        triggeringExamples: #examples([
            "let name: String↓ \n", "/* */ let name: String↓ \n",
            "let codeWithSpace = 123↓    \n"
                .asExample(configuration: ["ignores_literals": true], testWrappingInComment: false),
        ]),
        corrections: #corrections([
            "let name: String↓ \n": "let name: String\n",
            "/* */ let name: String↓ \n": "/* */ let name: String\n",
        ])
    )
}

private extension TrailingWhitespaceRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        // Pre-computed comment information for performance
        private var linesFullyCoveredByBlockComments = Set<Int>()
        private var linesEndingWithComment = Set<Int>()

        // Pre-computed string literal information for performance
        private var stringLiteralLines = Set<Int>()

        override func visit(_ node: SourceFileSyntax) -> SyntaxVisitorContinueKind {
            // Pre-compute all comment information in a single pass if needed
            if configuration.ignoresComments {
                precomputeCommentInformation(node)
            }

            // Pre-compute string literal information if needed
            if configuration.ignoresLiterals {
                precomputeStringLiteralInformation(node)
            }

            // Process each line for trailing whitespace violations
            for lineContents in file.lines {
                let line = lineContents.content
                let lineNumber = lineContents.index // 1-based

                // Calculate trailing whitespace info
                guard let trailingWhitespaceInfo = line.trailingWhitespaceInfo() else {
                    continue // No trailing whitespace
                }

                if shouldIgnoreLine(line, number: lineNumber) { continue }

                // Calculate violation position
                let lineStartPos = locationConverter.position(ofLine: lineNumber, column: 1)
                let violationStartOffset = line.utf8.count - trailingWhitespaceInfo.byteLength
                let violationPosition = lineStartPos.advanced(by: violationStartOffset)

                let correctionEnd = lineStartPos.advanced(by: line.utf8.count)

                violations.append(ReasonedRuleViolation(
                    position: violationPosition,
                    correction: .init(start: violationPosition, end: correctionEnd, replacement: "")
                ))
            }
            return .skipChildren
        }

        private func shouldIgnoreLine(_ line: String, number: Int) -> Bool {
            if configuration.ignoresEmptyLines, line.trimmingCharacters(in: .whitespaces).isEmpty { return true }
            if configuration.ignoresComments,
               linesFullyCoveredByBlockComments.contains(number) || linesEndingWithComment.contains(number) {
                   return true
               }
            return configuration.ignoresLiterals && stringLiteralLines.contains(number)
        }

        /// Pre-computes all comment information in a single pass for better performance
        private func precomputeCommentInformation(_ node: SourceFileSyntax) {
            // First, collect block comment information
            collectLinesFullyCoveredByBlockComments(node)

            // Then, collect line comment ranges and determine which lines end with comments
            let lineCommentRanges = collectLineCommentRanges(from: node)
            determineLineEndingComments(using: lineCommentRanges)
        }

        /// Pre-computes string literal information in a single pass for better performance
        private func precomputeStringLiteralInformation(_ node: SourceFileSyntax) {
            // Collects line numbers that contain multiline string literals
            let stringLiteralVisitor = MultilineStringLiteralVisitor(locationConverter: locationConverter)
            stringLiteralLines = stringLiteralVisitor.walk(tree: node, handler: \.linesSpanned)
        }

        /// Collects ranges of line comments organized by line number
        private func collectLineCommentRanges(from node: SourceFileSyntax) -> [Int: [Range<AbsolutePosition>]] {
            var lineCommentRanges: [Int: [Range<AbsolutePosition>]] = [:]

            for token in node.tokens(viewMode: .sourceAccurate) {
                // Process leading trivia
                var currentPos = token.position
                for piece in token.leadingTrivia {
                    let pieceStart = currentPos
                    currentPos += piece.sourceLength

                    if piece.isComment, !piece.isBlockComment {
                        let pieceStartLine = locationConverter.location(for: pieceStart).line
                        lineCommentRanges[pieceStartLine, default: []].append(pieceStart..<currentPos)
                    }
                }

                // Process trailing trivia
                currentPos = token.endPositionBeforeTrailingTrivia
                for piece in token.trailingTrivia {
                    let pieceStart = currentPos
                    currentPos += piece.sourceLength

                    if piece.isComment, !piece.isBlockComment {
                        let pieceStartLine = locationConverter.location(for: pieceStart).line
                        lineCommentRanges[pieceStartLine, default: []].append(pieceStart..<currentPos)
                    }
                }
            }

            return lineCommentRanges
        }

        /// Determines which lines end with comments based on line comment ranges
        private func determineLineEndingComments(using lineCommentRanges: [Int: [Range<AbsolutePosition>]]) {
            for lineNumber in 1...file.lines.count {
                let line = file.lines[lineNumber - 1].content

                // Skip if no trailing whitespace
                guard let trailingWhitespaceInfo = line.trailingWhitespaceInfo() else {
                    continue
                }

                // Get the effective content (before trailing whitespace)
                let effectiveContent = getEffectiveContent(from: line, removing: trailingWhitespaceInfo)

                // Check if the effective content ends with a comment
                if checkIfContentEndsWithComment(
                    effectiveContent,
                    lineNumber: lineNumber,
                    lineCommentRanges: lineCommentRanges
                ) {
                    linesEndingWithComment.insert(lineNumber)
                }
            }
        }

        /// Gets the content of a line before its trailing whitespace
        private func getEffectiveContent(
            from line: String,
            removing trailingWhitespaceInfo: TrailingWhitespaceInfo
        ) -> String {
            if trailingWhitespaceInfo.characterCount > 0, line.count >= trailingWhitespaceInfo.characterCount {
                return String(line.prefix(line.count - trailingWhitespaceInfo.characterCount))
            }
            return ""
        }

        /// Checks if the given content ends with a comment
        private func checkIfContentEndsWithComment(
            _ effectiveContent: String,
            lineNumber: Int,
            lineCommentRanges: [Int: [Range<AbsolutePosition>]]
        ) -> Bool {
            guard !effectiveContent.isEmpty,
                  let lastNonWhitespaceIdx = effectiveContent.lastIndex(where: { !$0.isWhitespace }) else {
                return false
            }

            // Calculate the byte position of the last non-whitespace character
            let contentUpToLastChar = effectiveContent.prefix(through: lastNonWhitespaceIdx)
            let byteOffsetToLastChar = contentUpToLastChar.utf8.count - 1 // -1 for position of char
            let lineStartPos = locationConverter.position(ofLine: lineNumber, column: 1)
            let lastNonWhitespacePos = lineStartPos.advanced(by: byteOffsetToLastChar)

            // Check if this position falls within any comment range on this line
            if let ranges = lineCommentRanges[lineNumber] {
                for range in ranges {
                    if range.lowerBound <= lastNonWhitespacePos, lastNonWhitespacePos < range.upperBound {
                        return true
                    }
                }
            }

            return false
        }

        /// Collects line numbers that are fully covered by block comments
        private func collectLinesFullyCoveredByBlockComments(_ sourceFile: SourceFileSyntax) {
            for token in sourceFile.tokens(viewMode: .sourceAccurate) {
                var currentPos = token.position

                // Process leading trivia
                for piece in token.leadingTrivia {
                    let pieceStartPos = currentPos
                    currentPos += piece.sourceLength

                    if piece.isBlockComment {
                        markLinesFullyCoveredByBlockComment(
                            blockCommentStart: pieceStartPos,
                            blockCommentEnd: currentPos
                        )
                    }
                }

                // Advance past token content
                currentPos = token.endPositionBeforeTrailingTrivia

                // Process trailing trivia
                for piece in token.trailingTrivia {
                    let pieceStartPos = currentPos
                    currentPos += piece.sourceLength

                    if piece.isBlockComment {
                        markLinesFullyCoveredByBlockComment(
                            blockCommentStart: pieceStartPos,
                            blockCommentEnd: currentPos
                        )
                    }
                }
            }
        }

        /// Marks lines that are fully covered by a block comment
        private func markLinesFullyCoveredByBlockComment(
            blockCommentStart: AbsolutePosition,
            blockCommentEnd: AbsolutePosition
        ) {
            let startLocation = locationConverter.location(for: blockCommentStart)
            let endLocation = locationConverter.location(for: blockCommentEnd)

            let startLine = startLocation.line
            var endLine = endLocation.line

            // If comment ends at column 1, it actually ended on the previous line
            if endLocation.column == 1, endLine > startLine {
                endLine -= 1
            }

            for lineNum in startLine...endLine {
                if lineNum <= 0 || lineNum > file.lines.count { continue }

                let lineInfo = file.lines[lineNum - 1]
                let lineContent = lineInfo.content
                let lineStartPos = locationConverter.position(ofLine: lineNum, column: 1)

                if isFullyCovered(lineContent, at: lineStartPos, by: blockCommentStart..<blockCommentEnd) {
                    linesFullyCoveredByBlockComments.insert(lineNum)
                }
            }
        }

        private func isFullyCovered(
            _ line: String, at start: AbsolutePosition, by comment: Range<AbsolutePosition>
        ) -> Bool {
            guard let first = line.firstIndex(where: { !$0.isWhitespace }),
                  let last = line.lastIndex(where: { !$0.isWhitespace }) else {
                return start >= comment.lowerBound && start.advanced(by: line.utf8.count) <= comment.upperBound
            }
            return comment.contains(start.advanced(by: line[..<first].utf8.count))
                && comment.contains(start.advanced(by: line[..<last].utf8.count))
        }
    }
}

// Helper struct to return both character count and byte length for whitespace
private struct TrailingWhitespaceInfo {
    let characterCount: Int
    let byteLength: Int
}

private extension String {
    func hasTrailingWhitespace() -> Bool {
        if isEmpty { return false }
        guard let lastScalar = unicodeScalars.last else { return false }
        return CharacterSet.whitespaces.contains(lastScalar)
    }

    /// Returns information about trailing whitespace (spaces and tabs only)
    func trailingWhitespaceInfo() -> TrailingWhitespaceInfo? {
        var charCount = 0
        var byteLen = 0
        for char in reversed() {
            if char.isWhitespace, char == " " || char == "\t" { // Only count spaces and tabs
                charCount += 1
                byteLen += char.utf8.count
            } else {
                break
            }
        }
        return charCount > 0 ? TrailingWhitespaceInfo(characterCount: charCount, byteLength: byteLen) : nil
    }

    func trimmingTrailingCharacters(in characterSet: CharacterSet) -> String {
        var end = endIndex
        while end > startIndex {
            let index = index(before: end)
            if !characterSet.contains(self[index].unicodeScalars.first!) {
                break
            }
            end = index
        }
        return String(self[..<end])
    }
}

private extension TriviaPiece {
    var isBlockComment: Bool {
        switch self {
        case .blockComment, .docBlockComment:
            return true
        default:
            return false
        }
    }
}

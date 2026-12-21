import Foundation

/// How finished a spoken request sounds, from the end of its transcript at a pause. Parakeet
/// punctuates from everything it heard, so this needs no other model.
///
///   "What does the red line mean?"    question
///   "Open the second tab."            statement
///   "Set a timer for 10."   "Hey."    unsure        a unit, or the request itself, may follow
///   "Open Safari and search for"      unfinished
///   ""                                nothing       a cough, or typing
///
/// None of them is certain. In 452 spoken requests (counted on 21 Dec 2026) a question was the
/// end of the request 64% of the time and a statement 48%; otherwise another sentence followed.
enum RequestEnding: Equatable, Sendable {
    case nothing, question, statement, unsure, unfinished

    /// Words that lead on to another one, so a request seldom ends with them.
    private static let leadingOn: Set<String> = [
        "a", "an", "the", "my", "your", "our", "their", "and", "or", "but", "because", "if", "than", "that", "which",
        "of", "to", "for", "with", "from", "um", "uh",
    ]

    init(_ transcript: String) {
        let words = OwnVoice.words(transcript)
        guard let last = words.last else { self = .nothing; return }
        let mark = transcript.last { !$0.isWhitespace }
        let leadsOn = Self.leadingOn.contains(last)
        guard let mark, ".?!".contains(mark) else {
            self = leadsOn || mark == "," ? .unfinished : .unsure
            return
        }
        // "Hey." and "Okay, so." open a request at least as often as they are one.
        if words.count < 3 || leadsOn || last.allSatisfy(\.isNumber) { self = .unsure; return }
        self = mark == "?" ? .question : .statement
    }
}

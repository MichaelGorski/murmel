import Foundation
import MurmelCore

let arguments = Array(CommandLine.arguments.dropFirst())
switch (arguments.first, arguments.count) {
case ("audio", 3) where SpeechEngine.Model(rawValue: arguments[1]) != nil:
    try await benchAudio(
        SpeechEngine.Model(rawValue: arguments[1])!, URL(filePath: arguments[2], directoryHint: .isDirectory))
case ("text", 2):
    try await benchText(URL(filePath: arguments[1]))
case ("meeting", 3...) where SpeechEngine.Model(rawValue: arguments[1]) != nil:
    try await benchMeeting(
        SpeechEngine.Model(rawValue: arguments[1])!, URL(filePath: arguments[2], directoryHint: .isDirectory), Seating(rawValue: arguments.last!) ?? .call)
case ("summary", 3...):
    try await benchSummary(
        URL(filePath: arguments[1]), arguments.dropFirst(2).map { URL(filePath: $0, directoryHint: .isDirectory) })
case ("rewrite", 3):
    try await benchRewrite(URL(filePath: arguments[1]), URL(filePath: arguments[2]))
case ("ask", 3):
    try await benchAsk(URL(filePath: arguments[1]), URL(filePath: arguments[2], directoryHint: .isDirectory))
default:
    print("""
        usage: murmel-bench audio <tiny|nano|large> <folder with .wav files and optional *.trans.txt references>
               murmel-bench text <cases.json>
               murmel-bench meeting <tiny|large> <folder made by Tests/Fixtures/meeting/build.py> [call|room|mixed]
               murmel-bench summary <model.gguf> <folder with script.json and facts.json>...
               murmel-bench rewrite <model.gguf> <transform-cases.json>
               murmel-bench ask <model.gguf> <folder with ask-cases.json and the test meetings>
        """)
    exit(2)
}

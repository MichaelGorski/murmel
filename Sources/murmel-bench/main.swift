import Foundation
import MurmelCore

let arguments = Array(CommandLine.arguments.dropFirst())
switch (arguments.first, arguments.count) {
case ("audio", 3) where SpeechEngine.Model(rawValue: arguments[1]) != nil:
    try await benchAudio(
        SpeechEngine.Model(rawValue: arguments[1])!, URL(filePath: arguments[2], directoryHint: .isDirectory))
case ("text", 2):
    try await benchText(URL(filePath: arguments[1]))
case ("meeting", 2), ("meeting", 3):
    try await benchMeeting(
        URL(filePath: arguments[1], directoryHint: .isDirectory),
        vbx: arguments.count == 3 ? URL(filePath: arguments[2], directoryHint: .isDirectory) : nil)
case ("summary", 3...):
    try await benchSummary(
        URL(filePath: arguments[1]), arguments.dropFirst(2).map { URL(filePath: $0, directoryHint: .isDirectory) })
default:
    print("""
        usage: murmel-bench audio <nano|large> <folder with .wav files and optional *.trans.txt references>
               murmel-bench text <cases.json>
               murmel-bench meeting <folder made by Tests/Fixtures/meeting/build.py> [folder with VBx models]
               murmel-bench summary <model.gguf> <folder with script.json and facts.json>...
        """)
    exit(2)
}

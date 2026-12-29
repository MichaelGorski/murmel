import Foundation

if let place = CommandLine.arguments.firstIndex(of: "--check-model"), place + 1 < CommandLine.arguments.count {
    await SelfCheck.run(.model(URL(filePath: CommandLine.arguments[place + 1])))
} else if CommandLine.arguments.contains("--check") {
    await SelfCheck.run(.dictation)
} else if CommandLine.arguments.contains("--check-meeting") {
    await SelfCheck.run(.meeting)
} else {
    MurmelApp.main()
}

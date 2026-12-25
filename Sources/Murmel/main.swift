import Foundation

if CommandLine.arguments.contains("--check") {
    await SelfCheck.run(meeting: false)
} else if CommandLine.arguments.contains("--check-meeting") {
    await SelfCheck.run(meeting: true)
} else {
    MurmelApp.main()
}

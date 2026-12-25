import Foundation

if CommandLine.arguments.contains("--check") {
    await SelfCheck.run()
} else {
    MurmelApp.main()
}

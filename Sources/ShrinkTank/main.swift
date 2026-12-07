import AppKit

Prefs.register()

let arguments = Array(CommandLine.arguments.dropFirst())

if arguments.first == "--optimize" {
    CLI.run(Array(arguments.dropFirst()))
} else {
    MainActor.assumeIsolated {
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        delegate.isDemo = arguments.contains("--demo")
        application.delegate = delegate
        application.run()
    }
}

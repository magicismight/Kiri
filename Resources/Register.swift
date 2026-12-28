import CoreServices
import Foundation

// The login agent launches the executable directly, without Finder discovering the updated bundle.
let app = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let status = LSRegisterURL(app as CFURL, true)
guard status == noErr else {
    print("Launch Services registration failed (\(status)).")
    exit(1)
}

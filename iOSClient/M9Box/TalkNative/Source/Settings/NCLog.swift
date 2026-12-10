//
// SPDX-FileCopyrightText: 2026 Nextcloud GmbH and Nextcloud contributors
// SPDX-License-Identifier: GPL-3.0-or-later
//

@objcMembers public class NCLog: NSObject {

    private static let backgroundLogQueue = DispatchQueue(label: "\(bundleIdentifier).backgroundLogQueue", qos: .background)

    private static let logLineDateFormatter: DateFormatter = {
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "y-MM-dd H:mm:ss.SSSS"

        return dateFormatter
    }()

    private static let fileNameDateFormatter: DateFormatter = {
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd"

        return dateFormatter
    }()

    private static var logfilePath: URL? = {
        // M9: Library/Caches, not Documents: Documents is listed in the Files app (UIFileSharingEnabled) and the
        // log lines carry the login, server and message data.
        guard let cachesDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        else { return nil }

        let fileManager = FileManager.default
        let logDir = cachesDir.appendingPathComponent("logs")
        let logPath = logDir.path

        // Allow writing to files while the app is in the background
        if !fileManager.fileExists(atPath: logPath) {
            try? fileManager.createDirectory(atPath: logPath, withIntermediateDirectories: true, attributes: [FileAttributeKey.protectionKey: FileProtectionType.none])
        }

        return logDir
    }()

    public static func log(_ message: String) {
        // M9: release builds keep no log at all (neither the file nor the unified log line)
        #if DEBUG || M9_CALLS_TEST // M9: the call test build (TestFlight 1.0.4) keeps a log in Library/Caches; the store build keeps none
        guard let logfilePath else { return }

        // Determine the queue here, as otherwise it will be always the backgroundQueue
        let currentQueueName = Thread.current.queueName

        backgroundLogQueue.async {
            do {
                let now = Date()

                var logMessage = "\(logLineDateFormatter.string(from: now)) "
                logMessage += "(\(currentQueueName)): \(message)\n"

                let dateString = fileNameDateFormatter.string(from: now)
                let logFileName = "debug-\(dateString).log"
                let fullPath = logfilePath.appendingPathComponent(logFileName).path

                if let fileHandle = FileHandle(forWritingAtPath: fullPath) {
                    fileHandle.seekToEndOfFile()
                    // UTF-8 will never be nil
                    try fileHandle.write(contentsOf: logMessage.data(using: .utf8)!)
                    try fileHandle.close()
                } else {
                    try logMessage.write(toFile: fullPath, atomically: false, encoding: .utf8)
                }

                NSLog("%@", logMessage)
            } catch {
                NSLog("Exception in NCLog.log: %@", error.localizedDescription)
                NSLog("Message: %@", message)
            }
        }
        #endif
    }

    /// M9: removes every log file, the current ones and the ones older versions wrote in Documents. Called when an
    /// account is removed and at launch of release builds.
    public static func removeAllLogfiles() {
        let fileManager = FileManager.default
        var dirs: [URL] = []
        if let logfilePath { dirs.append(logfilePath) }
        if let documents = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first {
            dirs.append(documents.appendingPathComponent("logs"))
        }
        for dir in dirs {
            for file in (try? fileManager.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            where file.lastPathComponent.hasPrefix("debug-") && file.lastPathComponent.hasSuffix(".log") {
                try? fileManager.removeItem(at: file)
            }
        }
    }

    public static func getLogfiles() -> [URL] {
        guard let logfilePath else { return [] }

        let fileManager = FileManager.default

        guard let files = try? fileManager.contentsOfDirectory(at: logfilePath, includingPropertiesForKeys: nil)
        else { return [] }

        // Sort descending by file name so the most recent logfile is listed first
        return files
            .filter { $0.lastPathComponent.hasPrefix("debug-") && $0.lastPathComponent.hasSuffix(".log") }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    public static func removeOldLogfiles() {
        guard let logfilePath else { return }

        let logPath = logfilePath.path
        let fileManager = FileManager.default

        var dayComponent = DateComponents()
        dayComponent.day = -10

        guard let enumerator = fileManager.enumerator(atPath: logPath),
              let thresholdDate = Calendar.current.date(byAdding: dayComponent, to: Date())
        else { return }

        while let file = enumerator.nextObject() as? String {
            let filePathURL = logfilePath.appendingPathComponent(file)
            let filePath = filePathURL.path

            guard let creationDate = (try? FileManager.default.attributesOfItem(atPath: filePath))?[.creationDate] as? Date
            else { continue }

            if creationDate.compare(thresholdDate) == .orderedAscending && file.hasPrefix("debug-") && file.hasSuffix(".log") {
                NSLog("Deleting old logfile %@", filePath)
                try? fileManager.removeItem(atPath: filePath)
            }
        }
    }
}

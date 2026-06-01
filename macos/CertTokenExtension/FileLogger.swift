//
//  FileLogger.swift
//  CertTokenExtension
//
//  Created by victor.maehira on 08/05/26.
//

import Foundation
import os.log

final class FileLogger {
    static let shared = FileLogger()

    private let osLog: OSLog
    private let fileURL: URL
    private let queue = DispatchQueue(label: "br.com.certisign.signtoken.filelogger")
    private let dateFormatter: DateFormatter

    private init() {
        osLog = OSLog(subsystem: "br.com.certisign.signtoken.CertTokenExtension", category: "TokenSession")

        // Resolve a sandbox-friendly log directory. Under sandbox this expands
        // to ~/Library/Containers/<bundle-id>/Data/Library/Logs/; outside the
        // sandbox it falls back to the user's ~/Library/Logs/.
        let logsDirectory = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Logs", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: logsDirectory,
            withIntermediateDirectories: true
        )
        fileURL = logsDirectory.appendingPathComponent("CertTokenExtension.log")

        dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")

        // Surface the resolved log path through the unified log so users can
        // always discover it in Console.app, even if file writes happen to
        // fail (e.g. unexpected sandbox restriction in a future config).
        os_log("FileLogger: writing to %{public}@", log: osLog, type: .info, fileURL.path)
    }

    func log(_ message: String, type: OSLogType = .default) {
        let timestamp = dateFormatter.string(from: Date())
        let line = "[\(timestamp)] \(message)\n"

        os_log("%{public}@", log: osLog, type: type, message)

        queue.async { [weak self] in
            guard let self = self else { return }
            if let handle = try? FileHandle(forWritingTo: self.fileURL) {
                handle.seekToEndOfFile()
                if let data = line.data(using: .utf8) {
                    handle.write(data)
                }
                handle.closeFile()
            } else {
                try? line.write(to: self.fileURL, atomically: false, encoding: .utf8)
            }
        }
    }
}

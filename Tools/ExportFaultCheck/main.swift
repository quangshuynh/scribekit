//
//  main.swift
//  ExportFaultCheck
//
//  Runs ScribeKit's staged writer — the same source file the application
//  compiles — against a real volume, and reports what happened and what was
//  left behind. `run-export-fault-check.sh` makes the volumes.
//
//  Usage: export-fault-check <destination file> <bytes> <replace|create>
//

import Foundation

let arguments = CommandLine.arguments
guard arguments.count == 4, let size = Int(arguments[2]) else {
    FileHandle.standardError.write(Data("usage: export-fault-check <destination> <bytes> <replace|create>\n".utf8))
    exit(64)
}
let destination = URL(filePath: arguments[1])
let replacing = arguments[3] == "replace"
let payload = Data((0..<size).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) })

let writer = StagedFileWriter()
var staging: URL?
var outcome: String
do {
    let folder = try writer.makeStagingDirectory(for: destination)
    staging = folder
    defer { try? FileManager.default.removeItem(at: folder) }
    let staged = folder.appending(path: destination.lastPathComponent)
    try writer.writeNewFile(payload, at: staged)
    guard try Data(contentsOf: staged) == payload else { throw StagedWriteFailure.other }
    let publication = try writer.publish(staged, to: destination, replacingExisting: replacing)
    let landed = try Data(contentsOf: destination) == payload
    outcome = "published \(publication) verified=\(landed)"
} catch let failure as StagedWriteFailure {
    outcome = "failed \(failure)"
} catch {
    outcome = "failed unclassified \(error)"
}

print("OUTCOME \(outcome)")
if let staging {
    print("STAGING \(staging.path(percentEncoded: false)) leftover=\(FileManager.default.fileExists(atPath: staging.path(percentEncoded: false)))")
} else {
    print("STAGING none")
}

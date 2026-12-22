//
//  StagedFileWriter.swift
//  ScribeKit
//

import Darwin
import Foundation

/// Why a staged copy could not be written or put in place, in terms a person
/// can act on.
///
/// The cases come from the error the system reported, never from a guess: an
/// error that names none of them is ``other``.
nonisolated enum StagedWriteFailure: Error, Equatable, Sendable {

    /// The volume is full, or the user's quota on it is used up.
    case notEnoughSpace

    /// The system refused to let ScribeKit write there.
    case permissionDenied

    /// The volume cannot be written to at all.
    case readOnlyVolume

    /// The file already at the destination is locked.
    case destinationLocked

    /// Something appeared at the destination that ScribeKit was not told it
    /// could replace.
    case destinationExists

    /// The destination is a folder or something else that is not a file.
    case notAFile

    /// Anything else: an I/O error, a vanished volume, an unknown failure.
    case other

    /// Classifies an error a write, a rename or `FileManager` reported.
    ///
    /// - Parameter error: The error.
    init(_ error: any Error) {
        if let failure = error as? StagedWriteFailure {
            self = failure
            return
        }
        if let posix = error as? POSIXError {
            self.init(code: posix.code.rawValue)
            return
        }
        if let cocoa = error as? CocoaError {
            switch cocoa.code {
            case .fileWriteOutOfSpace: self = .notEnoughSpace
            case .fileWriteNoPermission, .fileReadNoPermission: self = .permissionDenied
            case .fileWriteVolumeReadOnly: self = .readOnlyVolume
            case .fileWriteFileExists: self = .destinationExists
            default:
                if let underlying = cocoa.userInfo[NSUnderlyingErrorKey] as? NSError,
                   underlying.domain == NSPOSIXErrorDomain {
                    self.init(code: Int32(underlying.code))
                } else {
                    self = .other
                }
            }
            return
        }
        let error = error as NSError
        self = error.domain == NSPOSIXErrorDomain ? Self(code: Int32(error.code)) : .other
    }

    /// Classifies a POSIX error number.
    ///
    /// - Parameter code: The `errno` value.
    init(code: Int32) {
        switch code {
        case ENOSPC, EDQUOT: self = .notEnoughSpace
        case EACCES, EPERM: self = .permissionDenied
        case EROFS: self = .readOnlyVolume
        case EEXIST: self = .destinationExists
        case EISDIR, ENOTDIR: self = .notAFile
        default: self = .other
        }
    }
}

/// How a verified copy reached its destination.
nonisolated enum StagedPublication: Equatable, Sendable {

    /// Nothing was at the destination; the copy was moved there.
    case created

    /// A file was at the destination and the two were exchanged in one step,
    /// so the file that was there now sits where the copy was staged, until
    /// the copy is confirmed and the staging folder removed.
    case exchanged(previous: URL)

    /// A file was at the destination and the volume cannot exchange two files,
    /// so the copy replaced it in one step.
    case replaced
}

/// The system calls a staged copy is made of.
///
/// The application uses ``system``. Tests substitute calls that fail at a
/// chosen moment with a chosen error — a full disk halfway through a write, a
/// refused rename, a file that appears at the destination — so every failure
/// is exercised against real files without needing a real full disk.
nonisolated struct StagedWriteSystemCalls: Sendable {

    /// Creates a new file for writing and returns its descriptor, failing if
    /// anything is already at the path.
    var createExclusive: @Sendable (String) throws -> Int32

    /// Writes part of a buffer, returning how many bytes were written.
    var write: @Sendable (Int32, UnsafeRawBufferPointer) throws -> Int

    /// Flushes a file's contents to its volume.
    var synchronize: @Sendable (Int32) throws -> Void

    /// Closes a file.
    var close: @Sendable (Int32) throws -> Void

    /// Renames one path to another with `renamex_np(2)` flags.
    var rename: @Sendable (String, String, UInt32) throws -> Void

    /// Creates a private folder on the destination's volume to stage a copy
    /// in, which belongs to ScribeKit and never to the user.
    var makeStagingDirectory: @Sendable (URL) throws -> URL

    /// The calls as the system provides them.
    static let system = StagedWriteSystemCalls(
        createExclusive: { path in
            let descriptor = Darwin.open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o644)
            guard descriptor >= 0 else { throw POSIXError.current }
            return descriptor
        },
        write: { descriptor, buffer in
            let written = Darwin.write(descriptor, buffer.baseAddress, buffer.count)
            guard written >= 0 else { throw POSIXError.current }
            return written
        },
        synchronize: { descriptor in
            guard Darwin.fsync(descriptor) == 0 else { throw POSIXError.current }
        },
        close: { descriptor in
            guard Darwin.close(descriptor) == 0 else { throw POSIXError.current }
        },
        rename: { source, target, flags in
            guard renamex_np(source, target, flags) == 0 else { throw POSIXError.current }
        },
        makeStagingDirectory: { destination in
            try FileManager.default.url(
                for: .itemReplacementDirectory,
                in: .userDomainMask,
                appropriateFor: destination,
                create: true
            )
        }
    )
}

private nonisolated extension POSIXError {

    /// The error the last system call reported.
    static var current: POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}

/// Writes a file where the user cannot see it, then puts it in place in one
/// step.
///
/// The copy is written into a staging folder that `FileManager` creates on the
/// destination's own volume for exactly this purpose, flushed, and only then
/// renamed to the destination. A rename within one volume is atomic, so the
/// destination holds either what it held before or the whole new file — never
/// part of one — whatever happens and whenever the process stops. A partial
/// file can only ever exist in the staging folder, which is never in a folder
/// the user chose and never in a meeting folder.
///
/// A file at the destination is replaced only when the caller says the user
/// agreed to replace it; otherwise anything that has appeared there since is
/// left alone and reported. Where the volume supports it, a replacement
/// exchanges the two files rather than overwriting, so the previous file is
/// kept until the caller has confirmed the new one.
nonisolated struct StagedFileWriter: Sendable {

    /// The largest single write, so a failure partway is a failure partway
    /// and no call is ever asked to write more than the system takes at once.
    static let chunkSize = 1 << 20

    private let calls: StagedWriteSystemCalls

    /// Creates a writer.
    ///
    /// - Parameter calls: The system calls to use; tests substitute failing
    ///   ones.
    init(calls: StagedWriteSystemCalls = .system) {
        self.calls = calls
    }

    /// Creates a staging folder on the destination's volume.
    ///
    /// - Parameter destination: Where the copy will go.
    /// - Returns: The folder.
    /// - Throws: ``StagedWriteFailure``.
    func makeStagingDirectory(for destination: URL) throws -> URL {
        do {
            return try calls.makeStagingDirectory(destination)
        } catch {
            throw StagedWriteFailure(error)
        }
    }

    /// Writes bytes to a new file, all of them, and flushes them to the
    /// volume before closing it.
    ///
    /// A short write continues where it stopped and an interrupted one is
    /// retried; any other failure stops the write, and the partial file is
    /// left for the caller to remove with its staging folder.
    ///
    /// - Parameters:
    ///   - data: The bytes.
    ///   - url: The new file, inside a staging folder.
    /// - Throws: ``StagedWriteFailure``.
    func writeNewFile(_ data: Data, at url: URL) throws {
        let descriptor: Int32
        do {
            descriptor = try calls.createExclusive(url.path(percentEncoded: false))
        } catch {
            throw StagedWriteFailure(error)
        }
        var isOpen = true
        defer { if isOpen { try? calls.close(descriptor) } }

        do {
            try data.withUnsafeBytes { buffer in
                var offset = 0
                while offset < buffer.count {
                    let end = min(buffer.count, offset + Self.chunkSize)
                    let written: Int
                    do {
                        written = try calls.write(descriptor, UnsafeRawBufferPointer(rebasing: buffer[offset..<end]))
                    } catch let error as POSIXError where error.code == .EINTR {
                        continue
                    }
                    // A regular file only writes nothing when asked for
                    // nothing; anything else would loop forever.
                    guard written > 0 else { throw StagedWriteFailure.other }
                    offset += written
                }
            }
            try calls.synchronize(descriptor)
            isOpen = false
            try calls.close(descriptor)
        } catch {
            throw StagedWriteFailure(error)
        }
    }

    /// Moves a staged file to its destination in one step.
    ///
    /// - Parameters:
    ///   - staged: The staged file.
    ///   - destination: Where the user asked for it.
    ///   - replacingExisting: Whether the user agreed to replace a file that
    ///     was at the destination when they chose it.
    /// - Returns: How the file reached the destination.
    /// - Throws: ``StagedWriteFailure``: ``StagedWriteFailure/destinationExists``
    ///   when something is at the destination and replacing was not agreed,
    ///   ``StagedWriteFailure/notAFile`` when a folder is there, and
    ///   ``StagedWriteFailure/destinationLocked`` when a locked file is.
    func publish(_ staged: URL, to destination: URL, replacingExisting: Bool) throws -> StagedPublication {
        let source = staged.path(percentEncoded: false)
        let target = destination.path(percentEncoded: false)
        do {
            switch Self.kind(at: target) {
            case .directory:
                throw StagedWriteFailure.notAFile
            case .absent:
                try createExclusively(source, at: target)
                return .created
            case .file where !replacingExisting:
                throw StagedWriteFailure.destinationExists
            case .file:
                if Self.isLocked(at: target) { throw StagedWriteFailure.destinationLocked }
                Self.carryPermissions(from: target, to: source)
                do {
                    try calls.rename(source, target, UInt32(RENAME_SWAP))
                    return .exchanged(previous: staged)
                } catch let error as POSIXError where error.code == .ENOTSUP || error.code == .EINVAL {
                    try calls.rename(source, target, 0)
                    return .replaced
                }
            }
        } catch let failure as StagedWriteFailure {
            throw failure
        } catch {
            let failure = StagedWriteFailure(error)
            if failure == .permissionDenied, Self.isLocked(at: target) { throw StagedWriteFailure.destinationLocked }
            throw failure
        }
    }

    /// Exchanges two files in one step, undoing an earlier exchange.
    ///
    /// - Parameters:
    ///   - first: One file.
    ///   - second: The other.
    /// - Throws: ``StagedWriteFailure``.
    func exchange(_ first: URL, with second: URL) throws {
        do {
            try calls.rename(first.path(percentEncoded: false), second.path(percentEncoded: false), UInt32(RENAME_SWAP))
        } catch {
            throw StagedWriteFailure(error)
        }
    }

    /// Whether the file at a path is locked, as Finder's Get Info calls it.
    ///
    /// The path's own flags are read, so a symbolic link is judged as the
    /// link rather than as what it points to.
    ///
    /// - Parameter path: The path.
    /// - Returns: `true` when it is locked.
    static func isLocked(at path: String) -> Bool {
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        return attributes?[.immutable] as? Bool == true
    }

    /// Gives a staged file the permissions of the file it is about to
    /// replace, so that replacing a file keeps who may read it: a copy
    /// written over a file only its owner could read is not left readable by
    /// everyone. The owner keeps read access, which the check after the
    /// publication needs.
    ///
    /// Best effort: when the permissions cannot be read or set, the staged
    /// file keeps its own, those of a new file.
    ///
    /// - Parameters:
    ///   - target: The file being replaced.
    ///   - source: The staged file.
    private static func carryPermissions(from target: String, to source: String) {
        var status = stat()
        guard stat(target, &status) == 0 else { return }
        _ = chmod(source, (status.st_mode & 0o777) | 0o400)
    }

    /// What is at a path, without following a symbolic link.
    private enum Kind { case absent, file, directory }

    private static func kind(at path: String) -> Kind {
        guard let type = (try? FileManager.default.attributesOfItem(atPath: path))?[.type] as? FileAttributeType else {
            return .absent
        }
        return type == .typeDirectory ? .directory : .file
    }

    /// Renames a staged file to a path that must not exist.
    ///
    /// Where the volume cannot refuse an existing target itself, the target
    /// is checked first; the moment between the check and the rename is the
    /// one gap such a volume leaves.
    private func createExclusively(_ source: String, at target: String) throws {
        do {
            try calls.rename(source, target, UInt32(RENAME_EXCL))
        } catch let error as POSIXError where error.code == .ENOTSUP || error.code == .EINVAL {
            guard Self.kind(at: target) == .absent else { throw StagedWriteFailure.destinationExists }
            try calls.rename(source, target, 0)
        }
    }
}

import Darwin
import FlutterMacOS
import Foundation

/// Brings what the sandboxed builds kept in their container (#249): the
/// preferences and the support files. It only copies, never over something
/// newer, and what it could not finish it does again at the next start. The
/// container stays, so an older build still finds its data.
///
/// Those builds could store no secret (macOS refused them the keychain), so
/// there is none to bring.
final class ContainerMigration {
  static let stateKey = "cw2.containerMigration"
  static let clearedKey = "cw2.containerMigration.cleared"
  private static let partial = ".cw2-migrating-"
  private static let stagingSuffix = ".cw2-staging"
  private static let catalogPrefixes = [
    "cw2.endpointProfiles",
    "cw2.harnessProfiles",
    "cw2.localProfiles",
  ]
  private static let maxProfiles = 100
  private static let maxProfileChars = 8192
  private static let maxBindingRevision = 2_147_483_647.0
  private static let profileIdPattern = try! NSRegularExpression(
    pattern: "^[A-Za-z0-9_-]{8,64}$")
  private static let harnessKindPattern = try! NSRegularExpression(
    pattern: "^[a-z][a-z0-9_-]{0,31}$")
  private static let sha256Pattern = try! NSRegularExpression(
    pattern: "^[0-9a-f]{64}$")

  private enum PinsMerge {
    case unchanged
    case merged(Data)
  }

  private final class CommitJournal {
    var movedFiles: [String] = []
    var createdDirs: [String] = []
    var replacedFiles: [[String: String]] = []

    init() {}

    init?(contentsOf file: URL) {
      guard let data = try? Data(contentsOf: file),
        let raw = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any]
      else { return nil }
      movedFiles = raw["movedFiles"] as? [String] ?? []
      createdDirs = raw["createdDirs"] as? [String] ?? []
      replacedFiles = raw["replacedFiles"] as? [[String: String]] ?? []
    }

    func save(to file: URL) throws {
      let body: [String: Any] = [
        "movedFiles": movedFiles,
        "createdDirs": createdDirs,
        "replacedFiles": replacedFiles,
      ]
      let data = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
      try data.write(to: file, options: .atomic)
    }

    func rollback(
      using files: FileManager,
      support: URL,
      backupDir: URL,
      journalFile: URL
    ) throws {
      for entry in replacedFiles.reversed() {
        guard let rel = entry["rel"], let backupName = entry["backup"] else { continue }
        let backup = backupDir.appendingPathComponent(backupName)
        let target = support.appendingPathComponent(rel)
        let previous = try Data(contentsOf: backup)
        try files.createDirectory(
          at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try previous.write(to: target, options: .atomic)
      }
      for rel in movedFiles.reversed() {
        let file = support.appendingPathComponent(rel)
        do {
          try files.removeItem(at: file)
        } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile {
          continue
        }
      }
      for rel in createdDirs.reversed() {
        let dir = support.appendingPathComponent(rel)
        _ = rmdir(dir.path)
      }
      if files.fileExists(atPath: backupDir.path) {
        try files.removeItem(at: backupDir)
      }
      if files.fileExists(atPath: journalFile.path) {
        try files.removeItem(at: journalFile)
      }
    }
  }

  enum Outcome: String {
    case done, nothing, failed
    /// The user started without the old data, which still waits.
    case skipped
  }

  private let bundle: String
  private let library: URL
  private let defaults: UserDefaults
  private let files = FileManager.default

  /// `home` is the user's own; `defaults` those of `bundle`.
  init(bundle: String, home: URL, defaults: UserDefaults) {
    self.bundle = bundle
    self.defaults = defaults
    library = home.appendingPathComponent("Library", isDirectory: true)
  }

  private var container: URL {
    return library.appendingPathComponent("Containers/\(bundle)/Data/Library", isDirectory: true)
  }

  private var support: URL {
    return library.appendingPathComponent("Application Support/\(bundle)", isDirectory: true)
  }

  private var staging: URL {
    return library.appendingPathComponent(
      "Application Support/\(bundle)\(ContainerMigration.stagingSuffix)", isDirectory: true)
  }

  private var journalFile: URL {
    return library.appendingPathComponent("Application Support/\(bundle).cw2-commit-journal.json")
  }

  private var backupDir: URL {
    return library.appendingPathComponent(
      "Application Support/\(bundle).cw2-commit-backup", isDirectory: true)
  }

  private func recoverPendingCommit() throws {
    guard try kind(journalFile) != nil else { return }
    guard let pending = CommitJournal(contentsOf: journalFile) else {
      throw CocoaError(.fileReadCorruptFile)
    }
    try pending.rollback(
      using: files, support: support, backupDir: backupDir, journalFile: journalFile)
  }

  func migrate() -> Outcome {
    switch defaults.string(forKey: ContainerMigration.stateKey) {
    case "done": return .nothing
    case "skipped": return .skipped
    default: break
    }
    do {
      try recoverPendingCommit()
      try removeIfExists(staging)
      // Validate and parse preferences before touching the active support directory.
      let oldPreferences = try readPreferences()
      let sourceSupport = container.appendingPathComponent("Application Support/\(bundle)")
      let hasStaged = try stage(sourceSupport, into: staging, existing: support)
      let brought = hasStaged ? try publish(from: staging, into: support) : false
      try removeIfExists(staging)
      let set = applyPreferences(oldPreferences)
      defaults.removeObject(forKey: ContainerMigration.clearedKey)
      remember("done")
      return brought || set ? .done : .nothing
    } catch {
      try? removeIfExists(staging)
      // Neither the paths, which name the user, nor what they hold.
      let reason = error as NSError
      NSLog("CodeWalk: the old data was not copied (%@ %ld)", reason.domain, reason.code)
      return .failed
    }
  }

  func skip() throws {
    try recoverPendingCommit()
    try? removeIfExists(staging)
    remember("skipped")
  }

  /// The next start tries again, before anything reads the storage.
  func retry() { remember("retry") }

  private func remember(_ state: String) {
    defaults.set(state, forKey: ContainerMigration.stateKey)
    defaults.synchronize()
  }

  private func removeIfExists(_ url: URL) throws {
    if try kind(url) != nil {
      try files.removeItem(at: url)
    }
  }

  private func readPreferences() throws -> [String: Any]? {
    let file = container.appendingPathComponent("Preferences/\(bundle).plist")
    guard try kind(file) != nil else { return nil }
    let read = try PropertyListSerialization.propertyList(
      from: Data(contentsOf: file), options: [], format: nil)
    guard let old = read as? [String: Any] else { throw CocoaError(.propertyListReadCorrupt) }
    return old
  }

  private func matches(_ regex: NSRegularExpression, _ value: String) -> Bool {
    let range = NSRange(value.startIndex..<value.endIndex, in: value)
    return regex.firstMatch(in: value, options: [], range: range) != nil
  }

  private func isValidEndpoint(_ raw: String) -> Bool {
    if raw == "local://computer" || raw == "local://computer/" { return true }
    guard raw.utf16.count <= 2048,
      let parts = URLComponents(string: raw),
      let scheme = parts.scheme?.lowercased(),
      let host = parts.host, !host.isEmpty,
      parts.user == nil, parts.password == nil,
      parts.query == nil, parts.fragment == nil
    else { return false }
    if scheme == "ssh" {
      if !parts.path.isEmpty && parts.path != "/" { return false }
      let port = parts.port ?? 22
      return port > 0 && port <= 65535
    }
    guard scheme == "http" || scheme == "https",
      let port = parts.port, port > 0 && port <= 65535
    else { return false }
    for segment in parts.percentEncodedPath.split(separator: "/") {
      var value = String(segment)
      for depth in 0..<16 {
        let pieces = value.split(whereSeparator: { $0 == "/" || $0 == "\\" })
        if pieces.contains(".") || pieces.contains("..") { return false }
        if !value.contains("%") { break }
        guard let decoded = value.removingPercentEncoding else { return false }
        value = decoded
        if depth == 15 { return false }
      }
    }
    return true
  }

  private func isValidProfileRecord(_ raw: Any?, expectedId: String) -> Bool {
    guard let text = raw as? String, text.utf16.count <= ContainerMigration.maxProfileChars,
      let data = text.data(using: .utf8),
      let json = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any],
      let id = json["id"] as? String, id == expectedId,
      let label = json["label"] as? String,
      !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      label.utf16.count <= 160,
      !label.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }),
      let url = json["url"] as? String,
      isValidEndpoint(url)
    else { return false }
    if let rev = json["bindingRevision"] {
      guard let number = rev as? NSNumber,
        CFGetTypeID(number) != CFBooleanGetTypeID(),
        number.doubleValue.isFinite,
        number.doubleValue >= 0,
        number.doubleValue <= ContainerMigration.maxBindingRevision,
        number.doubleValue == number.doubleValue.rounded()
      else { return false }
    }
    if let harness = json["harness"] {
      guard let kind = harness as? String, matches(ContainerMigration.harnessKindPattern, kind)
      else { return false }
    }
    return true
  }

  private func applyPreferences(_ old: [String: Any]?) -> Bool {
    guard let old = old else { return false }
    // Only what this app itself set: a lookup by key also finds the system's.
    let own = defaults.persistentDomain(forName: bundle) ?? [:]
    let cleared = Set(own[ContainerMigration.clearedKey] as? [String] ?? [])
    let catalogIndexes = Set(ContainerMigration.catalogPrefixes.map { "\($0).index" })
    var wrote = false
    for (key, value) in old
    where !key.hasPrefix("NS") && !key.hasPrefix("Apple")
      && key != ContainerMigration.clearedKey && !cleared.contains(key)
    {
      if catalogIndexes.contains(key), let oldIds = value as? [String] {
        let prefix = String(key.dropLast(".index".count))
        let ownIds = own[key] as? [String]
        var merged = ownIds ?? []
        var seen = Set(merged)
        for id in oldIds
        where !seen.contains(id) && merged.count < ContainerMigration.maxProfiles
          && own["\(prefix).retired.\(id)"] == nil
          && matches(ContainerMigration.profileIdPattern, id)
        {
          let itemKey = "\(prefix).item.\(id)"
          let candidate = own[itemKey] ?? old[itemKey]
          guard isValidProfileRecord(candidate, expectedId: id) else { continue }
          if own[itemKey] == nil && !cleared.contains(itemKey), let record = old[itemKey] {
            defaults.set(record, forKey: itemKey)
          }
          merged.append(id)
          seen.insert(id)
        }
        if ownIds != nil || !merged.isEmpty {
          defaults.set(merged, forKey: key)
          wrote = true
        }
        continue
      }
      if own[key] == nil {
        defaults.set(value, forKey: key)
        wrote = true
      }
    }
    return wrote
  }

  /// Nil where there is nothing; every other failure is one, as a system that
  /// denies access to the container must not read as an empty one.
  private func kind(_ url: URL) throws -> FileAttributeType? {
    do {
      return try files.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType
    } catch CocoaError.fileReadNoSuchFile {
      return nil
    } catch CocoaError.fileNoSuchFile {
      return nil
    }
  }

  /// Merges missing attachment-pin owners from `oldFile` into `existingFile`
  /// while keeping every owner already recorded in `existingFile`. Throws if
  /// either file cannot be decoded as a JSON object so old blobs are never
  /// imported alongside an unreadable pin map.
  private func mergedPinsData(from oldFile: URL, existing existingFile: URL) throws -> PinsMerge {
    let oldData = try Data(contentsOf: oldFile)
    let newData = try Data(contentsOf: existingFile)
    guard
      let oldRaw = try JSONSerialization.jsonObject(with: oldData, options: []) as? [String: Any],
      let newRaw = try JSONSerialization.jsonObject(with: newData, options: []) as? [String: Any]
    else { throw CocoaError(.fileReadCorruptFile) }
    var merged = newRaw
    var added = false
    for (owner, value) in oldRaw where merged[owner] == nil {
      guard let list = value as? [Any] else { continue }
      let digests = list.compactMap { item -> String? in
        guard let digest = item as? String,
          matches(ContainerMigration.sha256Pattern, digest)
        else { return nil }
        return digest
      }
      if !digests.isEmpty {
        merged[owner] = digests
        added = true
      }
    }
    guard added else { return .unchanged }
    return .merged(try JSONSerialization.data(withJSONObject: merged, options: [.sortedKeys]))
  }

  /// Copies only entries absent from `existing` (plus merged `cw2_blobs/pins.json`)
  /// into `staged`, so a failure or Skip leaves the active support directory free
  /// of partial copies.
  private func stage(_ source: URL, into staged: URL, existing: URL, relPrefix: String = "") throws
    -> Bool
  {
    guard try kind(source) == .typeDirectory else { return false }
    var copiedAny = false
    for name in try files.contentsOfDirectory(atPath: source.path).sorted() {
      let rel = relPrefix.isEmpty ? name : "\(relPrefix)/\(name)"
      let from = source.appendingPathComponent(name)
      let there = existing.appendingPathComponent(name)
      let temp = staged.appendingPathComponent(name)
      switch try kind(from) {
      case .typeDirectory?:
        if let existingType = try kind(there), existingType != .typeDirectory { continue }
        if try stage(from, into: temp, existing: there, relPrefix: rel) {
          copiedAny = true
        }
      case .typeRegular?:
        if try kind(there) != nil {
          if rel == "cw2_blobs/pins.json",
            case .merged(let merged) = try mergedPinsData(from: from, existing: there)
          {
            try files.createDirectory(
              at: temp.deletingLastPathComponent(), withIntermediateDirectories: true)
            try merged.write(to: temp, options: .atomic)
            copiedAny = true
          }
          continue
        }
        try files.createDirectory(
          at: temp.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.copyItem(at: from, to: temp)
        copiedAny = true
      default: continue
      }
    }
    return copiedAny
  }

  /// Publishes `staged` into `target`: one atomic directory rename when `target`
  /// does not exist yet, or a persisted journaled merge that rolls back on error
  /// or after an interrupted process.
  private func publish(from staged: URL, into target: URL) throws -> Bool {
    guard try kind(staged) == .typeDirectory else { return false }
    if try kind(target) == nil {
      try files.createDirectory(
        at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
      try files.moveItem(at: staged, to: target)
      return true
    }
    let journal = CommitJournal()
    try journal.save(to: journalFile)
    do {
      let moved = try commit(from: staged, into: target, relPrefix: "", journal: journal)
      try? removeIfExists(backupDir)
      try? removeIfExists(journalFile)
      return moved
    } catch {
      try? journal.rollback(
        using: files, support: support, backupDir: backupDir, journalFile: journalFile)
      throw error
    }
  }

  private func commit(from staged: URL, into target: URL, relPrefix: String, journal: CommitJournal)
    throws -> Bool
  {
    guard try kind(staged) == .typeDirectory else { return false }
    if try kind(target) == nil {
      try files.createDirectory(at: target, withIntermediateDirectories: true)
      journal.createdDirs.append(relPrefix)
      try journal.save(to: journalFile)
    }
    for name in try files.contentsOfDirectory(atPath: target.path)
    where name.hasPrefix(ContainerMigration.partial) {
      try files.removeItem(at: target.appendingPathComponent(name))
    }
    var movedAny = false
    for name in try files.contentsOfDirectory(atPath: staged.path).sorted() {
      let rel = relPrefix.isEmpty ? name : "\(relPrefix)/\(name)"
      let from = staged.appendingPathComponent(name)
      let to = target.appendingPathComponent(name)
      switch try kind(from) {
      case .typeDirectory?:
        if let there = try kind(to), there != .typeDirectory { continue }
        if try commit(from: from, into: to, relPrefix: rel, journal: journal) {
          movedAny = true
        }
      case .typeRegular?:
        if try kind(to) != nil {
          if rel == "cw2_blobs/pins.json" {
            let previous = try Data(contentsOf: to)
            let backupName = UUID().uuidString
            try files.createDirectory(at: backupDir, withIntermediateDirectories: true)
            try previous.write(to: backupDir.appendingPathComponent(backupName), options: .atomic)
            journal.replacedFiles.append(["rel": rel, "backup": backupName])
            try journal.save(to: journalFile)
            let copy = target.appendingPathComponent(
              ContainerMigration.partial + UUID().uuidString)
            try files.moveItem(at: from, to: copy)
            do {
              _ = try files.replaceItemAt(to, withItemAt: copy)
            } catch {
              try? files.removeItem(at: copy)
              throw error
            }
            movedAny = true
          }
          continue
        }
        journal.movedFiles.append(rel)
        try journal.save(to: journalFile)
        let copy = target.appendingPathComponent(ContainerMigration.partial + UUID().uuidString)
        try files.moveItem(at: from, to: copy)
        do {
          try files.moveItem(at: copy, to: to)
        } catch {
          try? files.removeItem(at: copy)
          throw error
        }
        movedAny = true
      default: continue
      }
    }
    return movedAny
  }
}

/// Dart decides when: before it reads any storage.
final class ContainerMigrationChannel {
  private let channel: FlutterMethodChannel

  /// The first read may wait for the user to answer the system.
  private let queue = DispatchQueue(
    label: "com.verseles.codewalk.migration", qos: .userInitiated)

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(
      name: "com.verseles.codewalk/v2-container-migration", binaryMessenger: messenger)
    let migration = ContainerMigration(
      bundle: Bundle.main.bundleIdentifier ?? "com.verseles.codewalk",
      home: FileManager.default.homeDirectoryForCurrentUser, defaults: .standard)
    channel.setMethodCallHandler { [queue] call, result in
      queue.async {
        let answer: Any?
        switch call.method {
        case "migrate": answer = migration.migrate().rawValue
        case "skip":
          do {
            try migration.skip()
            answer = nil
          } catch {
            answer = FlutterError(
              code: "migration_rollback_failed",
              message: "Could not roll back partial migration data",
              details: nil)
          }
        case "retry":
          migration.retry()
          answer = nil
        default: answer = FlutterMethodNotImplemented
        }
        DispatchQueue.main.async { result(answer) }
      }
    }
  }
}

import Foundation
import XCTest

@testable import codewalk

/// What the builds without the sandbox bring from the container (#249).
final class ContainerMigrationTests: XCTestCase {
  private let files = FileManager.default
  private var bundle = ""
  private var home: URL!
  private var defaults: UserDefaults!

  private var old: URL {
    return home.appendingPathComponent("Library/Containers/\(bundle)/Data/Library")
  }
  private var support: URL {
    return home.appendingPathComponent("Library/Application Support/\(bundle)")
  }

  override func setUpWithError() throws {
    bundle = "com.verseles.codewalk.test-" + UUID().uuidString
    home = files.temporaryDirectory.appendingPathComponent(bundle)
    defaults = try XCTUnwrap(UserDefaults(suiteName: bundle))
    try files.createDirectory(at: home, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws {
    defaults.removePersistentDomain(forName: bundle)
    try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: old.path)
    try? files.setAttributes(
      [.posixPermissions: 0o700], ofItemAtPath: support.appendingPathComponent("zeta").path)
    try files.removeItem(at: home)
  }

  private func migration() -> ContainerMigration {
    return ContainerMigration(bundle: bundle, home: home, defaults: defaults)
  }

  private func write(_ text: String, _ url: URL) throws {
    try files.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try text.write(to: url, atomically: true, encoding: .utf8)
  }

  private func text(_ path: String) -> String? {
    return try? String(contentsOf: support.appendingPathComponent(path), encoding: .utf8)
  }

  private func seed() throws {
    let folder = old.appendingPathComponent("Application Support/\(bundle)")
    try write("draft", folder.appendingPathComponent("cw2_payloads/a.json"))
    try write("model", folder.appendingPathComponent("stt/one/model.bin"))
    try write("cache", old.appendingPathComponent("Caches/big"))
    let plist: [String: Any] = [
      "cw2.schema": 1, "cw2.list": ["a", "b"], "NSWindow Frame": "x", "AppleLanguages": ["pt"],
    ]
    let file = old.appendingPathComponent("Preferences/\(bundle).plist")
    try files.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
      .write(to: file)
  }

  func testAFreshInstallHasNothingToBring() {
    XCTAssertEqual(migration().migrate(), .nothing)
    XCTAssertFalse(files.fileExists(atPath: support.path))
    XCTAssertEqual(defaults.string(forKey: ContainerMigration.stateKey), "done")
  }

  func testItCopiesPreferencesAndSupportFilesAndKeepsTheContainer() throws {
    try seed()
    XCTAssertEqual(migration().migrate(), .done)
    XCTAssertEqual(text("cw2_payloads/a.json"), "draft")
    XCTAssertEqual(text("stt/one/model.bin"), "model")
    XCTAssertEqual(defaults.integer(forKey: "cw2.schema"), 1)
    XCTAssertEqual(defaults.stringArray(forKey: "cw2.list"), ["a", "b"])
    let own = try XCTUnwrap(defaults.persistentDomain(forName: bundle))
    XCTAssertNil(own["NSWindow Frame"])
    XCTAssertNil(own["AppleLanguages"])
    XCTAssertFalse(files.fileExists(atPath: support.appendingPathComponent("big").path))
    XCTAssertTrue(
      files.fileExists(
        atPath: old.appendingPathComponent("Application Support/\(bundle)/cw2_payloads/a.json").path))
  }

  func testWhatIsNewerStaysAndASecondStartCopiesNothing() throws {
    try seed()
    try write("newer", support.appendingPathComponent("cw2_payloads/a.json"))
    defaults.set(["new"], forKey: "cw2.list")
    XCTAssertEqual(migration().migrate(), .done)
    XCTAssertEqual(text("cw2_payloads/a.json"), "newer")
    XCTAssertEqual(defaults.stringArray(forKey: "cw2.list"), ["new"])
    try files.removeItem(at: support.appendingPathComponent("stt"))
    XCTAssertEqual(migration().migrate(), .nothing)
    XCTAssertNil(text("stt/one/model.bin"))
  }

  func testAContainerThatCannotBeReadFailsAndTheNextTryFinishes() throws {
    try seed()
    // What an interrupted copy left behind.
    try write("half", support.appendingPathComponent("cw2_payloads/.cw2-migrating-x"))
    try files.setAttributes([.posixPermissions: 0o000], ofItemAtPath: old.path)
    XCTAssertEqual(migration().migrate(), .failed)
    XCTAssertNil(defaults.string(forKey: ContainerMigration.stateKey))
    try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: old.path)
    XCTAssertEqual(migration().migrate(), .done)
    XCTAssertEqual(text("cw2_payloads/a.json"), "draft")
    XCTAssertNil(text("cw2_payloads/.cw2-migrating-x"))
  }

  func testDamagedPreferencesFail() throws {
    try seed()
    try write("not a list", old.appendingPathComponent("Preferences/\(bundle).plist"))
    XCTAssertEqual(migration().migrate(), .failed)
    XCTAssertNil(text("stt/one/model.bin"))
    XCTAssertNil(text("cw2_payloads/a.json"))
    try migration().skip()
    XCTAssertNil(text("stt/one/model.bin"))
  }

  func testStartingWithoutTheOldDataWaitsForARetryThatKeepsWhatIsNewer() throws {
    try seed()
    try migration().skip()
    XCTAssertEqual(migration().migrate(), .skipped)
    XCTAssertNil(text("cw2_payloads/a.json"))
    defaults.set(["new"], forKey: "cw2.list")
    migration().retry()
    XCTAssertEqual(migration().migrate(), .done)
    XCTAssertEqual(text("cw2_payloads/a.json"), "draft")
    XCTAssertEqual(defaults.stringArray(forKey: "cw2.list"), ["new"])
    XCTAssertEqual(migration().migrate(), .nothing)
  }

  func testRetryMergesProfileCatalogIndexesAndHonorsRetiredMarkers() throws {
    try seed()
    let plist: [String: Any] = [
      "cw2.endpointProfiles.index": [
        "old_keep1", "old_retired", "shared_id", "bad id!", "old_missing", "old_bad_json",
        "old_bad_url", "old_blank_label",
      ],
      "cw2.endpointProfiles.item.old_keep1":
        "{\"id\":\"old_keep1\",\"label\":\"Old Keep\",\"url\":\"http://127.0.0.1:1\"}",
      "cw2.endpointProfiles.item.old_bad_json": "{not json",
      "cw2.endpointProfiles.item.old_bad_url":
        "{\"id\":\"old_bad_url\",\"label\":\"Bad Url\",\"url\":\"ftp://127.0.0.1:21\"}",
      "cw2.endpointProfiles.item.old_blank_label":
        "{\"id\":\"old_blank_label\",\"label\":\"   \",\"url\":\"http://127.0.0.1:2\"}",
      "cw2.endpointProfiles.item.shared_id":
        "{\"id\":\"shared_id\",\"label\":\"Old\",\"url\":\"http://127.0.0.1:2\"}",
    ]
    let file = old.appendingPathComponent("Preferences/\(bundle).plist")
    try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
      .write(to: file)
    defaults.set(["new_one1", "shared_id"], forKey: "cw2.endpointProfiles.index")
    defaults.set(
      "{\"id\":\"shared_id\",\"label\":\"New\",\"url\":\"http://127.0.0.1:3\"}",
      forKey: "cw2.endpointProfiles.item.shared_id")
    defaults.set("retired-v1", forKey: "cw2.endpointProfiles.retired.old_retired")
    XCTAssertEqual(migration().migrate(), .done)
    XCTAssertEqual(
      defaults.stringArray(forKey: "cw2.endpointProfiles.index"),
      ["new_one1", "shared_id", "old_keep1"])
    XCTAssertEqual(
      defaults.string(forKey: "cw2.endpointProfiles.item.old_keep1"),
      "{\"id\":\"old_keep1\",\"label\":\"Old Keep\",\"url\":\"http://127.0.0.1:1\"}")
    XCTAssertEqual(
      defaults.string(forKey: "cw2.endpointProfiles.item.shared_id"),
      "{\"id\":\"shared_id\",\"label\":\"New\",\"url\":\"http://127.0.0.1:3\"}")
  }

  func testCommitFailureRollsBackMovedFiles() throws {
    let folder = old.appendingPathComponent("Application Support/\(bundle)")
    try write("first", folder.appendingPathComponent("alpha/keep.txt"))
    try write("blocked", folder.appendingPathComponent("zeta/blocked.txt"))
    try write("new", support.appendingPathComponent("existing.txt"))
    let blockedDir = support.appendingPathComponent("zeta")
    try files.createDirectory(at: blockedDir, withIntermediateDirectories: true)
    try files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: blockedDir.path)
    XCTAssertEqual(migration().migrate(), .failed)
    XCTAssertNil(text("alpha/keep.txt"))
    XCTAssertEqual(text("existing.txt"), "new")
  }

  func testRetryMergesBlobPinsAndHonorsExplicitlyClearedKeys() throws {
    try seed()
    let oldDigest = String(repeating: "a", count: 64)
    let newDigest = String(repeating: "b", count: 64)
    let folder = old.appendingPathComponent("Application Support/\(bundle)")
    try write("{\"oldDraft\":[\"\(oldDigest)\"],\"shared\":[\"\(oldDigest)\"]}",
      folder.appendingPathComponent("cw2_blobs/pins.json"))
    try write("{\"newDraft\":[\"\(newDigest)\"],\"shared\":[\"\(newDigest)\"]}",
      support.appendingPathComponent("cw2_blobs/pins.json"))
    let plist: [String: Any] = ["cw2.settings.locale": "pt", "cw2.settings.themeMode": "dark"]
    let file = old.appendingPathComponent("Preferences/\(bundle).plist")
    try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
      .write(to: file)
    defaults.set(["cw2.settings.locale"], forKey: ContainerMigration.clearedKey)
    XCTAssertEqual(migration().migrate(), .done)
    XCTAssertNil(defaults.string(forKey: "cw2.settings.locale"))
    XCTAssertEqual(defaults.string(forKey: "cw2.settings.themeMode"), "dark")
    XCTAssertNil(defaults.object(forKey: ContainerMigration.clearedKey))
    let pinsData = try Data(contentsOf: support.appendingPathComponent("cw2_blobs/pins.json"))
    let pins = try XCTUnwrap(
      JSONSerialization.jsonObject(with: pinsData) as? [String: [String]])
    XCTAssertEqual(pins["oldDraft"], [oldDigest])
    XCTAssertEqual(pins["newDraft"], [newDigest])
    XCTAssertEqual(pins["shared"], [newDigest])
  }

  func testInterruptedCommitJournalRollsBackOnSkipAndUnreadablePinsFail() throws {
    try write("partial", support.appendingPathComponent("alpha/partial.txt"))
    let journal = support.deletingLastPathComponent()
      .appendingPathComponent("\(bundle).cw2-commit-journal.json")
    try write(
      "{\"movedFiles\":[\"alpha/partial.txt\"],\"createdDirs\":[\"alpha\"],\"replacedFiles\":[]}",
      journal)
    try migration().skip()
    XCTAssertNil(text("alpha/partial.txt"))
    XCTAssertFalse(files.fileExists(atPath: journal.path))

    migration().retry()
    let folder = old.appendingPathComponent("Application Support/\(bundle)")
    try write("{\"old\":[]}", folder.appendingPathComponent("cw2_blobs/pins.json"))
    try write("{corrupt", support.appendingPathComponent("cw2_blobs/pins.json"))
    try write("blob", folder.appendingPathComponent("cw2_blobs/newblob.bin"))
    XCTAssertEqual(migration().migrate(), .failed)
    XCTAssertNil(text("cw2_blobs/newblob.bin"))
  }
}

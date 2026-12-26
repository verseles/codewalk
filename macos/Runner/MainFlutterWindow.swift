import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = IncomingFilesView.container(of: flutterViewController)
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }
}

/// Takes files dragged from other apps (#738). It holds the Flutter view, and
/// lies behind it: every click, cursor and screen reader request finds Flutter
/// first, as without it, while a drag that no view above takes comes here.
class IncomingFilesView: NSView {
  /// All that one drop holds. `letGo` alone frees it.
  private final class Batch {
    /// Files of the user's whose access was started.
    var scoped: [URL] = []

    /// Where other apps write the files they promised.
    var folder: URL?

    /// Files still to be written there, as far as is known.
    var missing = 0
    var arrived: [(order: Int, path: String)] = []
    var failed = false
    var told = false
    var released = false
    var deadline: Timer?
  }

  private let channel: FlutterMethodChannel

  /// Dart's last word on whether a drop here would go in.
  private var accepted = false

  /// The drops Dart has not released.
  private var batches: [Int: Batch] = [:]
  private var lastDrop = 0
  private var ending: NSObjectProtocol?

  /// Runs what is told of the promised files.
  private let promises = OperationQueue()

  /// How long other apps may take to write what they promised: less than Dart
  /// waits, so that one that never ends keeps out no other.
  private static let writtenWithin: TimeInterval = 90

  /// How long after one failed, since the count of those to come may be off.
  private static let writtenAfterFailure: TimeInterval = 10

  static func container(of controller: FlutterViewController) -> NSViewController {
    let channel = FlutterMethodChannel(
      name: "com.verseles.codewalk/v2-incoming-files",
      binaryMessenger: controller.engine.binaryMessenger)
    let view = IncomingFilesView(frame: controller.view.frame, channel: channel)
    let container = NSViewController()
    container.view = view
    container.addChild(controller)
    controller.view.frame = view.bounds
    controller.view.autoresizingMask = [.width, .height]
    view.addSubview(controller.view)
    return container
  }

  init(frame: NSRect, channel: FlutterMethodChannel) {
    self.channel = channel
    super.init(frame: frame)
    registerForDraggedTypes(
      [.fileURL]
        + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) })
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "accept":
        self?.accepted = call.arguments as? Bool ?? false
        result(nil)
      case "release":
        if let id = call.arguments as? Int { self?.release(id) }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    // The app ends without freeing its views.
    ending = NotificationCenter.default.addObserver(
      forName: NSApplication.willTerminateNotification, object: nil, queue: nil
    ) { [weak self] _ in self?.close() }
  }

  deinit {
    if let ending = ending { NotificationCenter.default.removeObserver(ending) }
    close()
  }

  /// No drop is heard of any more, and what each one holds is let go.
  private func close() {
    channel.setMethodCallHandler(nil)
    promises.cancelAllOperations()
    for batch in batches.values { IncomingFilesView.letGo(batch, whole: true) }
    batches.removeAll()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not used")
  }

  /// Flutter counts from the top.
  override var isFlipped: Bool { return true }

  private func position(_ sender: NSDraggingInfo) -> [String: Any] {
    let point = convert(sender.draggingLocation, from: nil)
    return ["x": Double(point.x), "y": Double(point.y)]
  }

  private func answer(_ sender: NSDraggingInfo) -> NSDragOperation {
    return accepted && sender.draggingSourceOperationMask.contains(.copy) ? .copy : []
  }

  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    return draggingUpdated(sender)
  }

  override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
    channel.invokeMethod("over", arguments: position(sender))
    return answer(sender)
  }

  override func draggingExited(_ sender: NSDraggingInfo?) {
    channel.invokeMethod("left", arguments: nil)
  }

  override func draggingEnded(_ sender: NSDraggingInfo) {
    channel.invokeMethod("left", arguments: nil)
  }

  override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
    return !answer(sender).isEmpty
  }

  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    if answer(sender).isEmpty { return false }
    lastDrop += 1
    let id = lastDrop
    var dropped = position(sender)
    dropped["id"] = id
    channel.invokeMethod("dropped", arguments: dropped)
    read(sender.draggingPasteboard, id: id)
    return true
  }

  /// Tells Dart the files of `pasteboard`. The one reader of its files.
  private func read(_ pasteboard: NSPasteboard, id: Int) {
    let urls =
      pasteboard.readObjects(
        forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    if !urls.isEmpty {
      // The sandbox lets the app read them while this access lasts.
      let batch = Batch()
      batch.scoped = urls.filter { $0.startAccessingSecurityScopedResource() }
      batches[id] = batch
      let files = urls.map { url -> [String: Any] in
        ["path": ((url as NSURL).filePathURL ?? url).path]
      }
      tell(id, files: files, refused: [])
      return
    }
    let receivers =
      pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil)
      as? [NSFilePromiseReceiver] ?? []
    if receivers.isEmpty {
      tell(id, files: [], refused: ["notAFile"])
      return
    }
    receive(receivers, id: id)
  }

  /// Files that exist nowhere yet, as an image of Photos or a mail's
  /// attachment: the other app writes them to a folder of their own. Dart
  /// sweeps those of runs that ended abruptly at its start, by the prefix.
  private func receive(_ receivers: [NSFilePromiseReceiver], id: Int) {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("cw2_incoming_" + UUID().uuidString, isDirectory: true)
    do {
      try FileManager.default.createDirectory(
        at: folder, withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700])
    } catch {
      tell(id, files: [], refused: ["unreadable"])
      return
    }
    let batch = Batch()
    batch.folder = folder
    batches[id] = batch
    for (order, receiver) in receivers.enumerated() {
      receiver.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: promises) {
        [weak self] url, error in
        DispatchQueue.main.async {
          IncomingFilesView.written(batch, order: order, url: url, error: error)
          if batch.missing <= 0 {
            self?.finish(id, batch)
          } else if error != nil {
            self?.expect(id, batch, within: IncomingFilesView.writtenAfterFailure)
          }
        }
      }
    }
    // Their names are known once they were asked for; their types may be told
    // once for several files. What is written is told on this same queue, so
    // never before this.
    batch.missing = receivers.reduce(0) {
      $0 + max(1, $1.fileNames.isEmpty ? $1.fileTypes.count : $1.fileNames.count)
    }
    expect(id, batch, within: IncomingFilesView.writtenWithin)
  }

  /// One promised file is there, or will not be. It does not need the view,
  /// which may be gone: a copy nobody waits for goes at once.
  private static func written(_ batch: Batch, order: Int, url: URL, error: Error?) {
    batch.missing -= 1
    if error != nil {
      batch.failed = true
    } else if batch.told {
      try? FileManager.default.removeItem(at: url)
    } else {
      batch.arrived.append((order: order, path: url.path))
    }
    if batch.released { letGo(batch) }
  }

  private func expect(_ id: Int, _ batch: Batch, within limit: TimeInterval) {
    if batch.told { return }
    batch.deadline?.invalidate()
    batch.deadline = Timer.scheduledTimer(withTimeInterval: limit, repeats: false) {
      [weak self] _ in self?.finish(id, batch)
    }
  }

  /// Tells Dart of the promised files that came, once.
  private func finish(_ id: Int, _ batch: Batch) {
    if batch.told { return }
    batch.told = true
    batch.deadline?.invalidate()
    tell(
      id,
      files: batch.arrived.sorted { $0.order < $1.order }.map { ["path": $0.path] },
      refused: batch.failed || batch.missing > 0 ? ["unreadable"] : [])
  }

  private func tell(_ id: Int, files: [[String: Any]], refused: [String]) {
    channel.invokeMethod("files", arguments: ["id": id, "files": files, "refused": refused])
  }

  private func release(_ id: Int) {
    guard let batch = batches.removeValue(forKey: id) else { return }
    IncomingFilesView.letGo(batch)
  }

  /// Frees what `batch` holds. A folder still being written to loses only what
  /// is there, and goes with the last file, unless the app is ending: `whole`.
  private static func letGo(_ batch: Batch, whole: Bool = false) {
    batch.released = true
    batch.told = true
    batch.deadline?.invalidate()
    batch.scoped.forEach { $0.stopAccessingSecurityScopedResource() }
    batch.scoped = []
    batch.arrived.forEach { try? FileManager.default.removeItem(atPath: $0.path) }
    batch.arrived = []
    if let folder = batch.folder, whole || batch.missing <= 0 {
      try? FileManager.default.removeItem(at: folder)
      batch.folder = nil
    }
  }
}

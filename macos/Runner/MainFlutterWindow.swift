import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = IncomingFilesView.container(of: flutterViewController)
    self.setFrame(windowFrame, display: true)

    // The keyboard goes to Flutter's own view, inside the one its controller
    // has, and not to the container around them.
    let shown = flutterViewController.view
    self.initialFirstResponder = shown.subviews.first ?? shown

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }
}

/// Takes files dragged from other apps (#738). It holds the Flutter view, and
/// lies behind it: every click, cursor and screen reader request finds Flutter
/// first, as without it, while a drag that no view above takes comes here.
class IncomingFilesView: NSView {
  /// One app's promise of a file, or of several.
  private final class Writer {
    let receiver: NSFilePromiseReceiver
    var arrived: [String] = []
    var answers = 0
    var failed = false

    init(_ receiver: NSFilePromiseReceiver) { self.receiver = receiver }

    /// Files still to be written, asked anew each time: their names may be
    /// known only by then, and types may be told once for several files. One
    /// that failed before it had any name writes nothing.
    var missing: Int {
      let names = receiver.fileNames.count
      if names == 0 && failed { return 0 }
      return max(1, names == 0 ? receiver.fileTypes.count : names) - answers
    }
  }

  /// All that one drop holds. `letGo` alone frees it.
  private final class Batch {
    /// The user's own files.
    var urls: [URL] = []

    /// Those whose access was started.
    var scoped: [URL] = []

    /// Where other apps write the files they promised.
    var folder: URL?

    /// The apps that write there.
    var writers: [Writer] = []
    var writing: Bool { return writers.contains { $0.missing > 0 } }
    var failed = false
    var told = false
    var released = false
    var deadline: Timer?
  }

  private let channel: FlutterMethodChannel

  /// Dart's last word on whether a drop here would go in.
  private var accepted = false

  /// The drops Dart has not released, and those still written to.
  private var batches: [Int: Batch] = [:]
  private var lastDrop = 0
  private var ending: NSObjectProtocol?

  /// Runs what is told of the promised files.
  private let promises = OperationQueue()

  /// How long after the drop other apps may take to write what they promised:
  /// less than Dart waits, so that one that never ends keeps out no other.
  private static let writtenWithin: TimeInterval = 90

  private static let promiseTypes = NSFilePromiseReceiver.readableDraggedTypes.map {
    NSPasteboard.PasteboardType($0)
  }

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
    registerForDraggedTypes([.fileURL] + IncomingFilesView.promiseTypes)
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
    var receivers =
      pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil)
      as? [NSFilePromiseReceiver] ?? []
    let promising = (pasteboard.pasteboardItems ?? []).filter {
      $0.availableType(from: IncomingFilesView.promiseTypes) != nil
    }
    let onlyPromised = promising.filter { $0.availableType(from: [.fileURL]) == nil }
    if !urls.isEmpty && promising.count == receivers.count {
      // A file that is both there and promised goes in once, as it is there.
      // When the two lists do not match, one twice is better than one lost.
      receivers = zip(receivers, promising)
        .filter { $1.availableType(from: [.fileURL]) == nil }.map { $0.0 }
    }
    if urls.isEmpty && receivers.isEmpty {
      tell(id, files: [], refused: ["notAFile"])
      return
    }
    let batch = Batch()
    batches[id] = batch
    batch.urls = urls
    // A promise that could not be read is told of.
    batch.failed = receivers.count < onlyPromised.count
    // The sandbox lets the app read them while this access lasts.
    batch.scoped = urls.filter { $0.startAccessingSecurityScopedResource() }
    if !receivers.isEmpty { receive(receivers, id: id, batch) }
    if !batch.writing { finish(id, batch) }
  }

  /// Files that exist nowhere yet, as an image of Photos or a mail's
  /// attachment: the other app writes them to a folder of their own. Dart
  /// sweeps those of runs that ended abruptly at its start, by the prefix.
  private func receive(_ receivers: [NSFilePromiseReceiver], id: Int, _ batch: Batch) {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("cw2_incoming_" + UUID().uuidString, isDirectory: true)
    do {
      try FileManager.default.createDirectory(
        at: folder, withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700])
    } catch {
      batch.failed = true
      return
    }
    batch.folder = folder
    batch.writers = receivers.map { Writer($0) }
    for writer in batch.writers {
      writer.receiver.receivePromisedFiles(
        atDestination: folder, options: [:], operationQueue: promises
      ) { [weak self] url, error in
        DispatchQueue.main.async {
          IncomingFilesView.written(batch, writer, url: url, error: error)
          if !batch.writing { self?.finish(id, batch) }
          self?.forget(id, batch)
        }
      }
    }
    // One limit for all, counted from the drop; nothing moves it.
    batch.deadline = Timer.scheduledTimer(
      withTimeInterval: IncomingFilesView.writtenWithin, repeats: false
    ) { [weak self] _ in self?.finish(id, batch) }
  }

  /// One promised file is there, or will not be. It does not need the view,
  /// which may be gone: a copy nobody waits for goes at once.
  private static func written(_ batch: Batch, _ writer: Writer, url: URL, error: Error?) {
    writer.answers += 1
    if error != nil {
      writer.failed = true
    } else if batch.told {
      try? FileManager.default.removeItem(at: url)
    } else {
      writer.arrived.append(url.path)
    }
    if batch.released { letGo(batch) }
  }

  /// Tells Dart of the files that are there, once.
  private func finish(_ id: Int, _ batch: Batch) {
    if batch.told { return }
    batch.told = true
    batch.deadline?.invalidate()
    let failed = batch.failed || batch.writing || batch.writers.contains { $0.failed }
    let paths =
      batch.urls.map { (($0 as NSURL).filePathURL ?? $0).path }
      + batch.writers.flatMap { $0.arrived }
    tell(id, files: paths.map { ["path": $0] }, refused: failed ? ["unreadable"] : [])
  }

  private func tell(_ id: Int, files: [[String: Any]], refused: [String]) {
    channel.invokeMethod("files", arguments: ["id": id, "files": files, "refused": refused])
  }

  private func release(_ id: Int) {
    guard let batch = batches[id] else { return }
    IncomingFilesView.letGo(batch)
    forget(id, batch)
  }

  /// A drop is remembered until its folder is gone, so that `close` finds it.
  private func forget(_ id: Int, _ batch: Batch) {
    if batch.released && batch.folder == nil { batches[id] = nil }
  }

  /// Frees what `batch` holds. A folder still being written to loses only what
  /// is there, and goes with the last file, unless the app is ending: `whole`.
  private static func letGo(_ batch: Batch, whole: Bool = false) {
    batch.released = true
    batch.told = true
    batch.deadline?.invalidate()
    batch.scoped.forEach { $0.stopAccessingSecurityScopedResource() }
    batch.scoped = []
    for writer in batch.writers {
      writer.arrived.forEach { try? FileManager.default.removeItem(atPath: $0) }
      writer.arrived = []
    }
    if let folder = batch.folder, whole || !batch.writing {
      try? FileManager.default.removeItem(at: folder)
      batch.folder = nil
    }
  }
}

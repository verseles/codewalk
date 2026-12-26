import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    IncomingFilesView.attach(to: flutterViewController)

    super.awakeFromNib()
  }
}

/// Takes files dragged from other apps (#738). It lies over the Flutter view,
/// sees nothing but such drags, and passes every other event on to it.
class IncomingFilesView: NSView {
  /// What one drop holds until Dart releases it.
  private struct Batch {
    var scoped: [URL] = []
    var folder: URL?
  }

  private let channel: FlutterMethodChannel

  /// Dart's last word on whether a drop here would go in.
  private var accepted = false
  private var batches: [Int: Batch] = [:]
  private var lastDrop = 0

  /// Where other apps write the files they promised.
  private let promises = OperationQueue()

  static func attach(to controller: FlutterViewController) {
    let channel = FlutterMethodChannel(
      name: "com.verseles.codewalk/v2-incoming-files",
      binaryMessenger: controller.engine.binaryMessenger)
    let view = IncomingFilesView(frame: controller.view.bounds, channel: channel)
    view.autoresizingMask = [.width, .height]
    controller.view.addSubview(view)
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
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not used")
  }

  /// Flutter counts from the top.
  override var isFlipped: Bool { return true }

  /// As the Flutter view: the click that brings the window forward counts.
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { return true }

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
      batches[id] = Batch(scoped: urls.filter { $0.startAccessingSecurityScopedResource() })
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
  /// deletes it with the batch, and sweeps older ones at its start by the
  /// prefix.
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
    batches[id] = Batch(folder: folder)
    // Each promise answers once per file, in any order.
    let expected = receivers.reduce(0) { $0 + max(1, $1.fileTypes.count) }
    var answers = 0
    var arrived: [(order: Int, path: String)] = []
    var refused: [String] = []
    for (order, receiver) in receivers.enumerated() {
      receiver.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: promises) {
        [weak self] url, error in
        DispatchQueue.main.async {
          answers += 1
          if error == nil {
            arrived.append((order: order, path: url.path))
          } else {
            refused.append("unreadable")
          }
          if answers == expected {
            let files = arrived.sorted { $0.order < $1.order }.map { ["path": $0.path] }
            self?.tell(id, files: files, refused: refused, folder: folder)
          }
        }
      }
    }
  }

  private func tell(_ id: Int, files: [[String: Any]], refused: [String], folder: URL? = nil) {
    var arguments: [String: Any] = ["id": id, "files": files, "refused": refused]
    if let folder = folder { arguments["folder"] = folder.path }
    channel.invokeMethod("files", arguments: arguments)
  }

  private func release(_ id: Int) {
    guard let batch = batches.removeValue(forKey: id) else { return }
    batch.scoped.forEach { $0.stopAccessingSecurityScopedResource() }
  }
}

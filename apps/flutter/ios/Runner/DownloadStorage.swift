import AVFoundation
import Flutter
import UIKit
import UniformTypeIdentifiers

final class DownloadStorage: NSObject, FlutterPlugin, UIDocumentPickerDelegate {
  private let registrar: FlutterPluginRegistrar
  private var picked: ((URL?) -> Void)?

  private init(_ registrar: FlutterPluginRegistrar) {
    self.registrar = registrar
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "com.byarchitect.linkstow/downloads", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(DownloadStorage(registrar), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let arguments = call.arguments as? [String: Any]
    switch call.method {
    case "pickFolder":
      let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
      present(picker, result: result) { folder in
        guard folder.startAccessingSecurityScopedResource() else {
          result(Self.folderError)
          return
        }
        defer { folder.stopAccessingSecurityScopedResource() }
        do {
          let bookmark = try folder.bookmarkData(
            options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
          result(["id": bookmark.base64EncodedString(), "name": folder.lastPathComponent])
        } catch {
          result(Self.folderError)
        }
      }
    case "releaseFolder":
      // Dropping the stored bookmark is sufficient. Access is scoped to each copy.
      result(nil)
    case "combineTracks":
      guard let video = arguments?["video"] as? String,
        let audio = arguments?["audio"] as? String,
        let output = arguments?["output"] as? String
      else {
        result(Self.combineError)
        return
      }
      DispatchQueue.global(qos: .userInitiated).async {
        Self.combineTracks(video: video, audio: audio, output: output, result: result)
      }
    case "save":
      guard let path = arguments?["path"] as? String else {
        result(FlutterError(code: "save_failed", message: "Missing file", details: nil))
        return
      }
      let source = URL(fileURLWithPath: path)
      if let id = arguments?["folder"] as? String {
        DispatchQueue.global(qos: .userInitiated).async {
          let name = Self.copy(source, to: id)
          DispatchQueue.main.async {
            if let name = name {
              result(name)
            } else {
              result(Self.folderError)
            }
          }
        }
      } else {
        let picker = UIDocumentPickerViewController(forExporting: [source], asCopy: true)
        present(picker, result: result) { result($0.lastPathComponent) }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private static var folderError: FlutterError {
    FlutterError(code: "folder_unavailable", message: "Cannot use this folder", details: nil)
  }

  private static var combineError: FlutterError {
    FlutterError(code: "combine_failed", message: "Cannot combine video and sound", details: nil)
  }

  /// Copy the original audio and video tracks without re-encoding.
  private static func combineTracks(
    video: String, audio: String, output: String, result: @escaping FlutterResult
  ) {
    func finish(_ success: Bool) {
      DispatchQueue.main.async { result(success ? nil : Self.combineError) }
    }
    let movie = AVMutableComposition()
    for (path, type) in [(video, AVMediaType.video), (audio, AVMediaType.audio)] {
      let asset = AVURLAsset(url: URL(fileURLWithPath: path))
      guard let source = asset.tracks(withMediaType: type).first,
        let track = movie.addMutableTrack(
          withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid)
      else { return finish(false) }
      do {
        try track.insertTimeRange(source.timeRange, of: source, at: .zero)
        if type == .video { track.preferredTransform = source.preferredTransform }
      } catch {
        return finish(false)
      }
    }
    guard let exporter = AVAssetExportSession(
      asset: movie, presetName: AVAssetExportPresetPassthrough
    ) else { return finish(false) }
    exporter.outputURL = URL(fileURLWithPath: output)
    exporter.outputFileType = .mp4
    exporter.exportAsynchronously { finish(exporter.status == .completed) }
  }

  private static func copy(_ source: URL, to id: String) -> String? {
    var stale = false
    guard let data = Data(base64Encoded: id),
      let folder = try? URL(
        resolvingBookmarkData: data, options: [], relativeTo: nil,
        bookmarkDataIsStale: &stale),
      folder.startAccessingSecurityScopedResource()
    else { return nil }
    defer { folder.stopAccessingSecurityScopedResource() }

    // Files can be managed by another app or a cloud provider.
    var saved: String?
    var error: NSError?
    NSFileCoordinator().coordinate(writingItemAt: folder, options: [], error: &error) { directory in
      let manager = FileManager.default
      var destination = directory.appendingPathComponent(source.lastPathComponent)
      let stem = source.deletingPathExtension().lastPathComponent
      var number = 1
      while manager.fileExists(atPath: destination.path) {
        destination = directory.appendingPathComponent("\(stem) (\(number)).\(source.pathExtension)")
        number += 1
      }
      do {
        try manager.copyItem(at: source, to: destination)
        saved = destination.lastPathComponent
      } catch {
        // Fall back to the system export picker while the source is still available.
      }
    }
    return saved
  }

  private func present(
    _ picker: UIDocumentPickerViewController, result: @escaping FlutterResult,
    onPick: @escaping (URL) -> Void
  ) {
    guard picked == nil, let presenter = registrar.viewController,
      presenter.presentedViewController == nil
    else {
      result(FlutterError(code: "picker_unavailable", message: "Cannot open Files", details: nil))
      return
    }
    picked = { url in
      if let url = url {
        onPick(url)
      } else {
        result(nil)
      }
    }
    picker.delegate = self
    presenter.present(picker, animated: true)
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    let callback = picked
    picked = nil
    callback?(urls.first)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    documentPicker(controller, didPickDocumentsAt: [])
  }
}

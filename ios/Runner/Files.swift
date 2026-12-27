import AVFoundation
import Flutter
import QuickLook
import UIKit

/// Показывает файл внутри приложения и уменьшает видео перед отправкой.
final class Files: NSObject, QLPreviewControllerDataSource {
  private let channel: FlutterMethodChannel
  private var shown: URL?

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "svoi/files", binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] request, result in
      let args = request.arguments as? [String: Any]
      guard let self, let path = args?["path"] as? String else { return result(nil) }
      let file = URL(fileURLWithPath: path)
      switch request.method {
      case "open": result(self.open(file))
      case "shrink": self.shrink(file, result)
      default: result(FlutterMethodNotImplemented)
      }
    }
  }

  private func open(_ file: URL) -> Bool {
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    guard QLPreviewController.canPreview(file as NSURL),
      var top = scene?.windows.first(where: { $0.isKeyWindow })?.rootViewController
    else { return false }
    while let next = top.presentedViewController { top = next }
    shown = file
    let preview = QLPreviewController()
    preview.dataSource = self
    top.present(preview, animated: true)
    return true
  }

  func numberOfPreviewItems(in controller: QLPreviewController) -> Int { shown == nil ? 0 : 1 }

  func previewController(_ controller: QLPreviewController, previewItemAt index: Int)
    -> QLPreviewItem
  { shown! as NSURL }

  /// Видео 720p: в чате не отличить, а уходит в несколько раз быстрее.
  /// Место съёмки при этом стирается.
  private func shrink(_ file: URL, _ result: @escaping FlutterResult) {
    guard
      let export = AVAssetExportSession(
        asset: AVURLAsset(url: file), presetName: AVAssetExportPreset1280x720)
    else { return result(nil) }
    let target = FileManager.default.temporaryDirectory
      .appendingPathComponent("small-\(UUID().uuidString).mp4")
    export.outputURL = target
    export.outputFileType = .mp4
    export.shouldOptimizeForNetworkUse = true
    export.metadataItemFilter = .forSharing()
    export.exportAsynchronously {
      let done = export.status == .completed
      if !done { try? FileManager.default.removeItem(at: target) }
      DispatchQueue.main.async { result(done ? target.path : nil) }
    }
  }
}

import AVFoundation
import Flutter
import QuickLook
import UIKit

/// Показывает файл внутри приложения и уменьшает видео перед отправкой.
final class Files: NSObject, QLPreviewControllerDataSource {
  private let channel: FlutterMethodChannel
  private var shown: URL?
  private weak var preview: UIViewController?
  private var busy = UIBackgroundTaskIdentifier.invalid

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "svoi/files", binaryMessenger: messenger)
    super.init()
    // Открытый файл не должен остаться поверх замка.
    NotificationCenter.default.addObserver(
      forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
    ) { [weak self] _ in self?.close() }
    // Разговор рисует само приложение, под документом его не было бы видно.
    NotificationCenter.default.addObserver(
      forName: Phone.callStarted, object: nil, queue: .main
    ) { [weak self] _ in self?.close() }
    channel.setMethodCallHandler { [weak self] request, result in
      let args = request.arguments as? [String: Any]
      if request.method == "busy" {
        self?.work(args?["on"] as? Bool ?? false)
        return result(nil)
      }
      if request.method == "secret" {
        // Ключ и пароль не уходят на другие устройства с тем же Apple ID и
        // сами исчезают из буфера.
        UIPasteboard.general.setItems(
          [["public.utf8-plain-text": args?["text"] as? String ?? ""]],
          options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(180)])
        return result(nil)
      }
      guard let self, let path = args?["path"] as? String else { return result(nil) }
      let file = URL(fileURLWithPath: path)
      switch request.method {
      case "open": result(self.open(file))
      case "common": self.common(file, result)
      case "probe": self.probe(file, result)
      case "shrink": self.shrink(file, AVAssetExportPreset1280x720, result)
      // Короткий ролик не пережимаем, только убираем из него место съёмки.
      case "clean": self.shrink(file, AVAssetExportPresetPassthrough, result)
      case "local":
        // Переписка вернётся с сервера, в копию iCloud ей не нужно.
        var folder = file
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    }
  }

  /// Закрывает документ вместе со всем, что открыто поверх него.
  private func close() {
    preview?.presentingViewController?.dismiss(animated: false)
  }

  /// Просит iOS дать дослать начатое, когда приложение свернули.
  private func work(_ on: Bool) {
    if busy != .invalid {
      UIApplication.shared.endBackgroundTask(busy)
      busy = .invalid
    }
    guard on else { return }
    busy = UIApplication.shared.beginBackgroundTask { [weak self] in self?.work(false) }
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
    self.preview = preview
    return true
  }

  func numberOfPreviewItems(in controller: QLPreviewController) -> Int { shown == nil ? 0 : 1 }

  func previewController(_ controller: QLPreviewController, previewItemAt index: Int)
    -> QLPreviewItem
  { shown! as NSURL }

  /// Проверка: что скажет сам AVPlayer, без Flutter.
  private var probes: [AVPlayer] = []
  private func probe(_ file: URL, _ result: @escaping FlutterResult) {
    let item = AVPlayerItem(asset: AVURLAsset(url: file))
    let player = AVPlayer(playerItem: item)
    probes = [player]
    let from = Date()
    func look() {
      let past = Date().timeIntervalSince(from)
      if item.status != .unknown || past > 12 {
        result(
          "состояние \(item.status.rawValue) за \(past) c, ошибка \(String(describing: item.error)), звук \(AVAudioSession.sharedInstance().category.rawValue)")
        probes = []
        return
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { look() }
    }
    look()
  }

  /// Откроется ли видео на любом телефоне: H.264, а не HEVC или HDR.
  private func common(_ file: URL, _ result: @escaping FlutterResult) {
    let asset = AVURLAsset(url: file)
    Task {
      var plain = true
      for track in (try? await asset.loadTracks(withMediaType: .video)) ?? [] {
        for format in (try? await track.load(.formatDescriptions)) ?? []
        where CMFormatDescriptionGetMediaSubType(format) != kCMVideoCodecType_H264 {
          plain = false
        }
      }
      let answer = plain
      await MainActor.run { result(answer) }
    }
  }

  /// Видео 720p: в чате не отличить, а уходит в несколько раз быстрее.
  /// Место съёмки при этом стирается.
  private func shrink(_ file: URL, _ preset: String, _ result: @escaping FlutterResult) {
    guard
      let export = AVAssetExportSession(asset: AVURLAsset(url: file), presetName: preset)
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

import AVFoundation
import CallKit
import CryptoKit
import Flutter
import PushKit
import UIKit
import UserNotifications

/// Системный экран вызова и уведомления. Что происходит со звонком, решает
/// приложение (lib/phone.dart), здесь только разговор с iOS.
final class Phone: NSObject {
  static let callStarted = Notification.Name("ru.svoi.callStarted")

  private struct Known {
    let id: String
    var outgoing: Bool
    var video = false
    var answered = false
    /// У повторных вызовов группового звонка номер один и тот же.
    let attempt = UUID()
  }

  private let channel: FlutterMethodChannel
  private let provider: CXProvider
  private let controller = CXCallController()
  private let registry = PKPushRegistry(queue: .main)
  private var calls: [UUID: Known] = [:]

  /// Приложение после запуска ещё не слушает: события ждут его здесь.
  private var ready = false
  private var waiting: [(String, [String: Any])] = []
  private var token: String?
  private var voip: String?
  private(set) var openRoom: String?
  private var hot = false

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "svoi/phone", binaryMessenger: messenger)
    let settings = CXProviderConfiguration()
    settings.supportsVideo = true
    settings.maximumCallGroups = 1
    settings.maximumCallsPerCallGroup = 1
    settings.supportedHandleTypes = [.generic]
    // Журнал звонков уходит в iCloud, семейным разговорам там не место.
    settings.includesCallsInRecents = false
    provider = CXProvider(configuration: settings)
    super.init()
    provider.setDelegate(self, queue: nil)
    channel.setMethodCallHandler { [weak self] request, result in
      switch request.method {
      case "trouble": return Phone.trouble(result)
      case "route": return result(Phone.route(AVAudioSession.sharedInstance()))
      case "fix": Phone.openSettings()
      default: break
      }
      self?.handle(request.method, request.arguments as? [String: Any] ?? [:])
      result(nil)
    }
    registry.delegate = self
    registry.desiredPushTypes = [.voIP]
    for name in [
      ProcessInfo.thermalStateDidChangeNotification,
      Notification.Name.NSProcessInfoPowerStateDidChange,
    ] {
      NotificationCenter.default.addObserver(
        forName: name, object: nil, queue: .main
      ) { [weak self] _ in self?.tellHeat() }
    }
    tellHeat()
  }

  /// Телефон нагрелся или включено энергосбережение: видео в звонке станет
  /// проще. Повторять то же самое незачем.
  private func tellHeat() {
    let info = ProcessInfo.processInfo
    let hot = info.isLowPowerModeEnabled
      || info.thermalState == .serious || info.thermalState == .critical
    if hot == self.hot { return }
    self.hot = hot
    send("hot", ["on": hot])
  }

  func send(_ method: String, _ args: [String: Any]) {
    if ready {
      channel.invokeMethod(method, arguments: args)
    } else {
      waiting.append((method, args))
    }
  }

  func gotToken(_ data: Data) {
    token = Phone.hex(data)
    send("token", ["value": token!])
  }

  private func handle(_ method: String, _ args: [String: Any]) {
    let id = args["id"] as? String ?? ""
    let name = args["name"] as? String ?? "Свои"
    let video = args["video"] as? Bool ?? false
    let uuid = Phone.uuid(id)
    switch method {
    case "ready":
      ready = true
      let queue = waiting
      waiting = []
      queue.forEach { channel.invokeMethod($0.0, arguments: $0.1) }
    case "settle":
      settle()
    case "leave":
      UIApplication.shared.unregisterForRemoteNotifications()
      UIApplication.shared.applicationIconBadgeNumber = 0
      UNUserNotificationCenter.current().removeAllDeliveredNotifications()
    case "room":
      openRoom = args["room"] as? String
    case "clear":
      clear(args["room"] as? String, unread: args["unread"] as? Int ?? 0)
    case "incoming":
      report(id, name: name, video: video)
    case "outgoing":
      // Вызов уже на системном экране: это не новый звонок, а ответ.
      if let call = calls[uuid] {
        if !call.outgoing, !call.answered { request(CXAnswerCallAction(call: uuid)) }
        return
      }
      calls[uuid] = Known(id: id, outgoing: true, video: video)
      let action = CXStartCallAction(call: uuid, handle: CXHandle(type: .generic, value: name))
      action.isVideo = video
      request(action)
    case "answered":
      // Ответили кнопкой в приложении: звук отдаст только система.
      guard let call = calls[uuid], !call.outgoing, !call.answered else { return }
      request(CXAnswerCallAction(call: uuid))
    case "talking":
      if calls[uuid]?.outgoing == true {
        provider.reportOutgoingCall(with: uuid, connectedAt: nil)
      }
    case "ended":
      guard calls.removeValue(forKey: uuid) != nil else { return }
      provider.reportCall(with: uuid, endedAt: nil, reason: .remoteEnded)
    default:
      break
    }
  }

  private func settle() {
    UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) {
      _, error in
      if let error { NSLog("Свои: уведомления не разрешены: %@", error.localizedDescription) }
      DispatchQueue.main.async {
        UIApplication.shared.registerForRemoteNotifications()
        // Микрофон спрашиваем заранее: на заблокированном экране система
        // вопроса не покажет, и первый же вызов оборвался бы сразу.
        if UIApplication.shared.applicationState == .active {
          AVAudioSession.sharedInstance().requestRecordPermission { _ in }
        }
      }
    }
    if let token { send("token", ["value": token]) }
    if let voip { send("voip", ["value": voip]) }
  }

  /// Что мешает уведомлениям: пусто, если всё разрешено.
  private static func trouble(_ result: @escaping FlutterResult) {
    UNUserNotificationCenter.current().getNotificationSettings { settings in
      let answer: String?
      switch settings.authorizationStatus {
      case .denied: answer = "off"
      case .notDetermined: answer = nil
      default: answer = settings.alertSetting == .disabled ? "off" : nil
      }
      DispatchQueue.main.async { result(answer) }
    }
  }

  private static func openSettings() {
    if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
      UIApplication.shared.open(url)
    }
  }

  /// Ответ и отказ уходят на сервер уже после закрытия системного экрана:
  /// без этого iPhone усыпит приложение раньше.
  private func stayAwake(_ seconds: Double) {
    var task = UIBackgroundTaskIdentifier.invalid
    let finish = {
      guard task != .invalid else { return }
      UIApplication.shared.endBackgroundTask(task)
      task = .invalid
    }
    task = UIApplication.shared.beginBackgroundTask(expirationHandler: finish)
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: finish)
  }

  private func clear(_ room: String?, unread: Int) {
    UIApplication.shared.applicationIconBadgeNumber = unread
    let center = UNUserNotificationCenter.current()
    center.getDeliveredNotifications { shown in
      let old = shown.filter { $0.request.content.userInfo["room_id"] as? String == room }
      center.removeDeliveredNotifications(withIdentifiers: old.map { $0.request.identifier })
    }
  }

  private func report(
    _ id: String, name: String, video: Bool, done: @escaping () -> Void = {}
  ) {
    let uuid = Phone.uuid(id)
    let isNew = calls[uuid] == nil
    if isNew { calls[uuid] = Known(id: id, outgoing: false, video: video) }
    if isNew, let attempt = calls[uuid]?.attempt {
      // Если приложение так и не ответило, экран вызова не должен остаться.
      DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
        guard let self, let call = self.calls[uuid], call.attempt == attempt,
          !call.answered, !call.outgoing
        else { return }
        self.calls[uuid] = nil
        self.provider.reportCall(with: uuid, endedAt: nil, reason: .unanswered)
      }
    }
    let update = CXCallUpdate()
    update.remoteHandle = CXHandle(type: .generic, value: name)
    update.localizedCallerName = name
    update.hasVideo = video
    update.supportsHolding = false
    update.supportsGrouping = false
    update.supportsUngrouping = false
    update.supportsDTMF = false
    // Вызов мог уже прийти через сам чат. Apple всё равно ждёт отчёта о
    // каждом пробуждении, а повтор с тем же номером второй раз не звонит.
    provider.reportNewIncomingCall(with: uuid, update: update) { [weak self] error in
      DispatchQueue.main.async {
        if let error, isNew {
          // Например, включён режим «Не беспокоить».
          NSLog("Свои: вызов не показан: %@", error.localizedDescription)
          self?.calls[uuid] = nil
        }
        done()
      }
    }
  }

  private func request(_ action: CXAction) {
    controller.request(CXTransaction(action: action)) { error in
      if let error { NSLog("Свои: система не приняла звонок: %@", error.localizedDescription) }
    }
  }

  private func prepareSound(video: Bool) {
    do {
      try AVAudioSession.sharedInstance().setCategory(
        .playAndRecord, mode: video ? .videoChat : .voiceChat, options: [.allowBluetooth])
    } catch {
      NSLog("Свои: звук не подготовлен: %@", error.localizedDescription)
    }
  }

  private static func hex(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
  }

  /// Один и тот же звонок узнаётся, откуда бы он ни пришёл.
  private static func uuid(_ id: String) -> UUID {
    let h = Array(SHA256.hash(data: Data(id.utf8)))
    return UUID(
      uuid: (
        h[0], h[1], h[2], h[3], h[4], h[5], h[6], h[7],
        h[8], h[9], h[10], h[11], h[12], h[13], h[14], h[15]
      ))
  }
}

extension Phone: PKPushRegistryDelegate {
  func pushRegistry(
    _ registry: PKPushRegistry, didUpdate credentials: PKPushCredentials, for type: PKPushType
  ) {
    voip = Phone.hex(credentials.token)
    send("voip", ["value": voip!])
  }

  func pushRegistry(
    _ registry: PKPushRegistry, didReceiveIncomingPushWith payload: PKPushPayload,
    for type: PKPushType, completion: @escaping () -> Void
  ) {
    let data = payload.dictionaryPayload
    let id = data["call_id"] as? String ?? UUID().uuidString
    report(
      id, name: data["name"] as? String ?? "Свои", video: data["video"] as? Bool ?? false,
      done: completion)
    send("woken", ["id": id])
  }
}

extension Phone: CXProviderDelegate {
  func providerDidReset(_ provider: CXProvider) {
    let lost = calls.values
    calls = [:]
    lost.forEach { send("end", ["id": $0.id]) }
    send("sound", ["on": false])
  }

  func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
    prepareSound(video: action.isVideo)
    provider.reportOutgoingCall(with: action.callUUID, startedConnectingAt: nil)
    action.fulfill()
  }

  func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
    guard let call = calls[action.callUUID] else { return action.fail() }
    calls[action.callUUID]?.answered = true
    NotificationCenter.default.post(name: Phone.callStarted, object: nil)
    prepareSound(video: call.video)
    send("answer", ["id": call.id])
    action.fulfill()
    // Приложение не запустилось: пустой разговор не должен висеть на экране.
    DispatchQueue.main.asyncAfter(deadline: .now() + 25) { [weak self] in
      guard let self, !self.ready, self.calls.removeValue(forKey: action.callUUID) != nil
      else { return }
      self.waiting.removeAll { $0.0 == "answer" }
      self.provider.reportCall(with: action.callUUID, endedAt: nil, reason: .failed)
    }
  }

  func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
    if let call = calls.removeValue(forKey: action.callUUID) {
      stayAwake(20)
      send("end", ["id": call.id])
    }
    action.fulfill()
  }

  func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
    if let call = calls[action.callUUID] {
      send("mute", ["id": call.id, "on": action.isMuted])
    }
    action.fulfill()
  }

  func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
    // Куда пошёл звук и в каком режиме: без этого жалобу «не слышно» не
    // разобрать. Названий устройств здесь нет, только их вид.
    send("sound", ["on": true, "route": Phone.route(audioSession)])
  }

  /// Выход, вход, категория и режим звука одной строкой. Названий устройств
  /// здесь нет, только их вид.
  static func route(_ session: AVAudioSession) -> String {
    let outputs = session.currentRoute.outputs.map { $0.portType.rawValue }
    let inputs = session.currentRoute.inputs.map { $0.portType.rawValue }
    let out = outputs.isEmpty ? "нет выхода" : outputs.joined(separator: "+")
    let inp = inputs.isEmpty ? "нет входа" : inputs.joined(separator: "+")
    return "\(out) / \(inp), \(session.category.rawValue), \(session.mode.rawValue)"
  }

  func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
    send("sound", ["on": false])
  }
}

import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate {
  /// Приложение живёт и без экрана: вызов будит его, когда iPhone заблокирован.
  let engine = FlutterEngine(name: "svoi", project: nil, allowHeadlessExecution: true)
  private(set) var phone: Phone!
  private var files: Files!

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Вызов iOS отдаёт сразу после запуска, до плагинов и экрана.
    engine.run()
    phone = Phone(messenger: engine.binaryMessenger)
    files = Files(messenger: engine.binaryMessenger)
    GeneratedPluginRegistrant.register(with: engine)
    let call = FlutterMethodChannel(name: "svoi/call", binaryMessenger: engine.binaryMessenger)
    call.setMethodCallHandler { request, result in
      let args = request.arguments as? [String: Any]
      switch request.method {
      case "ear":
        // У уха экран гаснет сам: щека не нажмёт на кнопки.
        UIDevice.current.isProximityMonitoringEnabled = args?["on"] as? Bool ?? false
        result(nil)
      case "stop":
        UIDevice.current.isProximityMonitoringEnabled = false
        result(nil)
      case "start":
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    let done = super.application(application, didFinishLaunchingWithOptions: launchOptions)
    UNUserNotificationCenter.current().delegate = self
    return done
  }

  override func application(
    _ application: UIApplication,
    didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
  ) {
    phone.gotToken(deviceToken)
    super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: deviceToken)
  }

  override func application(
    _ application: UIApplication,
    didFailToRegisterForRemoteNotificationsWithError error: Error
  ) {
    NSLog("Свои: Apple не дала адрес для уведомлений: %@", error.localizedDescription)
    super.application(application, didFailToRegisterForRemoteNotificationsWithError: error)
  }

  /// Сообщение будит приложение ненадолго: за это время оно забирает новое и
  /// отвечает отправителю «дошло до телефона».
  override func application(
    _ application: UIApplication,
    didReceiveRemoteNotification userInfo: [AnyHashable: Any],
    fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
  ) {
    phone.send("news", [:])
    DispatchQueue.main.asyncAfter(deadline: .now() + 20) { completionHandler(.newData) }
  }

  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    let room = notification.request.content.userInfo["room_id"] as? String
    // Открытый чат и так на глазах.
    completionHandler(room != nil && room == phone.openRoom ? [] : [.banner, .list, .sound, .badge])
  }

  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    if let room = response.notification.request.content.userInfo["room_id"] as? String {
      phone.send("open", ["room": room])
    }
    completionHandler()
  }
}

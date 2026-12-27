import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let call = FlutterMethodChannel(
      name: "svoi/call", binaryMessenger: engineBridge.applicationRegistrar.messenger())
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
  }
}

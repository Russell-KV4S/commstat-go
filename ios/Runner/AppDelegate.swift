
import Flutter
import UIKit
import UniformTypeIdentifiers
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let notifications = CommStatNotifications()
  private let directedFile = DirectedFileAccess()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    let result = super.application(application, didFinishLaunchingWithOptions: launchOptions)
    UNUserNotificationCenter.current().delegate = notifications
    return result
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let channel = FlutterMethodChannel(
      name: "com.commstatgo/field_alerts",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler(notifications.handle)
    let logChannel = FlutterMethodChannel(
      name: "com.commstatgo/directed_log",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    logChannel.setMethodCallHandler(directedFile.handle)
  }
}

private final class CommStatNotifications: NSObject, UNUserNotificationCenterDelegate {
  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let center = UNUserNotificationCenter.current()
    switch call.method {
    case "requestPermission":
      center.requestAuthorization(options: [.alert, .sound]) { allowed, error in
        DispatchQueue.main.async {
          if let error {
            result(FlutterError(code: "notification_permission", message: error.localizedDescription, details: nil))
          } else {
            result(allowed)
          }
        }
      }
    case "show":
      guard let args = call.arguments as? [String: Any],
        let id = args["id"] as? Int,
        let title = args["title"] as? String,
        let body = args["body"] as? String
      else {
        result(FlutterError(code: "invalid_alert", message: "The notification is missing required fields.", details: nil))
        return
      }
      let content = UNMutableNotificationContent()
      content.title = title
      content.body = body
      content.sound = .default
      center.add(UNNotificationRequest(identifier: "traffic-\(id)", content: content, trigger: nil)) { error in
        DispatchQueue.main.async {
          if let error {
            result(FlutterError(code: "notification_delivery", message: error.localizedDescription, details: nil))
          } else {
            result(nil)
          }
        }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    if #available(iOS 14.0, *) {
      completionHandler([.banner, .list, .sound])
    } else {
      completionHandler([.alert, .sound])
    }
  }
}

private final class DirectedFileAccess: NSObject, UIDocumentPickerDelegate {
  private var pickerReply: FlutterResult?
  private let reader = DispatchQueue(label: "com.commstatgo.directed-log", qos: .utility)

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "choose":
      choose(result)
    case "stat":
      guard let args = call.arguments as? [String: Any],
        let token = args["token"] as? String,
        let bookmark = Data(base64Encoded: token)
      else {
        result(nil)
        return
      }
      reader.async {
        let stats = self.stat(bookmark)
        DispatchQueue.main.async { result(stats) }
      }
    case "read":
      guard let args = call.arguments as? [String: Any],
        let token = args["token"] as? String,
        let bookmark = Data(base64Encoded: token),
        let offset = args["offset"] as? NSNumber,
        let limit = args["limit"] as? Int,
        offset.int64Value >= 0, (1...262144).contains(limit)
      else {
        result(FlutterError(code: "invalid_log_request", message: "Invalid log read request.", details: nil))
        return
      }
      reader.async {
        do {
          let bytes = try self.read(bookmark, offset: offset.uint64Value, limit: limit)
          DispatchQueue.main.async { result(FlutterStandardTypedData(bytes: bytes)) }
        } catch {
          DispatchQueue.main.async {
            result(FlutterError(code: "log_unavailable", message: "The selected log could not be read.", details: nil))
          }
        }
      }
    case "release":
      // This app holds a security scope only while coordinating an individual read.
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func choose(_ result: @escaping FlutterResult) {
    guard pickerReply == nil else {
      result(FlutterError(code: "picker_open", message: "A file picker is already open.", details: nil))
      return
    }
    guard var top = UIApplication.shared.connectedScenes
      .compactMap({ $0 as? UIWindowScene })
      .filter({ $0.activationState == .foregroundActive })
      .flatMap({ $0.windows }).first(where: { $0.isKeyWindow })?.rootViewController
    else {
      result(FlutterError(code: "picker_unavailable", message: "The file picker is unavailable.", details: nil))
      return
    }
    while let presented = top.presentedViewController { top = presented }
    let picker: UIDocumentPickerViewController
    if #available(iOS 14.0, *) {
      picker = UIDocumentPickerViewController(forOpeningContentTypes: [.plainText], asCopy: false)
    } else {
      picker = UIDocumentPickerViewController(documentTypes: ["public.plain-text"], in: .open)
    }
    picker.delegate = self
    pickerReply = result
    top.present(picker, animated: true)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    let reply = pickerReply
    pickerReply = nil
    reply?(nil)
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    let reply = pickerReply
    pickerReply = nil
    guard let url = urls.first else {
      reply?(nil)
      return
    }
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    do {
      let bookmark = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
      reply?(["token": bookmark.base64EncodedString(), "name": url.lastPathComponent])
    } catch {
      reply?(FlutterError(code: "file_link_failed", message: "The provider could not grant continuing access to this file.", details: nil))
    }
  }

  private func stat(_ bookmark: Data) -> [String: Int64]? {
    var stale = false
    guard let url = try? URL(resolvingBookmarkData: bookmark, options: .withoutUI,
      relativeTo: nil, bookmarkDataIsStale: &stale) else {
      return nil
    }
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
      let size = values.fileSize else {
      return nil
    }
    let modifiedMs = Int64((values.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000)
    return ["size": Int64(size), "modified": modifiedMs]
  }

  private func read(_ bookmark: Data, offset: UInt64, limit: Int) throws -> Data {
    var stale = false
    let url = try URL(resolvingBookmarkData: bookmark, options: .withoutUI,
      relativeTo: nil, bookmarkDataIsStale: &stale)
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    var coordinationError: NSError?
    var bytes: Result<Data, Error> = .failure(CocoaError(.fileReadUnknown))
    NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { file in
      bytes = Result {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let length = try handle.seekToEnd()
        if offset >= length { return Data() }
        try handle.seek(toOffset: offset)
        return try handle.read(upToCount: limit) ?? Data()
      }
    }
    if let coordinationError { throw coordinationError }
    return try bytes.get()
  }
}

import Foundation

#if os(iOS)
import Flutter
#elseif os(macOS)
import AppKit
import FlutterMacOS
#endif

/// iOS and macOS entry point of fluent_tts.
///
/// Flutter creates one of these per Flutter engine. It owns nothing but the
/// channels: every call is forwarded to `SpeechEngine.shared`, and the events
/// of the utterances it submitted come back through `send`.
public final class FluentTtsPlugin: NSObject, FlutterPlugin, FlutterStreamHandler, SpeechEventSink {
  private let engine = SpeechEngine.shared
  private var eventSink: FlutterEventSink?

  public static func register(with registrar: FlutterPluginRegistrar) {
    #if os(iOS)
    let messenger = registrar.messenger()
    #else
    let messenger = registrar.messenger
    #endif

    let instance = FluentTtsPlugin()
    let methods = FlutterMethodChannel(name: "fluent_tts/methods", binaryMessenger: messenger)
    registrar.addMethodCallDelegate(instance, channel: methods)
    let events = FlutterEventChannel(name: "fluent_tts/events", binaryMessenger: messenger)
    events.setStreamHandler(instance)
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "speak":
      guard let request = SpeechEngine.Request(args) else {
        result(Self.badArguments("id and text are required."))
        return
      }
      engine.speak(request, owner: self)
      result(nil)
    case "synthesizeToFile":
      guard let request = SpeechEngine.Request(args), let path = args["path"] as? String else {
        result(Self.badArguments("id, text and path are required."))
        return
      }
      engine.synthesizeToFile(request, path: path, owner: self)
      result(nil)
    case "stop":
      engine.stop(owner: self)
      result(nil)
    case "pause":
      result(engine.pause(owner: self))
    case "resume":
      result(engine.resume(owner: self))
    case "getVoices":
      result(engine.voices(refresh: args["refresh"] as? Bool ?? false))
    case "getOutputVolume":
      result(engine.outputVolume())
    case "configureAudio":
      #if os(iOS)
      if args["backgroundPlayback"] as? Bool ?? false {
        let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String]
        if !(modes ?? []).contains("audio") {
          result(
            FlutterError(
              code: "background_not_set_up",
              message:
                "Reading in the background needs the audio background mode. In the app's "
                + "ios/Runner/Info.plist add: <key>UIBackgroundModes</key>"
                + "<array><string>audio</string></array>",
              details: nil))
          return
        }
      }
      #endif
      engine.configure(
        manageSession: args["manageAudioSession"] as? Bool ?? true,
        respectSilentMode: args["respectSilentMode"] as? Bool ?? false,
        otherAudio: SpeechEngine.OtherAudio(rawValue: args["otherAudio"] as? String ?? "")
          ?? .duck,
        customSession: SpeechEngine.CustomSession(args["iosSession"] as? [String: Any]),
        mediaControls: args["mediaControls"] as? Bool ?? false,
        mediaTitle: args["mediaTitle"] as? String)
      result(nil)
    case "openVoiceSettings":
      result(Self.openVoiceSettings())
    case "getDefaultVoice":
      result(engine.defaultVoiceId(language: args["language"] as? String))
    case "getOutputDirectory":
      result(engine.outputDirectory())
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// Opens the system screen where voices are installed. Only macOS lets an
  /// app do that; iOS has no link to its voice settings.
  private static func openVoiceSettings() -> Bool {
    #if os(macOS)
    // Accessibility > Read & Speak (called Spoken Content before macOS 26),
    // where the system voice is chosen and more voices are downloaded. The
    // pane's address changed when System Preferences became System Settings.
    let pane: String
    if #available(macOS 13.0, *) {
      pane = "com.apple.Accessibility-Settings.extension?TextToSpeech"
    } else {
      pane = "com.apple.preference.universalaccess?TextToSpeech"
    }
    guard let url = URL(string: "x-apple.systempreferences:" + pane) else { return false }
    return NSWorkspace.shared.open(url)
    #else
    return false
    #endif
  }

  private static func badArguments(_ message: String) -> FlutterError {
    FlutterError(code: "bad_arguments", message: message, details: nil)
  }

  // MARK: - SpeechEventSink

  func send(_ event: [String: Any]) {
    eventSink?(event)
  }

  // MARK: - FlutterStreamHandler

  public func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink)
    -> FlutterError?
  {
    eventSink = events
    return nil
  }

  public func onCancel(withArguments arguments: Any?) -> FlutterError? {
    eventSink = nil
    return nil
  }
}

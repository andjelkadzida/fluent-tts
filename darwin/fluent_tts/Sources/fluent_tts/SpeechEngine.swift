import AVFoundation
import MediaPlayer

/// Receives the events of the utterances one Flutter engine submitted.
protocol SpeechEventSink: AnyObject {
  func send(_ event: [String: Any])
}

/// The single speech engine of the process, built on AVSpeechSynthesizer.
///
/// There is one synthesizer (and one audio session) per app, so there is
/// exactly one `SpeechEngine` no matter how many Flutter engines are running.
/// Each `FluentTtsPlugin` is a thin adapter that forwards channel calls here
/// and receives the events of its own utterances back.
///
/// The engine handles one utterance at a time; the queue lives in Dart.
/// When several Flutter engines speak at once they take turns: a request from
/// one engine waits while another engine's utterance is in progress, and only
/// replaces an utterance of its own.
///
/// All state is confined to the main thread.
final class SpeechEngine: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
  static let shared = SpeechEngine()

  /// What the Dart side asks for with `speak` or `synthesizeToFile`.
  struct Request {
    let id: String
    let text: String
    let voiceId: String?
    let language: String?
    let rate: Float
    let pitch: Float
    let volume: Float

    init?(_ args: [String: Any]) {
      guard let id = args["id"] as? String, let text = args["text"] as? String else { return nil }
      self.id = id
      self.text = text
      voiceId = args["voiceId"] as? String
      language = args["language"] as? String
      rate = (args["rate"] as? NSNumber)?.floatValue ?? 1
      pitch = (args["pitch"] as? NSNumber)?.floatValue ?? 1
      volume = (args["volume"] as? NSNumber)?.floatValue ?? 1
    }
  }

  /// What other apps' audio does while speaking. Mirrors Dart's `OtherAudio`.
  enum OtherAudio: String {
    case duck, mix, interrupt
  }

  /// An audio session spelled out by the app. Mirrors Dart's
  /// `IosAudioSession`; the strings are the Dart enum names.
  struct CustomSession {
    let category: String
    let options: [String]
    let mode: String

    init?(_ map: [String: Any]?) {
      guard let map = map, let category = map["category"] as? String else { return nil }
      self.category = category
      options = map["options"] as? [String] ?? []
      mode = map["mode"] as? String ?? "standard"
    }
  }

  /// The utterance being spoken.
  private struct Spoken {
    let id: String
    let utterance: AVSpeechUtterance
    weak var owner: SpeechEventSink?
  }

  /// The file being rendered.
  private struct Render {
    let id: String
    weak var owner: SpeechEventSink?
  }

  /// A request of another Flutter engine, waiting for its turn.
  private struct Waiting {
    let request: Request
    /// Destination file, or nil to speak.
    let path: String?
    weak var owner: SpeechEventSink?
  }

  /// Output state of one file render. Touched only from the synthesizer's
  /// callback queue.
  private final class FileSink {
    var file: AVAudioFile?
    var failed = false
  }

  /// The audio session is released this long after speech ends. Releasing
  /// straight away fails while the synthesizer still holds the output, and
  /// would make music jump up and down between two queued utterances.
  private static let sessionLinger: TimeInterval = 0.4

  private let synthesizer = AVSpeechSynthesizer()
  /// Created on first use; most apps never render to a file.
  private lazy var fileSynthesizer = AVSpeechSynthesizer()

  private var spoken: Spoken?
  private var render: Render?
  /// At most one entry per Flutter engine, oldest first.
  private var waiting: [Waiting] = []

  /// The Flutter engine whose utterance or render is in progress.
  private var currentOwner: SpeechEventSink? {
    spoken?.owner ?? render?.owner
  }
  /// Resolved voices, so repeated utterances skip the system lookup.
  private var voiceCache: [String: AVSpeechSynthesisVoice] = [:]

  // Audio behaviour, set through `configure`. Only iOS has an audio session
  // and a silent switch; macOS ignores these.
  private var manageSession = true
  private var respectSilentMode = false
  private var otherAudio = OtherAudio.duck
  /// Set when the app wants full control of the session's category.
  private var customSession: CustomSession?
  private var categoryApplied = false
  private var sessionActive = false
  /// True while a phone call or Siri has paused us and we expect to continue.
  private var interrupted = false

  // Headset, Bluetooth and system media controls.
  private var mediaControls = false
  private var mediaTitle: String?
  private var remoteCommandsInstalled = false

  private override init() {
    super.init()
    synthesizer.delegate = self
    #if os(iOS)
    NotificationCenter.default.addObserver(
      self, selector: #selector(audioSessionInterrupted(_:)),
      name: AVAudioSession.interruptionNotification, object: nil)
    #endif
  }

  // MARK: - Commands

  /// Starts `request` now, replacing what the same Flutter engine was
  /// speaking. If another Flutter engine is mid-utterance, waits for it.
  func speak(_ request: Request, owner: SpeechEventSink) {
    submit(Waiting(request: request, path: nil, owner: owner))
  }

  /// Like `speak`, but renders into the file at `path`.
  func synthesizeToFile(_ request: Request, path: String, owner: SpeechEventSink) {
    submit(Waiting(request: request, path: path, owner: owner))
  }

  private func submit(_ entry: Waiting) {
    guard let owner = entry.owner else { return }
    dropWaiting(of: owner)
    if let busy = currentOwner, busy !== owner {
      waiting.append(entry)
      return
    }
    stopCurrent()
    start(entry)
  }

  private func start(_ entry: Waiting) {
    guard let owner = entry.owner else {
      startWaiting()  // its Flutter engine is gone; move on
      return
    }
    if let path = entry.path {
      startRender(entry.request, path: path, owner: owner)
    } else {
      startSpeaking(entry.request, owner: owner)
    }
  }

  /// Gives the turn to the Flutter engine that has waited longest.
  private func startWaiting() {
    guard spoken == nil, render == nil, !waiting.isEmpty else { return }
    start(waiting.removeFirst())
  }

  private func dropWaiting(of owner: SpeechEventSink) {
    waiting.removeAll { entry in
      guard let entryOwner = entry.owner else { return true }
      guard entryOwner === owner else { return false }
      owner.send(["type": "cancel", "id": entry.request.id])
      return true
    }
  }

  private func startSpeaking(_ request: Request, owner: SpeechEventSink) {
    let utterance = makeUtterance(request)
    spoken = Spoken(id: request.id, utterance: utterance, owner: owner)
    activateAudioSession()
    if outputVolume() == 0 {
      // Nothing will be heard; let the app tell the user why.
      owner.send(["type": "muted", "id": request.id])
    }
    synthesizer.speak(utterance)
  }

  private func startRender(_ request: Request, path: String, owner: SpeechEventSink) {
    let id = request.id
    let url = URL(fileURLWithPath: path)
    let sink = FileSink()
    render = Render(id: id, owner: owner)

    fileSynthesizer.write(makeUtterance(request)) { [weak self] buffer in
      guard !sink.failed, let pcm = buffer as? AVAudioPCMBuffer else { return }
      if pcm.frameLength == 0 {
        // An empty buffer marks the end of the utterance.
        sink.file = nil  // closes the file
        self?.endRender(id, error: nil)
        return
      }
      do {
        if sink.file == nil {
          sink.file = try AVAudioFile(
            forWriting: url,
            settings: pcm.format.settings,
            commonFormat: pcm.format.commonFormat,
            interleaved: pcm.format.isInterleaved)
        }
        try sink.file?.write(from: pcm)
      } catch {
        sink.failed = true
        sink.file = nil
        self?.endRender(id, error: error.localizedDescription)
      }
    }
  }

  /// Stops whatever `owner` is speaking, rendering or waiting to speak; it
  /// reports `cancel`.
  func stop(owner: SpeechEventSink) {
    dropWaiting(of: owner)
    if let busy = currentOwner, busy === owner {
      stopCurrent()
      startWaiting()
    }
  }

  private func stopCurrent() {
    interrupted = false
    if let dropped = spoken {
      spoken = nil
      synthesizer.stopSpeaking(at: .immediate)
      dropped.owner?.send(["type": "cancel", "id": dropped.id])
      releaseAudioSessionWhenIdle()
      clearNowPlayingWhenIdle()
    }
    if let dropped = render {
      render = nil
      fileSynthesizer.stopSpeaking(at: .immediate)
      dropped.owner?.send(["type": "cancel", "id": dropped.id])
    }
  }

  func pause(owner: SpeechEventSink) -> Bool {
    guard let spoken = spoken, spoken.owner === owner else { return false }
    return synthesizer.pauseSpeaking(at: .immediate)
  }

  func resume(owner: SpeechEventSink) -> Bool {
    guard let spoken = spoken, spoken.owner === owner else { return false }
    interrupted = false
    activateAudioSession()
    return synthesizer.continueSpeaking()
  }

  func voices(refresh: Bool) -> [[String: Any]] {
    if refresh { voiceCache.removeAll() }
    return AVSpeechSynthesisVoice.speechVoices().map(Self.describe)
  }

  func configure(
    manageSession: Bool, respectSilentMode: Bool, otherAudio: OtherAudio,
    customSession: CustomSession?, mediaControls: Bool, mediaTitle: String?
  ) {
    self.manageSession = manageSession
    self.respectSilentMode = respectSilentMode
    self.otherAudio = otherAudio
    self.customSession = customSession
    categoryApplied = false

    self.mediaTitle = mediaTitle
    if mediaControls {
      installRemoteCommands()
    } else if self.mediaControls {
      clearNowPlaying()
    }
    self.mediaControls = mediaControls
  }

  /// Identifier of the voice the system uses for `language`, or for the
  /// device's own language when none is given.
  func defaultVoiceId(language: String?) -> String? {
    let code = language ?? AVSpeechSynthesisVoice.currentLanguageCode()
    return AVSpeechSynthesisVoice(language: code)?.identifier
  }

  /// The app's documents folder, where audio files given only a name are saved.
  func outputDirectory() -> String? {
    FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.path
  }

  /// Output volume from 0 to 1 on iOS; nil on macOS, where it is not exposed.
  func outputVolume() -> Double? {
    #if os(iOS)
    return Double(AVAudioSession.sharedInstance().outputVolume)
    #else
    return nil
    #endif
  }

  private func endRender(_ id: String, error: String?) {
    onMain {
      // A render that was stopped has already been reported as cancelled.
      guard let render = self.render, render.id == id else { return }
      self.render = nil
      if let error = error {
        render.owner?.send(["type": "error", "id": id, "message": error])
      } else {
        render.owner?.send(["type": "done", "id": id])
      }
      self.startWaiting()
    }
  }

  // MARK: - Audio session

  /// Makes speech audible on iOS regardless of the silent switch.
  ///
  /// A new iOS app uses the "solo ambient" audio category, which the silent
  /// switch mutes. The "playback" category is not muted, so that is what is
  /// selected unless the app asked to respect silent mode.
  private func activateAudioSession() {
    #if os(iOS)
    guard manageSession else { return }
    let session = AVAudioSession.sharedInstance()
    if !categoryApplied {
      var category: AVAudioSession.Category = respectSilentMode ? .ambient : .playback
      var mode = AVAudioSession.Mode.default
      var options: AVAudioSession.CategoryOptions = []
      if let custom = customSession {
        // The app asked for exactly this session.
        category = Self.category(custom.category)
        mode = Self.mode(custom.mode)
        options = Self.options(custom.options)
      } else if !respectSilentMode {
        // "Ambient" always mixes, so the other-audio choice only applies to
        // "playback".
        switch otherAudio {
        case .duck: options = [.duckOthers]
        case .mix: options = [.mixWithOthers]
        case .interrupt: break
        }
      }
      do {
        try session.setCategory(category, mode: mode, options: options)
      } catch {
        // Fall back to the plain category if the combination was refused.
        try? session.setCategory(category, mode: .default, options: [])
      }
      categoryApplied = true
    }
    // Activating is a blocking call into the audio server; do it once per
    // burst of speech, not once per utterance.
    if !sessionActive {
      sessionActive = (try? session.setActive(true)) != nil
    }
    #endif
  }

  /// Gives audio back to other apps once speech has ended, so music that
  /// was lowered or paused for it comes back.
  private func releaseAudioSessionWhenIdle() {
    #if os(iOS)
    guard manageSession, sessionActive else { return }
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.sessionLinger) {
      // Dart may have sent the next queued utterance in the meantime.
      guard self.spoken == nil, self.sessionActive, !self.synthesizer.isSpeaking else { return }
      self.sessionActive = false
      try? AVAudioSession.sharedInstance().setActive(
        false, options: .notifyOthersOnDeactivation)
    }
    #endif
  }

  #if os(iOS)
  private static func category(_ name: String) -> AVAudioSession.Category {
    switch name {
    case "ambient": return .ambient
    case "soloAmbient": return .soloAmbient
    case "playAndRecord": return .playAndRecord
    case "multiRoute": return .multiRoute
    default: return .playback
    }
  }

  private static func mode(_ name: String) -> AVAudioSession.Mode {
    switch name {
    case "spokenAudio": return .spokenAudio
    case "voicePrompt": return .voicePrompt
    case "voiceChat": return .voiceChat
    case "videoChat": return .videoChat
    case "gameChat": return .gameChat
    case "measurement": return .measurement
    case "moviePlayback": return .moviePlayback
    case "videoRecording": return .videoRecording
    default: return .default
    }
  }

  private static func options(_ names: [String]) -> AVAudioSession.CategoryOptions {
    var options: AVAudioSession.CategoryOptions = []
    for name in names {
      switch name {
      case "mixWithOthers": options.insert(.mixWithOthers)
      case "duckOthers": options.insert(.duckOthers)
      case "interruptSpokenAudioAndMixWithOthers":
        options.insert(.interruptSpokenAudioAndMixWithOthers)
      case "allowBluetooth": options.insert(.allowBluetooth)
      case "allowBluetoothA2DP": options.insert(.allowBluetoothA2DP)
      case "allowAirPlay": options.insert(.allowAirPlay)
      case "defaultToSpeaker": options.insert(.defaultToSpeaker)
      default: break
      }
    }
    return options
  }

  /// A phone call, alarm or Siri took the audio: pause, and continue when
  /// the system says the interruption is over.
  @objc private func audioSessionInterrupted(_ notification: Notification) {
    guard manageSession,
      let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
      let type = AVAudioSession.InterruptionType(rawValue: raw)
    else { return }

    switch type {
    case .began:
      sessionActive = false
      if spoken != nil, synthesizer.isSpeaking, !synthesizer.isPaused {
        interrupted = synthesizer.pauseSpeaking(at: .immediate)
      }
    case .ended:
      guard interrupted else { return }
      interrupted = false
      let rawOptions = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
      if AVAudioSession.InterruptionOptions(rawValue: rawOptions).contains(.shouldResume) {
        activateAudioSession()
        synthesizer.continueSpeaking()
      }
    @unknown default:
      break
    }
  }
  #endif

  // MARK: - Media controls

  /// Lets headset and Bluetooth buttons, Control Center and the lock screen
  /// pause and continue speech. Registered once; the handlers do nothing
  /// while media controls are turned off.
  private func installRemoteCommands() {
    guard !remoteCommandsInstalled else { return }
    remoteCommandsInstalled = true
    let center = MPRemoteCommandCenter.shared()
    _ = center.playCommand.addTarget { [weak self] _ in
      self?.remoteCommand(resume: true) ?? .commandFailed
    }
    _ = center.pauseCommand.addTarget { [weak self] _ in
      self?.remoteCommand(resume: false) ?? .commandFailed
    }
    _ = center.togglePlayPauseCommand.addTarget { [weak self] _ in
      guard let self = self else { return .commandFailed }
      return self.remoteCommand(resume: self.synthesizer.isPaused)
    }
  }

  private func remoteCommand(resume: Bool) -> MPRemoteCommandHandlerStatus {
    guard mediaControls, spoken != nil else { return .noActionableNowPlayingItem }
    let done: Bool
    if resume {
      interrupted = false
      activateAudioSession()
      done = synthesizer.continueSpeaking()
    } else {
      done = synthesizer.pauseSpeaking(at: .immediate)
    }
    return done ? .success : .commandFailed
  }

  /// Tells the system what is being spoken, which is what makes it route
  /// the media buttons here.
  private func updateNowPlaying(paused: Bool) {
    guard mediaControls, let spoken = spoken else { return }
    let center = MPNowPlayingInfoCenter.default()
    let title = mediaTitle ?? String(spoken.utterance.speechString.prefix(80))
    center.nowPlayingInfo = [
      MPMediaItemPropertyTitle: title,
      MPNowPlayingInfoPropertyPlaybackRate: paused ? 0.0 : 1.0,
    ]
    #if os(macOS)
    center.playbackState = paused ? .paused : .playing
    #endif
  }

  private func clearNowPlaying() {
    let center = MPNowPlayingInfoCenter.default()
    center.nowPlayingInfo = nil
    #if os(macOS)
    center.playbackState = .stopped
    #endif
  }

  /// Clears the "now playing" entry once speech has ended, after the same
  /// short wait as the audio session, so it does not flicker between two
  /// queued utterances.
  private func clearNowPlayingWhenIdle() {
    guard mediaControls else { return }
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.sessionLinger) {
      guard self.spoken == nil else { return }
      self.clearNowPlaying()
    }
  }

  // MARK: - Utterances and voices

  private func makeUtterance(_ request: Request) -> AVSpeechUtterance {
    let utterance = AVSpeechUtterance(string: request.text)
    if let voice = voice(for: request) {
      utterance.voice = voice
    }
    utterance.rate = Self.nativeRate(request.rate)
    utterance.pitchMultiplier = min(max(request.pitch, 0.5), 2.0)
    utterance.volume = min(max(request.volume, 0), 1)
    return utterance
  }

  private func voice(for request: Request) -> AVSpeechSynthesisVoice? {
    if let id = request.voiceId {
      if let cached = voiceCache[id] { return cached }
      if let voice = AVSpeechSynthesisVoice(identifier: id) {
        voiceCache[id] = voice
        return voice
      }
    }
    if let language = request.language {
      let key = "language:" + language
      if let cached = voiceCache[key] { return cached }
      if let voice = AVSpeechSynthesisVoice(language: language) {
        voiceCache[key] = voice
        return voice
      }
    }
    return nil
  }

  /// Maps a speed multiplier (1.0 = normal) onto AVSpeechUtterance's 0...1
  /// scale, where the platform default sits in the middle. The native scale
  /// is not linear, so values above 1 are an approximation.
  private static func nativeRate(_ multiplier: Float) -> Float {
    let normal = AVSpeechUtteranceDefaultSpeechRate
    let lowest = AVSpeechUtteranceMinimumSpeechRate
    let highest = AVSpeechUtteranceMaximumSpeechRate
    let m = min(max(multiplier, 0.1), 3.0)
    if m <= 1 {
      return max(lowest, normal * m)
    }
    // 1.0...3.0 spreads over the upper half of the native scale.
    return min(highest, normal + (highest - normal) * (m - 1) / 2)
  }

  private static func describe(_ voice: AVSpeechSynthesisVoice) -> [String: Any] {
    let quality: String
    switch voice.quality.rawValue {
    case 3: quality = "premium"
    case 2: quality = "enhanced"
    default: quality = "standard"
    }
    let gender: String
    switch voice.gender {
    case .male: gender = "male"
    case .female: gender = "female"
    default: gender = "unspecified"
    }
    return [
      "id": voice.identifier,
      "name": voice.name,
      "locale": voice.language,
      "quality": quality,
      "gender": gender,
      "requiresNetwork": false,
    ]
  }

  // MARK: - Events

  private func onMain(_ work: @escaping () -> Void) {
    if Thread.isMainThread {
      work()
    } else {
      DispatchQueue.main.async(execute: work)
    }
  }

  /// Reports `type` to the owner of `utterance`, if it is still the one
  /// being spoken. Callbacks for an utterance that was stopped are dropped.
  private func report(
    _ type: String, _ utterance: AVSpeechUtterance, ended: Bool = false,
    extra: [String: Any] = [:]
  ) {
    onMain {
      guard let spoken = self.spoken, spoken.utterance === utterance else { return }
      switch type {
      case "start", "resume": self.updateNowPlaying(paused: false)
      case "pause": self.updateNowPlaying(paused: true)
      default: break
      }
      if ended {
        self.spoken = nil
        self.releaseAudioSessionWhenIdle()
        self.clearNowPlayingWhenIdle()
      }
      var event: [String: Any] = ["type": type, "id": spoken.id]
      event.merge(extra) { _, new in new }
      spoken.owner?.send(event)
      if ended { self.startWaiting() }
    }
  }

  // MARK: - AVSpeechSynthesizerDelegate

  func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance)
  {
    report("start", utterance)
  }

  func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didPause utterance: AVSpeechUtterance)
  {
    report("pause", utterance)
  }

  func speechSynthesizer(
    _ synthesizer: AVSpeechSynthesizer, didContinue utterance: AVSpeechUtterance
  ) {
    report("resume", utterance)
  }

  func speechSynthesizer(
    _ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance
  ) {
    report("done", utterance, ended: true)
  }

  func speechSynthesizer(
    _ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance
  ) {
    report("cancel", utterance, ended: true)
  }

  func speechSynthesizer(
    _ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange,
    utterance: AVSpeechUtterance
  ) {
    // NSRange counts UTF-16 units, the same units as Dart string indices.
    report(
      "progress", utterance,
      extra: [
        "start": characterRange.location,
        "end": characterRange.location + characterRange.length,
      ])
  }
}

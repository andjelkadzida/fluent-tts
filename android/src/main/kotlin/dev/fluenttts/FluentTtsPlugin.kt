package dev.fluenttts

import android.content.Context
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Android entry point of fluent_tts.
 *
 * Flutter creates one of these per Flutter engine. It owns nothing but the
 * channels: every call is forwarded to the process-wide [SpeechEngine], and
 * the events of the utterances it submitted come back through [target].
 */
class FluentTtsPlugin : FlutterPlugin, MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    private var engine: SpeechEngine? = null
    private var context: Context? = null
    private var methods: MethodChannel? = null
    private var events: EventChannel? = null
    private var sink: EventChannel.EventSink? = null

    private val target = SpeechEventTarget { event -> sink?.success(event) }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        engine = SpeechEngine.get(binding.applicationContext).also { it.attach(target) }
        methods = MethodChannel(binding.binaryMessenger, "fluent_tts/methods").also {
            it.setMethodCallHandler(this)
        }
        events = EventChannel(binding.binaryMessenger, "fluent_tts/events").also {
            it.setStreamHandler(this)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        methods?.setMethodCallHandler(null)
        events?.setStreamHandler(null)
        methods = null
        events = null
        sink = null
        engine?.detach(target)
        engine = null
        context = null
    }

    override fun onListen(arguments: Any?, eventSink: EventChannel.EventSink?) {
        sink = eventSink
    }

    override fun onCancel(arguments: Any?) {
        sink = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val speech = engine
        if (speech == null) {
            result.error("detached", "The plugin is not attached to a Flutter engine.", null)
            return
        }
        when (call.method) {
            "speak", "synthesizeToFile" -> {
                val request = requestFrom(call)
                if (request == null) {
                    result.error("bad_arguments", "id, text (and path) are required.", null)
                    return
                }
                // Answered once the engine is up. A request that is stopped
                // while the engine is still starting is dropped there.
                speech.speakWhenReady(request) { ok ->
                    if (ok) result.success(null) else engineUnavailable(result)
                }
            }

            "stop" -> {
                speech.stop(target)
                result.success(null)
            }

            "pause" -> result.success(speech.pause(target))
            "resume" -> result.success(speech.resume(target))

            "getVoices" -> {
                val refresh = call.argument<Boolean>("refresh") == true
                whenReady(speech, result) { result.success(speech.describeVoices(refresh)) }
            }

            "getOutputVolume" -> result.success(speech.mediaVolume())

            "configureAudio" -> {
                val background = call.argument<Boolean>("backgroundPlayback") == true
                val app = context
                if (background && (app == null || !SpeechService.isSetUp(app))) {
                    // Tell the developer exactly what is missing instead of
                    // failing silently when the app goes to the background.
                    result.error("background_not_set_up", SpeechService.SETUP, null)
                    return
                }
                speech.configure(
                    respectSilentMode = call.argument<Boolean>("respectSilentMode") == true,
                    otherAudio = call.argument<String>("otherAudio"),
                    showVolumePanelWhenMuted =
                        call.argument<Boolean>("showVolumePanelWhenMuted") != false,
                    mediaControls = call.argument<Boolean>("mediaControls") == true,
                    mediaTitle = call.argument<String>("mediaTitle"),
                    navigationGuidance = call.argument<Boolean>("navigationGuidance") == true,
                    backgroundPlayback = background,
                )
                result.success(null)
            }

            "openVoiceSettings" -> result.success(speech.openVoiceSettings())

            "getDefaultVoice" -> whenReady(speech, result) {
                result.success(speech.defaultVoiceId())
            }

            "getOutputDirectory" -> result.success(speech.outputDirectory())

            "getEngines" -> whenReady(speech, result) { result.success(speech.describeEngines()) }

            "setEngine" -> {
                val id = call.argument<String>("id")
                if (id == null) {
                    result.error("bad_arguments", "id is required.", null)
                    return
                }
                speech.setEngine(id) { ok -> result.success(ok) }
            }

            else -> result.notImplemented()
        }
    }

    /** Runs [block] once TextToSpeech is up, or answers [result] with an error. */
    private fun whenReady(speech: SpeechEngine, result: MethodChannel.Result, block: () -> Unit) {
        speech.whenReady { ok ->
            if (ok) block() else engineUnavailable(result)
        }
    }

    private fun engineUnavailable(result: MethodChannel.Result) {
        result.error(
            "engine_unavailable",
            "No text-to-speech engine could be started on this device.",
            null,
        )
    }

    private fun requestFrom(call: MethodCall): SpeechRequest? {
        val id = call.argument<String>("id") ?: return null
        val text = call.argument<String>("text") ?: return null
        val toFile = call.method == "synthesizeToFile"
        val path = if (toFile) call.argument<String>("path") ?: return null else null
        return SpeechRequest(
            owner = target,
            id = id,
            text = text,
            voiceId = call.argument<String>("voiceId"),
            language = call.argument<String>("language"),
            rate = (call.argument<Number>("rate") ?: 1.0).toFloat(),
            pitch = (call.argument<Number>("pitch") ?: 1.0).toFloat(),
            volume = (call.argument<Number>("volume") ?: 1.0).toFloat(),
            filePath = path,
        )
    }
}

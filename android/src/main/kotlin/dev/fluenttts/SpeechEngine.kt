package dev.fluenttts

import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.speech.tts.Voice
import java.io.File
import java.util.Locale

/** Receives the events of the utterances one Flutter engine submitted. */
internal fun interface SpeechEventTarget {
    fun onSpeechEvent(event: Map<String, Any?>)
}

/** What the Dart side asks for with `speak` or `synthesizeToFile`. */
internal class SpeechRequest(
    val owner: SpeechEventTarget,
    val id: String,
    val text: String,
    val voiceId: String?,
    val language: String?,
    val rate: Float,
    val pitch: Float,
    val volume: Float,
    val filePath: String?,
)

/**
 * The single speech engine of the process.
 *
 * Android's TextToSpeech binds a system service, so there is exactly one
 * [SpeechEngine] no matter how many Flutter engines the app runs. Each
 * [FluentTtsPlugin] is a thin adapter that forwards channel calls here and
 * receives the events of its own utterances back.
 *
 * The engine handles one utterance at a time; the queue lives in Dart. What
 * it adds on top of TextToSpeech is everything TextToSpeech lacks for a
 * single utterance: pause/resume, texts longer than the input limit, audio
 * focus, and a warning when the media volume is zero.
 *
 * When several Flutter engines speak at once they take turns: a request from
 * one engine waits while another engine's utterance is in progress, and only
 * replaces an utterance of its own.
 *
 * All state is confined to the main thread. TextToSpeech callbacks arrive on
 * binder threads and are posted to the main thread before they touch anything.
 */
internal class SpeechEngine private constructor(private val context: Context) {

    companion object {
        /** How long audio focus is kept after speech ends, so that music does
         *  not jump up and down between two queued utterances. */
        private const val FOCUS_LINGER_MS = 400L

        /** How long the background service outlives speech. Longer than the
         *  focus linger, because once it has stopped Android will not let a
         *  backgrounded app start it again for the next queued utterance. */
        private const val SERVICE_LINGER_MS = 3000L

        /** Chunk size for engines that do not report word positions, so a
         *  pause never has to repeat more than a few sentences. */
        private const val SENTENCE_CHUNK = 400

        /** A deliberately slow estimate of speaking speed at rate 1.0, used to
         *  guess the position of such engines: it errs towards repeating a
         *  few words rather than skipping some. */
        private const val SLOW_CHARS_PER_SECOND = 10.0

        @Volatile
        private var instance: SpeechEngine? = null

        /** Returns the process-wide engine, creating it on first use. */
        fun get(context: Context): SpeechEngine =
            instance ?: synchronized(this) {
                instance ?: SpeechEngine(context.applicationContext).also { instance = it }
            }
    }

    /** Progress of the utterance in hand. */
    private class Session(val request: SpeechRequest) {
        /** Start of the chunk currently handed to TextToSpeech. */
        var offset = 0

        /** End (exclusive) of that chunk. */
        var chunkEnd = 0

        /** Start of the last word TextToSpeech announced; where resume restarts. */
        var lastWordStart = 0

        /** Whether TextToSpeech announced any word of the current chunk. */
        var wordsInChunk = false

        /** When audio of the current chunk started (uptime ms), 0 if it has not. */
        var chunkStartedAt = 0L

        /** Id of the live hand-off; callbacks carrying any other id are stale. */
        var engineId: String? = null
        var handOffs = 0
        var started = false
        var mutedChecked = false
    }

    private val main = Handler(Looper.getMainLooper())

    private val audioManager: AudioManager? by lazy(LazyThreadSafetyMode.NONE) {
        context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
    }

    /** Whether speech is announced to the system as navigation guidance. */
    private var navigationGuidance = false

    /**
     * Speech always plays at the media volume. Unlike the ring and
     * notification streams, Android does not mute it in silent or vibrate
     * mode. Navigation guidance is a different "usage" on the same volume.
     */
    private var audioAttributes: AudioAttributes = buildAudioAttributes()

    private fun buildAudioAttributes(): AudioAttributes = AudioAttributes.Builder()
        .setUsage(
            if (navigationGuidance) AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE
            else AudioAttributes.USAGE_MEDIA,
        )
        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
        .build()

    private val maxInputLength = TextToSpeech.getMaxSpeechInputLength()

    private val targets = HashSet<SpeechEventTarget>()
    private var tts: TextToSpeech? = null
    private var ready = false

    /** Tells the init callback of a discarded TextToSpeech from the live one. */
    private var initGeneration = 0
    private val waiting = ArrayList<(Boolean) -> Unit>()

    private var current: Session? = null
    private var paused = false

    /** Requests of other Flutter engines waiting for [current] to end; at most one each. */
    private val waitingRequests = ArrayList<SpeechRequest>()

    /**
     * Requests accepted while TextToSpeech was still starting; at most one
     * per Flutter engine. Stopping removes them, so that speech which was
     * stopped before the engine was up never starts.
     */
    private val pendingRequests = ArrayList<SpeechRequest>()

    /**
     * Whether TextToSpeech reports word positions (onRangeStart): never before
     * API 26, otherwise learned from the first utterance. Null while unknown.
     */
    private var reportsWords: Boolean? = initialReportsWords()

    // What TextToSpeech is currently set to. Its setters are binder calls, so
    // they are only made when an utterance needs something different.
    private var voicesByName: Map<String, Voice>? = null
    private var appliedVoiceKey: String? = null
    private var appliedRate = Float.NaN
    private var appliedPitch = Float.NaN

    private var respectSilentMode = false
    private var showVolumePanelWhenMuted = true

    /** AudioManager focus type to request while speaking; null to mix. */
    private var focusType: Int? = AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK
    private var focusRequest: AudioFocusRequest? = null
    private var focusHeld = false

    /** True while a phone call or another app has paused us and we expect to continue. */
    private var pausedByFocusLoss = false

    /** Package of the TextToSpeech engine to use; null for the system default. */
    private var enginePackage: String? = null

    // Headset, Bluetooth and system media controls.
    private var mediaControls = false
    private var mediaTitle: String? = null
    private var mediaSession: MediaSession? = null

    /** Whether [SpeechService] keeps the app alive while speaking. */
    private var backgroundPlayback = false
    private var serviceShown = false

    // region Lifecycle

    fun attach(target: SpeechEventTarget) {
        targets.add(target)
    }

    /** Stops what [target] is speaking; shuts TextToSpeech down with the last target. */
    fun detach(target: SpeechEventTarget) {
        targets.remove(target)
        stop(target)
        if (targets.isEmpty()) shutdown()
    }

    private fun shutdown() {
        waitingRequests.clear()
        pendingRequests.clear()
        stopCurrent()
        abandonFocus()
        main.removeCallbacks(hideMediaSession)
        main.removeCallbacks(hideService)
        hideService.run()
        mediaSession?.release()
        mediaSession = null
        closeEngine()
    }

    private fun closeEngine() {
        initGeneration++
        tts?.shutdown()
        tts = null
        ready = false
        forgetEngineState()
        flushWaiting(false)
    }

    /** Runs [callback] once TextToSpeech is initialised, creating it on first use. */
    fun whenReady(callback: (Boolean) -> Unit) {
        if (ready) {
            callback(true)
            return
        }
        waiting.add(callback)
        if (tts == null) {
            val generation = ++initGeneration
            val onInitListener = TextToSpeech.OnInitListener { status ->
                // Posted so that `tts` is assigned before the body runs.
                main.post {
                    if (generation == initGeneration) onInit(status == TextToSpeech.SUCCESS)
                }
            }
            tts = TextToSpeech(context, onInitListener, enginePackage)
        }
    }

    private fun onInit(ok: Boolean) {
        val created = tts
        if (ok && created != null) {
            ready = true
            forgetEngineState()
            created.setOnUtteranceProgressListener(listener)
            created.setAudioAttributes(audioAttributes)
        } else {
            created?.shutdown()
            tts = null
        }
        flushWaiting(ready)
    }

    private fun flushWaiting(ok: Boolean) {
        if (waiting.isEmpty()) return
        val callbacks = waiting.toList()
        waiting.clear()
        callbacks.forEach { it(ok) }
    }

    private fun initialReportsWords(): Boolean? =
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) false else null

    private fun forgetEngineState() {
        reportsWords = initialReportsWords()
        voicesByName = null
        appliedVoiceKey = null
        appliedRate = Float.NaN
        appliedPitch = Float.NaN
    }

    // endregion

    // region Commands

    fun configure(
        respectSilentMode: Boolean,
        otherAudio: String?,
        showVolumePanelWhenMuted: Boolean,
        mediaControls: Boolean,
        mediaTitle: String?,
        navigationGuidance: Boolean,
        backgroundPlayback: Boolean,
    ) {
        this.backgroundPlayback = backgroundPlayback
        if (navigationGuidance != this.navigationGuidance) {
            this.navigationGuidance = navigationGuidance
            audioAttributes = buildAudioAttributes()
            abandonFocus() // held with the old attributes
            if (ready) tts?.setAudioAttributes(audioAttributes)
        }
        this.respectSilentMode = respectSilentMode
        this.showVolumePanelWhenMuted = showVolumePanelWhenMuted
        // The background notification is a media notification, so reading in
        // the background always comes with the media controls.
        this.mediaControls = mediaControls || backgroundPlayback
        this.mediaTitle = mediaTitle
        val type = when (otherAudio) {
            "mix" -> null
            "interrupt" -> AudioManager.AUDIOFOCUS_GAIN_TRANSIENT
            else -> AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK
        }
        if (type != focusType) {
            abandonFocus() // held with the old type; re-request with the new one
            focusType = type
        }
        updateAudioFocus()
    }

    /**
     * Speaks [request] as soon as TextToSpeech is up, and tells [done]
     * whether an engine could be started.
     *
     * While the engine is starting the request can still be stopped or
     * replaced like any other: it then reports `cancel` and is never spoken.
     * Other work waiting for the engine (listing voices, say) is unaffected.
     */
    fun speakWhenReady(request: SpeechRequest, done: (Boolean) -> Unit) {
        if (ready) {
            speak(request)
            done(true)
            return
        }
        // A newer request replaces one that is still waiting for the engine.
        dropPending(request.owner)
        pendingRequests.add(request)
        whenReady { ok ->
            // Gone from the list means it was stopped or replaced meanwhile.
            val stillWanted = pendingRequests.remove(request)
            if (ok && stillWanted) speak(request)
            done(ok)
        }
    }

    private fun dropPending(owner: SpeechEventTarget) {
        val iterator = pendingRequests.iterator()
        while (iterator.hasNext()) {
            val request = iterator.next()
            if (request.owner === owner) {
                iterator.remove()
                emit(request, "cancel")
            }
        }
    }

    /**
     * Starts [request] now, replacing what the same Flutter engine was
     * speaking. If another Flutter engine is mid-utterance, waits for it.
     */
    private fun speak(request: SpeechRequest) {
        val owner = request.owner
        dropWaiting(owner)
        val busy = current
        if (busy != null && busy.request.owner !== owner) {
            waitingRequests.add(request)
            return
        }
        stopCurrent()
        start(request)
    }

    /** Stops whatever [owner] is speaking or waiting to speak; it reports `cancel`. */
    fun stop(owner: SpeechEventTarget) {
        dropPending(owner)
        dropWaiting(owner)
        if (current?.request?.owner === owner) {
            stopCurrent()
            startWaiting()
        }
    }

    private fun start(request: SpeechRequest) {
        val session = Session(request)
        current = session
        updateAudioFocus()
        dispatch(session)
    }

    /** Gives the turn to the Flutter engine that has waited longest. */
    private fun startWaiting() {
        if (current != null) return
        val next = waitingRequests.removeFirstOrNull() ?: return
        start(next)
    }

    private fun dropWaiting(owner: SpeechEventTarget) {
        val iterator = waitingRequests.iterator()
        while (iterator.hasNext()) {
            val request = iterator.next()
            if (request.owner === owner) {
                iterator.remove()
                emit(request, "cancel")
            }
        }
    }

    private fun stopCurrent() {
        val session = current ?: return
        session.engineId = null // its callbacks are now stale
        current = null
        paused = false
        pausedByFocusLoss = false
        tts?.stop()
        updateAudioFocus()
        emit(session, "cancel")
    }

    fun pause(owner: SpeechEventTarget): Boolean =
        current?.request?.owner === owner && pause(byFocusLoss = false)

    private fun pause(byFocusLoss: Boolean): Boolean {
        val session = current ?: return false
        if (paused || session.request.filePath != null) return false
        paused = true
        pausedByFocusLoss = byFocusLoss
        session.engineId = null // ignore TextToSpeech's reaction to stop()
        session.offset = resumePoint(session)
        tts?.stop()
        updateAudioFocus()
        emit(session, "pause")
        return true
    }

    fun resume(owner: SpeechEventTarget): Boolean =
        current?.request?.owner === owner && resume()

    /** Pause and play from the notification of [SpeechService]. */
    fun pauseFromSystem() {
        pause(byFocusLoss = false)
    }

    fun resumeFromSystem() {
        resume()
    }

    /** Lets the background notification show itself as this media session. */
    fun mediaSessionToken(): MediaSession.Token? = mediaSession?.sessionToken

    private fun resume(): Boolean {
        val session = current
        if (!paused || session == null) return false
        paused = false
        pausedByFocusLoss = false
        updateAudioFocus()
        emit(session, "resume")
        dispatch(session)
        return true
    }

    /** The installed TextToSpeech engines, as maps with `id` (package) and `name`. */
    fun describeEngines(): List<Map<String, Any?>> {
        val engine = tts ?: return emptyList()
        val default = engine.defaultEngine
        return engine.engines.map {
            mapOf("id" to it.name, "name" to it.label, "isDefault" to (it.name == default))
        }
    }

    /** Name of the voice the engine uses when none is chosen, if it says. */
    fun defaultVoiceId(): String? = try {
        tts?.defaultVoice?.name
    } catch (_: Exception) {
        null
    }

    /** The app's own files folder, where audio files given only a name are saved. */
    fun outputDirectory(): String =
        (context.getExternalFilesDir(null) ?: context.filesDir).absolutePath

    /**
     * Switches to the engine in [packageName]. Everything in progress or
     * waiting is cancelled. [callback] receives whether the engine started;
     * if it did not, the previous engine is used again from the next call.
     */
    fun setEngine(packageName: String, callback: (Boolean) -> Unit) {
        if (ready && packageName == enginePackage) {
            callback(true)
            return
        }
        val previous = enginePackage
        val dropped = waitingRequests.toList()
        waitingRequests.clear()
        dropped.forEach { emit(it, "cancel") }
        stopCurrent()
        closeEngine()
        enginePackage = packageName
        whenReady { ok ->
            if (!ok) enginePackage = previous
            callback(ok)
        }
    }

    /**
     * Takes the user to where voices are installed: the "install voice data"
     * screen of the speech engine in use and, if that engine has none, the
     * system's text-to-speech settings.
     */
    fun openVoiceSettings(): Boolean {
        val install = Intent(TextToSpeech.Engine.ACTION_INSTALL_TTS_DATA)
        (enginePackage ?: tts?.defaultEngine)?.let { install.setPackage(it) }
        return open(install) || open(Intent("com.android.settings.TTS_SETTINGS"))
    }

    private fun open(intent: Intent): Boolean = try {
        context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        true
    } catch (_: Exception) {
        false
    }

    /** Media volume from 0.0 to 1.0, or null if it cannot be read. */
    fun mediaVolume(): Double? {
        val manager = audioManager ?: return null
        val max = manager.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        if (max <= 0) return null
        return manager.getStreamVolume(AudioManager.STREAM_MUSIC).toDouble() / max
    }

    fun describeVoices(refresh: Boolean): List<Map<String, Any?>> {
        val engine = tts ?: return emptyList()
        if (refresh) voicesByName = null
        // Voices whose data has not been downloaded are reported too, marked
        // as not installed, so the app can offer to install them.
        return voices(engine).values
            .map { voice ->
                val installed =
                    voice.features?.contains(TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED) != true
                mapOf(
                    "installed" to installed,
                    "id" to voice.name,
                    "name" to voice.name,
                    "locale" to voice.locale.toLanguageTag(),
                    "quality" to when {
                        voice.quality >= Voice.QUALITY_VERY_HIGH -> "premium"
                        voice.quality >= Voice.QUALITY_HIGH -> "enhanced"
                        else -> "standard"
                    },
                    "gender" to "unspecified",
                    "requiresNetwork" to voice.isNetworkConnectionRequired,
                )
            }
    }

    // endregion

    // region One utterance

    /** Hands the next chunk of [session] to TextToSpeech. */
    private fun dispatch(session: Session) {
        val request = session.request
        val engine = tts
        if (engine == null) {
            finish(session, "error", "The speech engine is not running.")
            return
        }
        val engineId = "${request.id}#${++session.handOffs}"
        session.engineId = engineId
        session.wordsInChunk = false
        session.chunkStartedAt = 0L
        warnIfMuted(session)
        applyVoice(engine, request)
        val rate = request.rate.coerceIn(0.1f, 3.0f)
        if (rate != appliedRate) {
            engine.setSpeechRate(rate)
            appliedRate = rate
        }
        val pitch = request.pitch.coerceIn(0.5f, 2.0f)
        if (pitch != appliedPitch) {
            engine.setPitch(pitch)
            appliedPitch = pitch
        }
        // In respected silent mode the utterance still runs, without sound,
        // so callers get the same events and timing.
        val audible = request.filePath != null || !silenced()
        val params = Bundle(1).apply {
            putFloat(
                TextToSpeech.Engine.KEY_PARAM_VOLUME,
                if (audible) request.volume.coerceIn(0f, 1f) else 0f,
            )
        }

        val text = request.text
        val status = if (request.filePath != null) {
            if (text.length > maxInputLength) {
                finish(session, "error", "Text is too long to synthesize to a single file.")
                return
            }
            session.chunkEnd = text.length
            engine.synthesizeToFile(text, params, File(request.filePath), engineId)
        } else {
            session.chunkEnd = chunkEnd(text, session.offset)
            session.lastWordStart = session.offset
            // The common case is a text that fits: pass it on without copying.
            val chunk: CharSequence =
                if (session.offset == 0 && session.chunkEnd == text.length) text
                else text.subSequence(session.offset, session.chunkEnd)
            engine.speak(chunk, TextToSpeech.QUEUE_FLUSH, params, engineId)
        }
        if (status != TextToSpeech.SUCCESS) {
            finish(session, "error", "The speech engine rejected the text.")
        }
    }

    /**
     * End of the chunk starting at [from].
     *
     * Normally a chunk is as long as TextToSpeech accepts and is cut at
     * whitespace. For engines that do not report word positions, chunks are
     * a few sentences long instead, which bounds what a pause can repeat.
     */
    private fun chunkEnd(text: String, from: Int): Int {
        val bySentence = reportsWords == false
        val limit = if (bySentence) minOf(SENTENCE_CHUNK, maxInputLength - 1) else maxInputLength - 1
        if (text.length - from <= limit) return text.length
        var end = from + limit
        if (bySentence) {
            var cut = end
            while (cut > from + 1 && !isSentenceBreak(text, cut)) cut--
            if (cut > from + 1) return cut
        }
        val space = text.lastIndexOfAny(charArrayOf(' ', '\n', '\t'), end - 1)
        if (space > from) {
            end = space + 1
        } else if (Character.isHighSurrogate(text[end - 1])) {
            end -= 1 // never split a surrogate pair
        }
        return end
    }

    /** Where to continue [session] after a pause that happens now. */
    private fun resumePoint(session: Session): Int {
        if (session.wordsInChunk) return session.lastWordStart
        // TextToSpeech has not said where it is. Estimate it from the clock,
        // on the slow side, and go back to the start of that sentence.
        val startedAt = session.chunkStartedAt
        if (startedAt == 0L) return session.offset
        val seconds = (SystemClock.uptimeMillis() - startedAt) / 1000.0
        val rate = session.request.rate.coerceIn(0.1f, 3.0f)
        val spoken = (seconds * SLOW_CHARS_PER_SECOND * rate).toInt()
        val estimate = minOf(session.offset + spoken, session.chunkEnd - 1)
        return sentenceStart(session.request.text, estimate, session.offset)
    }

    /** Start of the sentence containing [at], but never before [floor]. */
    private fun sentenceStart(text: String, at: Int, floor: Int): Int {
        var start = at.coerceIn(floor, text.length)
        while (start > floor && !isSentenceBreak(text, start)) start--
        while (start < at && text[start].isWhitespace()) start++
        return start
    }

    /** Whether a sentence ends right before index [at]. */
    private fun isSentenceBreak(text: String, at: Int): Boolean {
        if (at <= 0 || at > text.length) return false
        return when (text[at - 1]) {
            '\n', '。', '！', '？' -> true
            '.', '!', '?', '…' -> at == text.length || text[at].isWhitespace()
            else -> false
        }
    }

    private fun voices(engine: TextToSpeech): Map<String, Voice> {
        voicesByName?.let { return it }
        val loaded = try {
            engine.voices.orEmpty().associateBy { it.name }
        } catch (_: Exception) {
            emptyMap() // some engines throw from the voice APIs
        }
        if (loaded.isNotEmpty()) voicesByName = loaded
        return loaded
    }

    private fun applyVoice(engine: TextToSpeech, request: SpeechRequest) {
        val key = when {
            request.voiceId != null -> "v:${request.voiceId}/${request.language}"
            request.language != null -> "l:${request.language}"
            else -> "default"
        }
        if (key == appliedVoiceKey) return
        try {
            val named = request.voiceId?.let { voices(engine)[it] }
            when {
                named != null -> engine.voice = named
                request.language != null ->
                    engine.language = Locale.forLanguageTag(request.language)
                else -> engine.defaultVoice?.let { engine.voice = it }
            }
            appliedVoiceKey = key
        } catch (_: Exception) {
            appliedVoiceKey = null // speak with whatever is set, retry next time
        }
    }

    /** Ends [session] with [type], if it is still the one in hand. */
    private fun finish(session: Session, type: String, message: String? = null) {
        if (current !== session) return
        session.engineId = null
        current = null
        paused = false
        pausedByFocusLoss = false
        updateAudioFocus()
        emit(session, type, message = message)
        startWaiting()
    }

    // endregion

    // region Audio

    /** True when the app asked to stay quiet and the phone is on silent or vibrate. */
    private fun silenced(): Boolean =
        respectSilentMode && audioManager?.ringerMode != AudioManager.RINGER_MODE_NORMAL

    /**
     * Silent mode does not mute speech, but a media volume of zero does.
     * Reports that to the app and, unless turned off, shows the system
     * volume slider so the user can see and fix it.
     */
    private fun warnIfMuted(session: Session) {
        if (session.mutedChecked || session.request.filePath != null) return
        session.mutedChecked = true
        if (silenced() || mediaVolume() != 0.0) return
        emit(session, "muted")
        if (!showVolumePanelWhenMuted) return
        try {
            audioManager?.adjustStreamVolume(
                AudioManager.STREAM_MUSIC,
                AudioManager.ADJUST_SAME,
                AudioManager.FLAG_SHOW_UI,
            )
        } catch (_: Exception) {
            // Some devices refuse this while Do Not Disturb is on.
        }
    }

    /**
     * Holds audio focus while something is being spoken (or is paused by a
     * phone call and waiting to continue), and lets go shortly afterwards.
     */
    private fun updateAudioFocus() {
        val session = current
        val wanted = focusType != null && session != null &&
            session.request.filePath == null && (!paused || pausedByFocusLoss)
        main.removeCallbacks(releaseFocus)
        if (wanted) {
            if (!focusHeld) requestFocus()
        } else if (focusHeld) {
            main.postDelayed(releaseFocus, FOCUS_LINGER_MS)
        }
        updateMediaSession()
        updateBackgroundService()
    }

    /**
     * Runs [SpeechService] while there is an utterance in hand, speaking or
     * paused, so that Android keeps the app alive in the background.
     */
    private fun updateBackgroundService() {
        val session = current
        main.removeCallbacks(hideService)
        if (!backgroundPlayback || session == null || session.request.filePath != null) {
            if (serviceShown) main.postDelayed(hideService, SERVICE_LINGER_MS)
            return
        }
        val title = mediaTitle ?: session.request.text.take(80)
        if (SpeechService.show(context, title, paused)) serviceShown = true
    }

    private val hideService = Runnable {
        if (serviceShown) {
            serviceShown = false
            SpeechService.hide(context)
        }
    }

    /**
     * Shows the utterance in hand to the system as "media", so headset and
     * Bluetooth buttons can pause and continue it. Like audio focus, the
     * session lingers briefly after speech ends to bridge queued utterances.
     */
    private fun updateMediaSession() {
        val session = current
        main.removeCallbacks(hideMediaSession)
        if (!mediaControls || session == null || session.request.filePath != null) {
            if (mediaSession?.isActive == true) {
                main.postDelayed(hideMediaSession, FOCUS_LINGER_MS)
            }
            return
        }
        val media = mediaSession ?: MediaSession(context, "fluent_tts").also {
            it.setCallback(mediaCallback, main)
            mediaSession = it
        }
        media.setPlaybackState(
            PlaybackState.Builder()
                .setActions(
                    PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or
                        PlaybackState.ACTION_PLAY_PAUSE,
                )
                .setState(
                    if (paused) PlaybackState.STATE_PAUSED else PlaybackState.STATE_PLAYING,
                    PlaybackState.PLAYBACK_POSITION_UNKNOWN,
                    if (paused) 0f else 1f,
                )
                .build(),
        )
        media.setMetadata(
            MediaMetadata.Builder()
                .putString(
                    MediaMetadata.METADATA_KEY_TITLE,
                    mediaTitle ?: session.request.text.take(80),
                )
                .build(),
        )
        if (!media.isActive) media.isActive = true
    }

    private val hideMediaSession = Runnable { mediaSession?.isActive = false }

    private val mediaCallback = object : MediaSession.Callback() {
        override fun onPlay() {
            resume()
        }

        override fun onPause() {
            pause(byFocusLoss = false)
        }
    }

    private val releaseFocus = Runnable { abandonFocus() }

    /** Another app took the audio: pause, and continue when it gives it back. */
    private val focusListener = AudioManager.OnAudioFocusChangeListener { change ->
        when (change) {
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> {
                pause(byFocusLoss = true)
            }
            AudioManager.AUDIOFOCUS_LOSS -> {
                // Gone for good (another player started): the user resumes.
                focusHeld = false
                focusRequest = null
                pause(byFocusLoss = false)
            }
            AudioManager.AUDIOFOCUS_GAIN -> {
                if (pausedByFocusLoss) resume()
            }
            else -> Unit // being ducked: keep talking
        }
    }

    @Suppress("DEPRECATION")
    private fun requestFocus() {
        val manager = audioManager ?: return
        val type = focusType ?: return
        val result = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val request = AudioFocusRequest.Builder(type)
                .setAudioAttributes(audioAttributes)
                .setOnAudioFocusChangeListener(focusListener, main)
                .build()
            focusRequest = request
            manager.requestAudioFocus(request)
        } else {
            manager.requestAudioFocus(focusListener, AudioManager.STREAM_MUSIC, type)
        }
        // If focus is refused (for example during a call) speech still plays;
        // there is nothing better to do with an utterance the app asked for.
        focusHeld = result == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
        if (!focusHeld) focusRequest = null
    }

    @Suppress("DEPRECATION")
    private fun abandonFocus() {
        main.removeCallbacks(releaseFocus)
        if (!focusHeld) return
        val manager = audioManager ?: return
        val request = focusRequest
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && request != null) {
            manager.abandonAudioFocusRequest(request)
        } else {
            manager.abandonAudioFocus(focusListener)
        }
        focusRequest = null
        focusHeld = false
    }

    // endregion

    // region TextToSpeech callbacks

    private val listener = object : UtteranceProgressListener() {
        override fun onStart(utteranceId: String?) = onEngine(utteranceId) { session ->
            session.chunkStartedAt = SystemClock.uptimeMillis()
            if (!session.started) {
                session.started = true
                emit(session, "start")
            }
        }

        override fun onDone(utteranceId: String?) = onEngine(utteranceId) { session ->
            val request = session.request
            if (request.filePath == null && reportsWords == null &&
                session.chunkEnd - session.offset >= 20
            ) {
                // A whole chunk went by: now we know whether this engine
                // reports word positions.
                reportsWords = session.wordsInChunk
            }
            if (request.filePath == null && session.chunkEnd < request.text.length) {
                session.offset = session.chunkEnd
                dispatch(session)
            } else {
                finish(session, "done")
            }
        }

        @Deprecated("Deprecated in Java")
        override fun onError(utteranceId: String?) = onEngine(utteranceId) { session ->
            finish(session, "error", "The speech engine failed.")
        }

        override fun onError(utteranceId: String?, errorCode: Int) = onEngine(utteranceId) { session ->
            finish(session, "error", "The speech engine failed (code $errorCode).")
        }

        // Stops are always initiated by this class, which has already
        // updated its own state, so there is nothing to do here.
        override fun onStop(utteranceId: String?, interrupted: Boolean) = Unit

        // API 26+. Offsets are relative to the chunk; report them for the full text.
        override fun onRangeStart(utteranceId: String?, start: Int, end: Int, frame: Int) =
            onEngine(utteranceId) { session ->
                session.wordsInChunk = true
                reportsWords = true
                session.lastWordStart = session.offset + start
                emit(session, "progress", start = session.offset + start, end = session.offset + end)
            }
    }

    /** Runs [block] on the main thread if [engineId] is still the live hand-off. */
    private fun onEngine(engineId: String?, block: (Session) -> Unit) {
        main.post {
            val session = current
            if (session != null && engineId != null && engineId == session.engineId) block(session)
        }
    }

    private fun emit(
        session: Session,
        type: String,
        start: Int? = null,
        end: Int? = null,
        message: String? = null,
    ) {
        emit(session.request, type, start, end, message)
    }

    private fun emit(
        request: SpeechRequest,
        type: String,
        start: Int? = null,
        end: Int? = null,
        message: String? = null,
    ) {
        val event = HashMap<String, Any?>(5)
        event["type"] = type
        event["id"] = request.id
        if (start != null) event["start"] = start
        if (end != null) event["end"] = end
        if (message != null) event["message"] = message
        request.owner.onSpeechEvent(event)
    }

    // endregion
}

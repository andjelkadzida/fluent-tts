// Windows implementation of fluent_tts, built on SAPI 5 (ISpVoice).
//
// The plugin handles one utterance at a time; the queue lives in Dart. SAPI
// delivers its events on the thread that created the voice (Flutter's
// platform thread) through that thread's message loop, so no locking is
// needed. COM objects are held in ComPtr, so nothing is released by hand.

#include "include/fluent_tts/fluent_tts_plugin_c_api.h"

#include <windows.h>

#include <sapi.h>
#include <shellapi.h>
#include <wrl/client.h>

#include <flutter/event_channel.h>
#include <flutter/event_stream_handler_functions.h>
#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>
#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <climits>
#include <cmath>
#include <cstdlib>
#include <memory>
#include <string>
#include <vector>

namespace {

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;
using Microsoft::WRL::ComPtr;

std::wstring Widen(const std::string& utf8) {
  if (utf8.empty()) return std::wstring();
  int size = MultiByteToWideChar(CP_UTF8, 0, utf8.data(),
                                 static_cast<int>(utf8.size()), nullptr, 0);
  std::wstring wide(size, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()),
                      &wide[0], size);
  return wide;
}

std::string Narrow(const wchar_t* wide) {
  if (wide == nullptr || *wide == L'\0') return std::string();
  int size =
      WideCharToMultiByte(CP_UTF8, 0, wide, -1, nullptr, 0, nullptr, nullptr);
  if (size <= 1) return std::string();
  std::string utf8(size - 1, '\0');
  WideCharToMultiByte(CP_UTF8, 0, wide, -1, &utf8[0], size, nullptr, nullptr);
  return utf8;
}

std::string Lower(std::string value) {
  std::transform(value.begin(), value.end(), value.begin(), [](char c) {
    return static_cast<char>(c >= 'A' && c <= 'Z' ? c - 'A' + 'a' : c);
  });
  return value;
}

long ClampLong(double value, long low, long high) {
  long rounded = std::lround(value);
  return rounded < low ? low : (rounded > high ? high : rounded);
}

std::string StringArg(const EncodableMap& args, const char* key) {
  auto it = args.find(EncodableValue(std::string(key)));
  if (it == args.end()) return std::string();
  const std::string* value = std::get_if<std::string>(&it->second);
  return value != nullptr ? *value : std::string();
}

double NumberArg(const EncodableMap& args, const char* key, double fallback) {
  auto it = args.find(EncodableValue(std::string(key)));
  if (it == args.end()) return fallback;
  if (const double* d = std::get_if<double>(&it->second)) return *d;
  if (const int32_t* i = std::get_if<int32_t>(&it->second)) return *i;
  if (const int64_t* l = std::get_if<int64_t>(&it->second)) {
    return static_cast<double>(*l);
  }
  return fallback;
}

bool BoolArg(const EncodableMap& args, const char* key) {
  auto it = args.find(EncodableValue(std::string(key)));
  if (it == args.end()) return false;
  const bool* value = std::get_if<bool>(&it->second);
  return value != nullptr && *value;
}

// The utterance being spoken.
struct Job {
  std::string id;
  std::wstring text;
  std::string voice_id;
  std::string language;
  double rate = 1.0;
  double pitch = 1.0;
  double volume = 1.0;
  bool started = false;
  // Where to write the audio when it is rendered to a file instead of being
  // spoken. Empty for ordinary speech.
  std::wstring path;
  // SAPI stream number of this utterance; events of any other stream belong
  // to something that was already stopped.
  ULONG stream = 0;
  // When the text had to be wrapped in SAPI XML: for each position of the
  // string given to SAPI, the matching position in `text`. Empty otherwise.
  std::vector<int> offsets;
};

// The format id of plain wave audio (SAPI's SPDFID_WaveFormatEx), spelled
// out here so that the plugin does not have to link against sapi.lib for it.
const GUID kWaveFormatId = {0xC31ADBAE,
                            0x527F,
                            0x4FF5,
                            {0xA2, 0x30, 0xF6, 0x2B, 0xB6, 0x1F, 0xF7, 0x0C}};

struct VoiceInfo {
  ComPtr<ISpObjectToken> token;
  std::string id;
  std::string name;
  std::string locale;
  std::string locale_lower;  // for case-insensitive language matching
  std::string gender;
  std::string quality;
};

// Reads a string attribute; returns "" when it is missing.
std::string ReadString(ISpDataKey* key, const wchar_t* name) {
  LPWSTR value = nullptr;
  std::string result;
  if (key != nullptr && SUCCEEDED(key->GetStringValue(name, &value)) &&
      value != nullptr) {
    result = Narrow(value);
  }
  if (value != nullptr) CoTaskMemFree(value);
  return result;
}

// Windows keeps voices in two places. The classic SAPI category holds the
// "Desktop" voices; the OneCore category holds the newer, better-sounding
// set that Windows 10 and 11 install per language. SAPI can speak with tokens
// from either, so both are offered. (Narrator's "natural" voices are in
// neither: Windows does not expose them to applications.)
const wchar_t kOneCoreVoices[] =
    L"HKEY_LOCAL_MACHINE\\SOFTWARE\\Microsoft\\Speech_OneCore\\Voices";

void AppendVoices(const wchar_t* category_id, const char* quality,
                  std::vector<VoiceInfo>* voices) {
  ComPtr<ISpObjectTokenCategory> category;
  if (FAILED(CoCreateInstance(__uuidof(SpObjectTokenCategory), nullptr,
                              CLSCTX_ALL, IID_PPV_ARGS(&category)))) {
    return;
  }
  ComPtr<IEnumSpObjectTokens> tokens;
  if (FAILED(category->SetId(category_id, FALSE)) ||
      FAILED(category->EnumTokens(nullptr, nullptr, &tokens)) || !tokens) {
    return;
  }

  for (;;) {
    VoiceInfo info;
    ULONG fetched = 0;
    if (tokens->Next(1, &info.token, &fetched) != S_OK || fetched != 1) break;

    LPWSTR id = nullptr;
    if (SUCCEEDED(info.token->GetId(&id)) && id != nullptr) {
      info.id = Narrow(id);
      CoTaskMemFree(id);
    }
    if (info.id.empty()) continue;

    info.quality = quality;
    info.name = ReadString(info.token.Get(), nullptr);  // default value: display name
    if (info.name.empty()) info.name = info.id;

    ComPtr<ISpDataKey> attributes;
    if (SUCCEEDED(info.token->OpenKey(L"Attributes", &attributes)) && attributes) {
      // "Language" is a hexadecimal LCID, sometimes a ';'-separated list.
      const std::string language = ReadString(attributes.Get(), L"Language");
      if (!language.empty()) {
        const LCID lcid =
            static_cast<LCID>(std::strtoul(language.c_str(), nullptr, 16));
        wchar_t name[LOCALE_NAME_MAX_LENGTH] = {0};
        if (LCIDToLocaleName(lcid, name, LOCALE_NAME_MAX_LENGTH, 0) > 0) {
          info.locale = Narrow(name);
          info.locale_lower = Lower(info.locale);
        }
      }
      info.gender = Lower(ReadString(attributes.Get(), L"Gender"));
    }
    voices->push_back(std::move(info));
  }
}

std::vector<VoiceInfo> ListVoices() {
  std::vector<VoiceInfo> voices;
  // OneCore first, so a language-only request prefers the better voice.
  AppendVoices(kOneCoreVoices, "enhanced", &voices);
  AppendVoices(SPCAT_VOICES, "standard", &voices);
  return voices;
}

class FluentTtsPlugin : public flutter::Plugin {
 public:
  static void RegisterWithRegistrar(flutter::PluginRegistrarWindows* registrar);

  FluentTtsPlugin() = default;
  ~FluentTtsPlugin() override;

  FluentTtsPlugin(const FluentTtsPlugin&) = delete;
  FluentTtsPlugin& operator=(const FluentTtsPlugin&) = delete;

 private:
  void HandleMethodCall(
      const flutter::MethodCall<EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<EncodableValue>> result);

  bool EnsureVoice();
  const std::vector<VoiceInfo>& Voices(bool refresh = false);
  void Speak(std::unique_ptr<Job> job);
  void Stop();
  void CloseFile();
  void ApplyVoice(const Job& job);
  void Finish(const char* type, const char* message = nullptr);
  void Emit(const char* type, const std::string& id, const char* message = nullptr,
            int start = -1, int end = -1);
  void DrainEvents();
  static void __stdcall OnSapiEvent(WPARAM wparam, LPARAM lparam);

  std::unique_ptr<flutter::MethodChannel<EncodableValue>> methods_;
  std::unique_ptr<flutter::EventChannel<EncodableValue>> events_;
  std::unique_ptr<flutter::EventSink<EncodableValue>> sink_;

  ComPtr<ISpVoice> voice_;
  std::unique_ptr<Job> current_;
  bool paused_ = false;
  // The audio file being written while an utterance is rendered to a file.
  ComPtr<ISpStream> file_;

  // Installed voices, read from the registry once instead of per utterance.
  std::vector<VoiceInfo> voices_;
  bool voices_loaded_ = false;
  // What the SAPI voice is currently set to. Changing the voice reloads the
  // speech engine, so settings are only sent when an utterance needs
  // something different.
  std::string applied_voice_key_;
  long applied_rate_ = LONG_MIN;
  long applied_volume_ = LONG_MIN;
};

// static
void FluentTtsPlugin::RegisterWithRegistrar(
    flutter::PluginRegistrarWindows* registrar) {
  auto plugin = std::make_unique<FluentTtsPlugin>();
  FluentTtsPlugin* self = plugin.get();

  plugin->methods_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      registrar->messenger(), "fluent_tts/methods",
      &flutter::StandardMethodCodec::GetInstance());
  plugin->methods_->SetMethodCallHandler(
      [self](const auto& call, auto result) {
        self->HandleMethodCall(call, std::move(result));
      });

  plugin->events_ = std::make_unique<flutter::EventChannel<EncodableValue>>(
      registrar->messenger(), "fluent_tts/events",
      &flutter::StandardMethodCodec::GetInstance());
  plugin->events_->SetStreamHandler(
      std::make_unique<flutter::StreamHandlerFunctions<EncodableValue>>(
          [self](const EncodableValue* arguments,
                 std::unique_ptr<flutter::EventSink<EncodableValue>>&& events)
              -> std::unique_ptr<flutter::StreamHandlerError<EncodableValue>> {
            self->sink_ = std::move(events);
            return nullptr;
          },
          [self](const EncodableValue* arguments)
              -> std::unique_ptr<flutter::StreamHandlerError<EncodableValue>> {
            self->sink_.reset();
            return nullptr;
          }));

  registrar->AddPlugin(std::move(plugin));
}

FluentTtsPlugin::~FluentTtsPlugin() {
  if (voice_) {
    voice_->SetNotifySink(nullptr);
    voice_->Speak(nullptr,
                  file_ ? SPF_PURGEBEFORESPEAK
                        : (SPF_ASYNC | SPF_PURGEBEFORESPEAK),
                  nullptr);
  }
  CloseFile();
}

bool FluentTtsPlugin::EnsureVoice() {
  if (voice_) return true;
  // The Flutter runner has already initialised COM on this thread.
  ComPtr<ISpVoice> voice;
  if (FAILED(CoCreateInstance(__uuidof(SpVoice), nullptr, CLSCTX_ALL,
                              IID_PPV_ARGS(&voice))) ||
      !voice) {
    return false;
  }
  const ULONGLONG interest = SPFEI(SPEI_START_INPUT_STREAM) |
                             SPFEI(SPEI_END_INPUT_STREAM) |
                             SPFEI(SPEI_WORD_BOUNDARY);
  voice->SetInterest(interest, interest);
  voice->SetNotifyCallbackFunction(&FluentTtsPlugin::OnSapiEvent, 0,
                                   reinterpret_cast<LPARAM>(this));
  voice_ = voice;
  return true;
}

const std::vector<VoiceInfo>& FluentTtsPlugin::Voices(bool refresh) {
  if (refresh || !voices_loaded_) {
    voices_ = ListVoices();
    voices_loaded_ = true;
  }
  return voices_;
}

// static
void __stdcall FluentTtsPlugin::OnSapiEvent(WPARAM wparam, LPARAM lparam) {
  auto* self = reinterpret_cast<FluentTtsPlugin*>(lparam);
  if (self != nullptr) self->DrainEvents();
}

void FluentTtsPlugin::DrainEvents() {
  SPEVENT event;
  ULONG fetched = 0;
  while (voice_ && voice_->GetEvents(1, &event, &fetched) == S_OK &&
         fetched == 1) {
    if (current_ != nullptr && event.ulStreamNum == current_->stream) {
      switch (event.eEventId) {
        case SPEI_START_INPUT_STREAM:
          if (!current_->started) {
            current_->started = true;
            Emit("start", current_->id);
          }
          break;
        case SPEI_WORD_BOUNDARY: {
          // lParam is the character offset, wParam the length, in UTF-16
          // units of the string given to SAPI.
          int start = static_cast<int>(event.lParam);
          int end = start + static_cast<int>(event.wParam);
          const std::vector<int>& map = current_->offsets;
          if (!map.empty()) {
            int last = static_cast<int>(map.size()) - 1;
            start = map[std::min(std::max(start, 0), last)];
            end = map[std::min(std::max(end, 0), last)];
          }
          Emit("progress", current_->id, nullptr, start, end);
          break;
        }
        case SPEI_END_INPUT_STREAM:
          Finish("done");
          break;
        default:
          break;
      }
    }
    // Release whatever the event carries, as SpClearEvent would.
    if (event.elParamType == SPET_LPARAM_IS_POINTER ||
        event.elParamType == SPET_LPARAM_IS_STRING) {
      CoTaskMemFree(reinterpret_cast<void*>(event.lParam));
    } else if (event.elParamType == SPET_LPARAM_IS_TOKEN ||
               event.elParamType == SPET_LPARAM_IS_OBJECT) {
      auto* object = reinterpret_cast<IUnknown*>(event.lParam);
      if (object != nullptr) object->Release();
    }
  }
}

void FluentTtsPlugin::Emit(const char* type, const std::string& id,
                           const char* message, int start, int end) {
  if (!sink_) return;
  EncodableMap event;
  event[EncodableValue("type")] = EncodableValue(std::string(type));
  event[EncodableValue("id")] = EncodableValue(id);
  if (message != nullptr) {
    event[EncodableValue("message")] = EncodableValue(std::string(message));
  }
  if (start >= 0) {
    event[EncodableValue("start")] = EncodableValue(start);
    event[EncodableValue("end")] = EncodableValue(end);
  }
  sink_->Success(EncodableValue(event));
}

// Stops the utterance in progress, which reports "cancel".
void FluentTtsPlugin::Stop() {
  if (current_ == nullptr) return;
  const std::string id = current_->id;
  current_.reset();
  if (voice_) {
    // Drop what SAPI is speaking, then lift a pause so the next utterance is
    // not held back. A render is dropped without SPF_ASYNC, so that SAPI has
    // let go of the file before it is closed.
    const DWORD purge = file_ ? SPF_PURGEBEFORESPEAK
                              : (SPF_ASYNC | SPF_PURGEBEFORESPEAK);
    voice_->Speak(nullptr, purge, nullptr);
    if (paused_) voice_->Resume();
  }
  paused_ = false;
  CloseFile();
  Emit("cancel", id);
}

// Ends the current utterance with `type`.
void FluentTtsPlugin::Finish(const char* type, const char* message) {
  if (current_ == nullptr) return;
  const std::string id = current_->id;
  current_.reset();
  paused_ = false;
  // The file is complete before "done" is reported.
  CloseFile();
  Emit(type, id, message);
}

// Finishes the audio file of a render, if there is one, and gives the voice
// its normal output, the default audio device, back.
void FluentTtsPlugin::CloseFile() {
  if (!file_) return;
  if (voice_) voice_->SetOutput(nullptr, TRUE);
  file_->Close();
  file_.Reset();
}

void FluentTtsPlugin::ApplyVoice(const Job& job) {
  const std::string want = Lower(job.language);
  const std::string key = "v:" + job.voice_id + "|l:" + want;
  if (key == applied_voice_key_) return;

  const std::vector<VoiceInfo>& voices = Voices();
  ISpObjectToken* chosen = nullptr;
  if (!job.voice_id.empty()) {
    for (const VoiceInfo& voice : voices) {
      if (voice.id == job.voice_id) {
        chosen = voice.token.Get();
        break;
      }
    }
  }
  if (chosen == nullptr && !want.empty()) {
    const std::string prefix = want + "-";
    for (const VoiceInfo& voice : voices) {
      if (voice.locale_lower == want || voice.locale_lower.rfind(prefix, 0) == 0) {
        chosen = voice.token.Get();
        break;
      }
    }
  }
  // A null token selects the system default voice.
  if (SUCCEEDED(voice_->SetVoice(chosen))) applied_voice_key_ = key;
}

// Starts `job` now, replacing whatever is in progress.
void FluentTtsPlugin::Speak(std::unique_ptr<Job> job) {
  Stop();
  current_ = std::move(job);
  Job& current = *current_;

  ApplyVoice(current);
  // SAPI defines its speed scale as 3^(rate/10): -10 is a third of normal
  // speed and 10 is three times normal, so this conversion is exact.
  const long rate =
      ClampLong(10.0 * std::log(current.rate) / std::log(3.0), -10, 10);
  if (rate != applied_rate_) {
    voice_->SetRate(rate);
    applied_rate_ = rate;
  }
  const long volume = ClampLong(current.volume * 100.0, 0, 100);
  if (volume != applied_volume_) {
    voice_->SetVolume(static_cast<USHORT>(volume));
    applied_volume_ = volume;
  }

  std::wstring wrapped;
  const std::wstring* spoken = &current.text;
  DWORD flags = SPF_ASYNC | SPF_IS_NOT_XML;
  if (std::fabs(current.pitch - 1.0) >= 0.01) {
    // SAPI only changes pitch through XML, so the text is escaped and
    // wrapped, and a map back to the original positions is kept.
    const long pitch = ClampLong(10.0 * std::log2(current.pitch), -10, 10);
    wrapped = L"<pitch absmiddle=\"" + std::to_wstring(pitch) + L"\">";
    const size_t reserve = wrapped.size() + current.text.size() + 16;
    wrapped.reserve(reserve);
    current.offsets.reserve(reserve);
    current.offsets.assign(wrapped.size(), 0);
    for (size_t i = 0; i < current.text.size(); ++i) {
      const wchar_t c = current.text[i];
      const size_t before = wrapped.size();
      if (c == L'&') {
        wrapped += L"&amp;";
      } else if (c == L'<') {
        wrapped += L"&lt;";
      } else if (c == L'>') {
        wrapped += L"&gt;";
      } else {
        wrapped += c;
      }
      current.offsets.insert(current.offsets.end(), wrapped.size() - before,
                             static_cast<int>(i));
    }
    const std::wstring closing = L"</pitch>";
    wrapped += closing;
    // One extra entry so an end offset just past the text can be mapped.
    current.offsets.insert(current.offsets.end(), closing.size() + 1,
                           static_cast<int>(current.text.size()));
    spoken = &wrapped;
    flags = SPF_ASYNC | SPF_IS_XML;
  }

  if (!current.path.empty()) {
    // Send the audio into a WAV file instead of to the speakers: 22.05 kHz,
    // 16-bit, mono, which is what SAPI voices produce.
    WAVEFORMATEX format = {};
    format.wFormatTag = 1;  // WAVE_FORMAT_PCM
    format.nChannels = 1;
    format.nSamplesPerSec = 22050;
    format.wBitsPerSample = 16;
    format.nBlockAlign = 2;
    format.nAvgBytesPerSec = 44100;
    ComPtr<ISpStream> file;
    if (FAILED(CoCreateInstance(__uuidof(SpStream), nullptr, CLSCTX_ALL,
                                IID_PPV_ARGS(&file))) ||
        !file ||
        FAILED(file->BindToFile(current.path.c_str(), SPFM_CREATE_ALWAYS,
                                &kWaveFormatId, &format, 0)) ||
        FAILED(voice_->SetOutput(file.Get(), TRUE))) {
      Finish("error", "The audio file could not be created.");
      return;
    }
    file_ = file;
  }

  ULONG stream = 0;
  if (FAILED(voice_->Speak(spoken->c_str(), flags, &stream))) {
    Finish("error", "The speech engine rejected the text.");
    return;
  }
  current.stream = stream;
}

void FluentTtsPlugin::HandleMethodCall(
    const flutter::MethodCall<EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
  const std::string& method = call.method_name();
  const EncodableMap empty;
  const EncodableMap* found = call.arguments() != nullptr
                                  ? std::get_if<EncodableMap>(call.arguments())
                                  : nullptr;
  const EncodableMap& args = found != nullptr ? *found : empty;

  if (method == "speak" || method == "synthesizeToFile") {
    auto job = std::make_unique<Job>();
    job->id = StringArg(args, "id");
    job->text = Widen(StringArg(args, "text"));
    job->voice_id = StringArg(args, "voiceId");
    job->language = StringArg(args, "language");
    job->rate = NumberArg(args, "rate", 1.0);
    job->pitch = NumberArg(args, "pitch", 1.0);
    job->volume = NumberArg(args, "volume", 1.0);
    if (job->id.empty()) {
      result->Error("bad_arguments", "id and text are required.");
      return;
    }
    if (method == "synthesizeToFile") {
      job->path = Widen(StringArg(args, "path"));
      if (job->path.empty()) {
        result->Error("bad_arguments", "path is required.");
        return;
      }
    }
    if (!EnsureVoice()) {
      result->Error("engine_unavailable",
                    "The Windows speech engine (SAPI) could not be started.");
      return;
    }
    result->Success();
    Speak(std::move(job));
  } else if (method == "stop") {
    Stop();
    result->Success();
  } else if (method == "pause") {
    const bool ok = current_ != nullptr && !paused_ && voice_ &&
                    SUCCEEDED(voice_->Pause());
    if (ok) {
      paused_ = true;
      Emit("pause", current_->id);
    }
    result->Success(EncodableValue(ok));
  } else if (method == "resume") {
    const bool ok = current_ != nullptr && paused_ && voice_;
    if (ok) {
      paused_ = false;
      voice_->Resume();
      Emit("resume", current_->id);
    }
    result->Success(EncodableValue(ok));
  } else if (method == "getVoices") {
    const std::vector<VoiceInfo>& voices = Voices(BoolArg(args, "refresh"));
    EncodableList list;
    list.reserve(voices.size());
    for (const VoiceInfo& voice : voices) {
      EncodableMap map;
      map[EncodableValue("id")] = EncodableValue(voice.id);
      map[EncodableValue("name")] = EncodableValue(voice.name);
      map[EncodableValue("locale")] = EncodableValue(voice.locale);
      map[EncodableValue("quality")] = EncodableValue(voice.quality);
      map[EncodableValue("gender")] = EncodableValue(
          voice.gender == "male" || voice.gender == "female"
              ? voice.gender
              : std::string("unspecified"));
      map[EncodableValue("requiresNetwork")] = EncodableValue(false);
      list.push_back(EncodableValue(map));
    }
    result->Success(EncodableValue(list));
  } else if (method == "openVoiceSettings") {
    // The Settings page where Windows voices are installed per language.
    const auto opened = reinterpret_cast<INT_PTR>(ShellExecuteW(
        nullptr, L"open", L"ms-settings:speech", nullptr, nullptr, SW_SHOWNORMAL));
    result->Success(EncodableValue(opened > 32));
  } else if (method == "configureAudio" || method == "getOutputVolume") {
    // Nothing to configure or read: Windows has no silent switch, and the
    // app cannot see the system volume.
    result->Success();
  } else {
    result->NotImplemented();
  }
}

}  // namespace

void FluentTtsPluginCApiRegisterWithRegistrar(
    FlutterDesktopPluginRegistrarRef registrar) {
  FluentTtsPlugin::RegisterWithRegistrar(
      flutter::PluginRegistrarManager::GetInstance()
          ->GetRegistrar<flutter::PluginRegistrarWindows>(registrar));
}

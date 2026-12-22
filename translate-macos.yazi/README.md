# translate-macos.yazi

Writes English subtitles for the hovered video using only on-device Apple models. The spoken language is detected, the speech is transcribed by the Speech framework on the Neural Engine, and it is translated by the Translation framework. Nothing leaves the Mac and no Python or downloaded ML runtime is needed.

The subtitles are saved as `<video>.srt` next to the video. They are written live: each sentence is translated as soon as it is complete and its subtitles are appended, so the file fills in while the video is still being processed.

Requires macOS 26 or newer (automatic language detection was tested on macOS 27), Yazi 26.9.1 or newer and the Xcode Command Line Tools (`xcode-select --install`). On first use the plugin compiles its Swift helper into `~/Library/Caches/translate-macos`, and rebuilds it after an update. FFmpeg is optional: MP4, MOV and M4V are decoded by AVFoundation, and other containers (MKV, WebM, AVI and so on) need `ffmpeg` in `/opt/homebrew/bin` or `/usr/local/bin`.

## Installation

```sh
ya pkg add deppess/yazi-plugins:translate-macos
```

## Usage

```toml
# keymap.toml
[[mgr.prepend_keymap]]
on = ["n", "t"]
run = "plugin translate-macos"
desc = "Translate to English"
```

The spoken language is detected. To skip detection, give a language code instead: `plugin translate-macos -- ja`.

Each translation is a task in the task manager (`w`). Its bar shows the subtitles written so far, with the percentage on the right. The percentage covers detection, transcription and translation, and the recheck of unclear passages. Each stage gets a share sized by its expected running time, estimated from the video's length and how much of it is speech, so the percentage follows elapsed time. Building the helper on first use takes no share; the task's log says it is building. `x` there cancels it: the helper stops at once and the partly written subtitles are removed, as they are when Yazi quits mid-run. When it finishes, the cursor moves to the new `.srt`.

To keep task progress out of the status bar and in the task manager only, add this to `init.lua`:

```lua
function Progress:redraw() return {} end
```

## Language detection

The spoken language is identified by Speech's own language detector, the model macOS uses to recognise which language you are speaking. It is a SpeechAnalyzer module that the framework includes but leaves out of its public interface. It knows all 65 locales that Speech and Dictation can transcribe, needs no per-language downloads, and runs on the Neural Engine at well over 100 times real time.

Before transcribing, the plugin maps the language through the whole video, ten seconds at a time. The language heard most becomes the main language, which a language given with `-- ja` overrides. Windows the detector is unsure of, such as music or silence, only count when there is nothing else. On clear speech it is typically over 0.9 sure, even for a second of audio.

When no language holds 70% of what the detector heard, or it was unsure throughout, the three clearest windows are transcribed in each likely language, and the language whose speech model hears them best becomes the main one: a model for the wrong language writes guesses it is unsure of. If no model hears them well either, the plugin says it can't tell the language, and a language code such as `-- ja` still works.

Because the detector isn't public API, `build.sh` builds the helper against a copy of the SDK's Speech interface with the declarations in `speech-spi.swiftinterface` added, and weak-links Speech. On a macOS without the detector, auto-detection says so, and a language code still works.

## Privacy

Speech and translation run on the Mac with installed models only, and the helper has no network code. The only thing written is the subtitle file, readable by you alone (mode 600). No transcript, log or cache of what was heard or translated is kept: the task log carries progress lines only, and the helper's debug output is compiled out.

To see what the detector heard, build a debug helper, which prints transcripts to the terminal: `TRANSLATE_BUILD_FLAGS=-DTRANSLATE_DEBUG ./build.sh /tmp/translate-debug`, then `TRANSLATE_DEBUG=1 /tmp/translate-debug <video> <output.srt> auto en`.

## Mixed languages and unclear passages

A video can switch languages. Stretches the timeline puts in another language than the main one are transcribed again with that language's model. The detector is often sure of a wrong language over noise, music or mumbling, and a wrong model writes plausible nonsense, so the other model's lines only replace the main model's where they win: the other model is at least 0.6 sure and 0.15 surer than the main model over the same time, and its text reads as its language. Everywhere else the main model's lines stand.

Each subtitle also carries the speech model's confidence. Low-confidence lines are usually a short passage in another language or noise, and come out as phonetic nonsense. After the main pass, the detector identifies each one of at least 1.5 seconds again. If it's another language, the line is transcribed in that language, and that transcription replaces it by the same rule. A line that still reads plainly in its language, such as overlapping voices, stays, and the rest is dropped as noise.

## Subtitles

Words are grouped into sentences with NaturalLanguage's tokenizer, which knows abbreviations and scripts without spaces. Each sentence is translated whole by the Translation framework's high-fidelity model, which keeps slang, swearing and explicit language without softening it, and sentences that pile up while translation is busy are translated in batches of four, about 5% faster than one at a time. A line the translator fails on keeps its own text rather than ending the run; only several failures in a row stop it.

The translation is then laid out after [Netflix's timed text guidelines](https://backlothelp.netflix.com/hc/en-us/articles/215758617):

- Each subtitle has at most two balanced lines of 42 characters (16 for scripts without spaces) and lasts at most 7 seconds.
- A longer sentence is split across subtitles, preferably after punctuation or at a pause, with the translation shared out in proportion. Each break in the translation moves to nearby punctuation, so subtitles end between clauses rather than inside one.
- A subtitle stays up at least five-sixths of a second, and long enough to read at 17 characters a second, running into the silence before the next one and leaving two frames between them.

## Configuration

```lua
-- init.lua
require("translate-macos"):setup({
	target = "en",
})
```

- `target`: the subtitle language. When it matches the source, the speech is only transcribed.

## Languages

Transcription uses `SpeechTranscriber`, Apple's long-form model, where it supports the language: English, German, Spanish, French, Italian, Portuguese, Japanese, Korean, Chinese, Cantonese, Hindi and several other Indian languages. Other languages fall back to `DictationTranscriber`, the Dictation model, which adds Arabic, Catalan, Czech, Danish, Dutch, Finnish, Greek, Hebrew, Croatian, Hungarian, Indonesian, Malay, Norwegian, Polish, Romanian, Russian, Slovak, Swedish, Thai, Turkish, Ukrainian and Vietnamese. Dictation may leave out punctuation, so its sentences break at pauses, or after 20 seconds.

The speech model for a language downloads automatically the first time it is used. Speech keeps at most five languages reserved per app beyond the system's own. The plugin releases the oldest to make room for a new one, and macOS may then remove that model, so it downloads again the next time it is needed.

Translation models are not downloaded automatically. If a language is missing, the plugin says so. Add it in System Settings › General › Language & Region › Translation Languages.

## License

This plugin is licensed under PolyForm Strict License 1.0.0 (`SPDX-License-Identifier: PolyForm-Strict-1.0.0`). See [LICENSE](LICENSE).

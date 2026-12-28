// SPDX-License-Identifier: GPL-3.0-or-later
import AVFoundation
import Foundation
import MynahCore
import MynahEngine

// mynah-cli [--model <id>] download            — fetch the model (Parakeet v3 by default) into its cache
// mynah-cli [--model <id>] transcribe <file>   — transcribe an audio file and print the text
// mynah-cli [--model <id>] live <file>         — stream a file at real-time speed, print live updates
//                                               (--polish: also polish them as the bar does, R58; prints "P" lines)
// mynah-cli [--model <id>] dictate <file> [out] — stop→paste time before/after 0.7.4 (real-time playback; out.*.txt texts)
// mynah-cli polish [text…]                    — text polish (R58): download/load the model, polish each line
//                                               (arguments, or stdin lines), print the pasted text and timings
// mynah-cli polish --eval <tsv>                — score polish on scripts/polish-eval.tsv (fixed / false edits / rejected);
//                                               «word[?]» in the heard column: heard unsure (0.8.5), marked for the
//                                               model as in the app (--no-marks: polished without them, to compare)
// mynah-cli [--model <id>] words <file>…     — one full-context pass, every word with its confidence (JSON lines)
//   polish options: --instruction <text> (own polish instruction), --allow-style (the relaxed guard an own instruction gets in the app)
//   --context <text> (polish, dictate): earlier text in the window (R60), evaluated ahead as at recording start;
//   --no-context (polish --eval): ignore the eval file's context column; MYNAH_CONTEXT_COLD=1 (dictate): not evaluated ahead;
//   MYNAH_CONTEXT_RACE=1 (dictate): evaluated while the file plays, as in the app (dropped at stop if not done; =wait: waited for)
// <id>: parakeet-tdt-0.6b-v3 | tinyasr-en-ru-uk | tinyasr-bg-sr-hr-bs-sl-mk (tinyasr files: same folder as the app)
// MYNAH_LANGS=ru,en (tinyasr): primary language, then the second one (R61), as Settings sets them; unset: all of the
//   model's languages at once, the library picking per piece (how 0.8.1 recognized with every language checked)

let usage = "usage: mynah-cli [--model <\(SpeechModel.allCases.map(\.rawValue).joined(separator: "|"))>] "
    + "download | transcribe <audio-file> | live <audio-file> | polish [text] | polish --eval <tsv>"
var args = Array(CommandLine.arguments.dropFirst())
var model = SpeechModel.default
let livePolishOn = args.contains("--polish")
args.removeAll { $0 == "--polish" }
let allowStyle = args.contains("--allow-style")
args.removeAll { $0 == "--allow-style" }
var instruction: String?
if let i = args.firstIndex(of: "--instruction"), i + 1 < args.count {
    instruction = args[i + 1]
    args.removeSubrange(i...(i + 1))
}
let style = PolishStyle(instruction: instruction, allowStyleChanges: allowStyle)
let noContext = args.contains("--no-context")
args.removeAll { $0 == "--no-context" }
let noMarks = args.contains("--no-marks")
args.removeAll { $0 == "--no-marks" }
var contextText = ""
if let i = args.firstIndex(of: "--context"), i + 1 < args.count {
    contextText = args[i + 1]
    args.removeSubrange(i...(i + 1))
}
if let i = args.firstIndex(of: "--model") {
    guard i + 1 < args.count, let chosen = SpeechModel(rawValue: args[i + 1]) else {
        print(usage)
        exit(2)
    }
    model = chosen
    args.removeSubrange(i...(i + 1))
}
guard let command = args.first else {
    print(usage)
    exit(2)
}

let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("Mynah", isDirectory: true)

if command == "polish" {
    let polisher = TextPolisher(directory: PolishModel.directory(support: support))
    do {
        let t0 = Date()
        try await polisher.prepare { p in
            FileHandle.standardError.write(Data(String(format: "\rdownload %.0f%%", p * 100).utf8))
        }
        FileHandle.standardError.write(Data(String(format: "\npolish model ready in %.2fs\n", Date().timeIntervalSince(t0)).utf8))
        let t1 = Date()
        try await polisher.warm(style)
        FileHandle.standardError.write(Data(String(format: "instruction evaluated in %.2fs\n", Date().timeIntervalSince(t1)).utf8))
        if !contextText.isEmpty {
            let t2 = Date()
            try await polisher.warm(style, context: contextText)
            FileHandle.standardError.write(Data(String(format: "context (%d chars) evaluated in %.2fs\n", contextText.count,
                                                       Date().timeIntervalSince(t2)).utf8))
        }
    } catch {
        FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
        exit(1)
    }
    if args.count > 2, args[1] == "--eval" {
        await polishEval(path: args[2], polisher: polisher)
        await polisher.unload()
        exit(0)
    }
    let lines = args.count > 1 ? [args.dropFirst().joined(separator: " ")] : Array(AnyIterator { readLine() })
    for line in lines where !line.isEmpty {
        let t1 = Date()
        let result = await PolishStep.run(line, enabled: true, allowStyleChanges: style.allowStyleChanges,
                                          context: contextText) { text in
            try await polisher.polish(text, style: style, context: contextText)
        }
        print(String(format: "%.2fs %@ | %@ -> %@", Date().timeIntervalSince(t1), result.outcome.rawValue, line, result.text))
        if result.outcome == .rejected, let raw = try? await polisher.polish(line, style: style, context: contextText) {
            print("      model said: \(raw)")  // greedy decoding: the same text the guard rejected
        }
    }
    await polisher.unload()  // llama.cpp's Metal backend asserts at exit if a model is still loaded
    exit(0)
}
let engine = SpeechEngines.make(model, support: support)
if let langs = ProcessInfo.processInfo.environment["MYNAH_LANGS"] { engine.setLanguages(langs.split(separator: ",").map(String.init)) }
do {
    let t0 = Date()
    try await engine.load { p in
        FileHandle.standardError.write(Data(String(format: "\rdownload %.0f%%", p * 100).utf8))
    }
    let location = model.engine == .parakeet
        ? ParakeetEngine.modelDirectory.path : ModelStorage.directory(for: model, support: support).path
    FileHandle.standardError.write(Data(String(format: "\n%@ ready in %.1fs at %@\n",
        model.rawValue, Date().timeIntervalSince(t0), location).utf8))

    switch command {
    case "download":
        break
    case "words" where args.count >= 2:
        for path in args.dropFirst() {
            print("# \(path)")
            let samples = try AudioFileReader.samples(URL(fileURLWithPath: path))
            if let tiny = engine as? TinyASREngine {
                for piece in try await tiny.pieces(samples: samples) { print(piece) }
            } else if let parakeet = engine as? ParakeetEngine {
                let words = try await parakeet.words(samples: samples).words.map { ["text": $0.text, "conf": $0.conf ?? 1] as [String: Any] }
                print(String(decoding: try JSONSerialization.data(withJSONObject: words), as: UTF8.self))
            }
        }
    case "transcribe" where args.count >= 2:
        let t1 = Date()
        let raw = try await engine.transcribe(file: URL(fileURLWithPath: args[1]))
        print(TranscriptCleaner.clean(raw) ?? "")
        FileHandle.standardError.write(Data(String(format: "transcribed in %.2fs\n", Date().timeIntervalSince(t1)).utf8))
    case "live" where args.count >= 2:
        // Feed the file as 16 kHz mono in 100 ms chunks at real-time speed and print live updates.
        let t0 = Date()
        let stamp: @Sendable () -> String = { String(format: "[%5.2fs]", Date().timeIntervalSince(t0)) }
        var polisher: TextPolisher?
        var loop: LivePolishLoop?
        if livePolishOn {
            let p = TextPolisher(directory: PolishModel.directory(support: support))
            try await p.prepare(progress: nil)
            polisher = p
            loop = await MainActor.run {
                LivePolishLoop(allowStyleChanges: style.allowStyleChanges, polish: { try await p.polish($0, style: style) },
                               show: { print("\(stamp()) P \($0)") },
                               busy: { print("\(stamp()) P \($0 ? "pass started" : "pass done")") })
            }
        }
        let onText: @Sendable (String) -> Void = { [loop] text in
            print("\(stamp()) \(text)")
            if let loop, let clean = TranscriptCleaner.clean(text) { Task { @MainActor in loop.update(clean) } }
        }
        var session = await engine.liveStarter()?(onText)
        // WB_LIVE="chunk,left,right" overrides Parakeet's window layout for experiments.
        if let parakeet = engine as? ParakeetEngine, var factory = await parakeet.liveSessions,
           let spec = ProcessInfo.processInfo.environment["WB_LIVE"]?.split(separator: ",").compactMap({ Double($0) }),
           spec.count == 3 {
            (factory.chunk, factory.left, factory.right) = (spec[0], spec[1], spec[2])
            await session?.stop()
            session = factory.start(onText: onText)
        }
        guard let session else { exit(1) }
        let samples = try AudioFileReader.samples(URL(fileURLWithPath: args[1]))
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: SpeechEngines.sampleRate,
                                   channels: 1, interleaved: false)!
        let chunk = Int(SpeechEngines.sampleRate / 10)
        for start in stride(from: 0, to: samples.count, by: chunk) {
            let part = samples[start..<min(start + chunk, samples.count)]
            guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(part.count)) else { break }
            buf.frameLength = AVAudioFrameCount(part.count)
            part.withUnsafeBufferPointer { buf.floatChannelData![0].update(from: $0.baseAddress!, count: part.count) }
            session.feed(buf)
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        try await Task.sleep(nanoseconds: 1_500_000_000)
        await session.stop()
        if let loop {
            await MainActor.run { loop.stop() }
            await polisher?.unload()
        }
    case "dictate" where args.count >= 2:
        // Stop→paste time (0.7.4): «before» = the whole recording recognized and polished after stop (0.7.3);
        // «after» = the file played at real-time speed into DictationPipeline, then the time `finish` takes.
        let samples = try AudioFileReader.samples(URL(fileURLWithPath: args[1]))
        let polisher = TextPolisher(directory: PolishModel.directory(support: support))
        try await polisher.prepare(progress: nil)
        try await polisher.warm(style)
        let race = ProcessInfo.processInfo.environment["MYNAH_CONTEXT_RACE"]
        let gate = PolishContextGate(context: contextText)
        if !contextText.isEmpty, ProcessInfo.processInfo.environment["MYNAH_CONTEXT_COLD"] == nil, race == nil {
            let t = Date()
            try await polisher.warm(style, context: contextText)  // the app does this when recording starts
            print(String(format: "context %d chars evaluated in %.2fs", contextText.count, Date().timeIntervalSince(t)))
        }
        let debug = ProcessInfo.processInfo.environment["MYNAH_PIPELINE_DEBUG"] != nil
        let clock = Date()
        let polish: DictationPipeline.MarkedPolish = { text, dictation, uncertain in
            let t = Date()
            let context = gate.context
            let r = await PolishStep.run(text, enabled: true, allowStyleChanges: style.allowStyleChanges, context: context,
                                         dictation: dictation, uncertain: noMarks ? [] : uncertain) {
                try await polisher.polish($0, style: style, context: context, dictation: dictation)
            }
            if debug {
                FileHandle.standardError.write(Data(String(format: "[%6.2f] polish %3d chars (dictation so far %3d) %.2fs %@ | %@ -> %@\n",
                    t.timeIntervalSince(clock), text.count, dictation.count, Date().timeIntervalSince(t), r.outcome.rawValue,
                    text, r.text).utf8))
            }
            return r
        }
        let out = args.count >= 3 ? args[2] : nil
        let t0 = Date()
        let raw = try await engine.transcribe(samples: samples)
        let t1 = Date()
        // With MYNAH_CONTEXT_RACE the context must not be in the cache before playing: «before» polishes without it.
        let before = race == nil ? await polish(TranscriptCleaner.clean(raw) ?? "", "", [])
            : await PolishStep.run(TranscriptCleaner.clean(raw) ?? "", enabled: true) { try await polisher.polish($0, style: style) }
        let t2 = Date()
        print(String(format: "before: stt %.2fs + polish %.2fs = %.2fs (%d chars)", t1.timeIntervalSince(t0),
                     t2.timeIntervalSince(t1), t2.timeIntervalSince(t0), before.text.count))
        let pipeline = await MainActor.run {
            DictationPipeline(recognize: { try await engine.recognize(samples: $0) },
                              prepare: { TranscriptCleaner.clean($0) }, markedPolish: polish)
        }
        let chunk = Int(SpeechEngines.sampleRate / 10)
        let warmup: Task<Void, Never>? = race == nil || contextText.isEmpty ? nil : Task {
            let t = Date()
            do {
                try await polisher.warm(style, context: contextText)
                gate.ready()
                print(String(format: "context evaluated while playing in %.2fs", Date().timeIntervalSince(t)))
            } catch { print(String(format: "context dropped after %.2fs", Date().timeIntervalSince(t))) }
        }
        let start = Date()
        for (i, from) in stride(from: 0, to: samples.count, by: chunk).enumerated() {
            let part = Array(samples[from..<min(from + chunk, samples.count)])
            await MainActor.run { pipeline.append(part) }
            let due = start.addingTimeInterval(Double(i + 1) / 10)
            if due > Date() { try await Task.sleep(nanoseconds: UInt64(due.timeIntervalSinceNow * 1e9)) }
        }
        let t3 = Date()
        if race != "wait", gate.recordingStopped() { warmup?.cancel() }
        if debug { FileHandle.standardError.write(Data(String(format: "[%6.2f] stop\n", t3.timeIntervalSince(clock)).utf8)) }
        let after = try await pipeline.finish(samples)
        print(String(format: "after: stop→text %.2fs (trimmed %.1fs silence, stt after stop %.2fs (waited %.2fs, tail %.1fs, %d words), polish after stop %.2fs (waited %.2fs), %d pieces before stop, "
                     + "polish reused %d chars, new %d chars, fallback %@)", Date().timeIntervalSince(t3), after.trimmed,
                     after.sttSeconds, after.sttWait, after.tailSeconds, after.tailWords, after.polishSeconds, after.polishWait, after.piecesBeforeStop, after.reusedChars, after.newChars, after.fallback ? "yes" : "no"))
        if let out {
            try (TranscriptCleaner.clean(raw) ?? "").write(toFile: out + ".before.raw.txt", atomically: true, encoding: .utf8)
            try before.text.write(toFile: out + ".before.txt", atomically: true, encoding: .utf8)
            try after.recognized.write(toFile: out + ".after.raw.txt", atomically: true, encoding: .utf8)
            try after.text.write(toFile: out + ".after.txt", atomically: true, encoding: .utf8)
        }
        await polisher.unload()
    default:
        print(usage)
        exit(2)
    }
} catch {
    FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
    exit(1)
}

/// `polish --eval <tsv>` (scripts/polish-eval.tsv): polishes each line with the real model and counts, by words
/// (punctuation and case ignored): fixed, missed (left as heard), false edits (pasted words that are neither the
/// expected nor the heard ones), rejected by the guard; plus the time per phrase.
func polishEval(path: String, polisher: TextPolisher) async {
    func words(_ s: String) -> [String] {
        s.lowercased().replacingOccurrences(of: "ё", with: "е").split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" }).map(String.init)
    }
    guard let content = try? String(contentsOfFile: path, encoding: .utf8) else {
        print("cannot read \(path)")
        return
    }
    var counts: [String: Int] = [:]
    var times: [Double] = []
    for line in content.split(separator: "\n") where !line.hasPrefix("#") {
        let cols = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard cols.count == 3 || cols.count == 4 else { continue }
        let (kind, marked, expected) = (cols[0], cols[1], cols[2])
        // «word[?]»: heard unsure (0.8.5), marked for the model as the app does (`--no-marks`: not).
        let (heard, found) = WordConfidence.parse(marked)
        let uncertain: Set<String> = noMarks ? [] : found
        let context = cols.count == 4 && !noContext ? cols[3] : ""
        try? await polisher.warm(style, context: context)  // the app evaluates the context when recording starts
        let t = Date()
        let echoed = Box(false)
        let result = await PolishStep.run(heard, enabled: true, allowStyleChanges: style.allowStyleChanges,
                                          context: context, uncertain: uncertain) { text in
            let answer = try await polisher.polish(text, style: style, context: context)
            if answer?.contains("[?]") == true || answer?.contains("[ ?") == true { echoed.value = true }
            return answer
        }
        if echoed.value { counts["marks echoed by the model (taken out)", default: 0] += 1 }
        times.append(Date().timeIntervalSince(t))
        let verdict: String
        if result.outcome == .rejected {
            verdict = "rejected"
        } else if result.outcome != .polished {
            verdict = result.outcome.rawValue
        } else if words(result.text) == words(expected) {
            verdict = kind == "fix" ? "fixed" : "kept"
        } else if words(result.text) == words(heard) {
            verdict = "missed"
        } else {
            verdict = "false-edit"
        }
        counts["\(kind) \(verdict)", default: 0] += 1
        print(String(format: "%-14@ %.2fs | %@ -> %@", "\(kind) \(verdict)" as NSString, times.last!, heard, result.text))
        if verdict == "rejected", let raw = try? await polisher.polish(heard, style: style, context: context) {
            print("               model said: \(raw)")
        }
    }
    let sorted = times.sorted()
    print("\n" + counts.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: ", "))
    if !sorted.isEmpty {
        print(String(format: "time per phrase: median %.2fs, max %.2fs", sorted[sorted.count / 2], sorted.last!))
    }
}

final class Box<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}

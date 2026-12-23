import Foundation
import Vision

/// Reads the words in pictures, on this Mac, with the same recogniser as Live Text.
enum ImageText {
    static let maxLength = 20_000

    static func recognize(_ path: String) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        try? VNImageRequestHandler(url: URL(fileURLWithPath: path)).perform([request])
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        return String(lines.joined(separator: "\n").prefix(maxLength))
    }

    /// `Blink --read-text a.png b.png`: one line of JSON per picture.
    static func helperMain(_ paths: [String]) {
        for path in paths {
            if let line = try? JSONEncoder().encode([path, autoreleasepool { recognize(path) }]) {
                FileHandle.standardOutput.write(line + [10])
            }
        }
    }

    /// Reads several pictures in a helper that quits when it's done: the recogniser takes up more memory than all of
    /// Blink, for something needed a few times a day. Blocks. Pictures it couldn't get to are left out.
    static func readInHelper(_ paths: [String]) -> [String: String] {
        guard !paths.isEmpty, let tool = Bundle.main.executableURL else { return [:] }
        let p = Process(), out = Pipe()
        p.executableURL = tool
        p.arguments = ["--read-text"] + paths
        p.qualityOfService = .utility
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [:] }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return parse(data)
    }

    static func parse(_ data: Data) -> [String: String] {
        var found: [String: String] = [:]
        for line in data.split(separator: 10) {
            if let pair = try? JSONDecoder().decode([String].self, from: line), pair.count == 2 { found[pair[0]] = pair[1] }
        }
        return found
    }
}

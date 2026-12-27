import Foundation

@main struct PromptTests {
  static func main() throws {
    let source = "Лист + 100% ☁.txt"
    let existing = FileManager.default.currentDirectoryPath + "/" + source
    let transcript = try String(contentsOfFile: "transcript.txt", encoding: .utf8)
    let begin = transcript.range(of: "Would you like to replace the existing file:")!.lowerBound
    let end = transcript.range(of: "\n? (Y)es")!.lowerBound
    let raw = String(transcript[begin..<end])
    let parsed = ReplacementDetails(raw)!
    precondition(parsed.incoming.path == source)
    precondition(
      URL(fileURLWithPath: parsed.existing.path).resolvingSymlinksInPath()
        == URL(fileURLWithPath: existing).resolvingSymlinksInPath())
    precondition(parsed.incoming.size.hasPrefix("9 bytes"))
    precondition(parsed.existing.size.hasPrefix("3 bytes"))
    precondition(!parsed.existing.modified.isEmpty)
    precondition(!parsed.incoming.modified.isEmpty)
    let local = ReplacementDetails(
      existing + "\n→ " + FileManager.default.currentDirectoryPath + "/incoming.zip")!
    precondition(local.incoming.path == existing)
    precondition(local.existing.path.hasSuffix("/incoming.zip"))
    precondition(!local.existing.size.isEmpty && !local.incoming.modified.isEmpty)
    for malformed in [
      "", "one\n→ two", raw + raw, raw.replacingOccurrences(of: "  Path:", with: "  New:"),
    ] {
      precondition(ArchivePrompts.overwrite(malformed) == "q")
    }
    print("PASS existing and incoming details for 7zz and file transfers, malformed prompts cancel")
  }
}

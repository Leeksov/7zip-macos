import Foundation

@main struct OverwriteTests {
  static func main() throws {
    alarm(45)
    let engine = Engine()
    let fm = FileManager.default
    let cwd = fm.currentDirectoryPath
    let files = ["alpha.txt", "beta.txt"]
    let cases: [(String, [String], String)] = [
      ("plain.zip", [], ""), ("AES.zip", ["-mem=AES256"], "a"),
      ("locked.7z", ["-mhe=on"], "y"), ("open.7z", ["-mhe=off"], "q"),
    ]
    for file in files { try "new".write(toFile: file, atomically: true, encoding: .utf8) }
    try fm.createDirectory(atPath: "out", withIntermediateDirectories: false)
    for (archive, options, key) in cases {
      _ = try engine.run(["a"] + options + ["--", archive] + files, cwd: cwd, password: key)
      let args = ["x", "-ask", "-bsp1", "-spd", "-oout", "--", archive]
      for answer in ["n", "s", "y", "a", "u", "q", "invalid", "cancel"] {
        for file in try fm.contentsOfDirectory(atPath: "out") {
          try fm.removeItem(atPath: "out/" + file)
        }
        for file in files {
          try "old".write(toFile: "out/" + file, atomically: true, encoding: .utf8)
        }
        var prompts = 0
        if !key.isEmpty && answer == "n" {
          do {
            _ = try engine.run(args, cwd: cwd, password: "wrong", overwrite: { _ in fatalError() })
            fatalError("wrong password accepted")
          } catch EngineError.wrongPassword {}
        }
        let cancel = ["q", "invalid", "cancel"].contains(answer)
        do {
          _ = try engine.run(
            args, cwd: cwd, password: key,
            overwrite: { text in
              precondition(text.contains("with the file from archive:"))
              precondition(text.components(separatedBy: "Path:").count == 3)
              prompts += 1
              if answer == "cancel" {
                precondition(engine.togglePause())
                engine.cancel()
                return "a"
              }
              if answer == "n" {
                precondition(engine.togglePause())
                precondition(!engine.togglePause())
              }
              return answer
            })
          precondition(!cancel)
        } catch EngineError.cancelled { precondition(cancel) }
        precondition(!engine.togglePause())
        precondition(prompts == (["y", "n"].contains(answer) ? 2 : 1))
        for file in files {
          let value = try String(contentsOfFile: "out/" + file, encoding: .utf8)
          precondition(value == (["y", "a"].contains(answer) ? "new" : "old"))
        }
        let count = try fm.contentsOfDirectory(atPath: "out").count
        precondition(count == (answer == "u" ? 4 : 2))
        print("PASS", archive, answer)
      }
    }
  }
}

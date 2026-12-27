import Foundation

extension Suite {
  func engineChecks() {
    test("Parse the 26.06 memory usage report without retrying unrelated failures") {
      let log =
        "  2 GB : required memory usage size\n  1 GB : allowed memory usage limit\nERROR: Memory usage limit was exceeded.\n"
      guard case .memoryLimit(let required, let allowed) = EngineError.memoryReport(log) else {
        throw CocoaError(.fileReadCorruptFile)
      }
      try require(required == 2 && allowed == 1, "Incorrect limits")
      try require(EngineError.memoryReport("ERROR: Bad archive") == nil, "Unexpected retry")
    }
    test("Cancellation before committing an archive update") {
      try write(bytes, "before")
      try write(original, "after")
      try run(["a", "--", "test.7z", "before"])
      let previous = try Data(contentsOf: path("test.7z"))
      let job = ArchiveUpdate(
        path: path("test.7z").path, sources: [(path("after").path, "before")], password: "",
        encryptedHeaders: false, engine: engine)
      var cancelled = false
      do {
        try job.commit { _ in self.engine.cancel() }
      } catch EngineError.cancelled {
        cancelled = true
      }
      try require(cancelled, "Update ignored cancellation")
      try verify("test.7z", previous)
      let files = try fm.contentsOfDirectory(atPath: dir.path)
      try require(!files.contains { $0.hasPrefix(".7zip-") }, "Leftover staging directory")
      try run(["t", "--", "test.7z"])
    }
    test("Reject ambiguous or recursive staging paths") {
      try write(bytes, "before")
      try write(original, "after")
      try run(["a", "--", "test.zip", "before"])
      let previous = try Data(contentsOf: path("test.zip"))
      try fm.createDirectory(at: path("other"), withIntermediateDirectories: false)
      try fm.createSymbolicLink(at: path("link"), withDestinationURL: path("other"))
      for sources in [
        [(path("after").path, "before\0extra")],
        [(dir.path, "folder")],
        [(path("link").path, "dir"), (path("after").path, "dir/item")],
      ] {
        let job = ArchiveUpdate(
          path: path("test.zip").path, sources: sources, password: "",
          encryptedHeaders: false, engine: engine)
        var rejected = false
        do {
          try job.commit { _ in }
        } catch { rejected = true }
        try require(rejected, "Unexpectedly accepted a conflicting source")
        try verify("test.zip", previous)
        let files = try fm.contentsOfDirectory(atPath: path("other").path)
        try require(files.isEmpty, "A staged copy was written outside its directory")
      }
    }
    test("Literal member names and directory update") {
      try write(bytes, "before")
      try write(original, "folder/@sample")
      try write(sibling, "folder/-sample")
      try run(["a", "--", "test.7z", "before"])
      let job = ArchiveUpdate(
        path: path("test.7z").path, sources: [(path("folder").path, "new folder")],
        password: "", encryptedHeaders: false, engine: engine)
      try job.commit { _ in }
      try run(["x", "-oout", "--", "test.7z"])
      try verify("out/new folder/@sample", original)
      try verify("out/new folder/-sample", sibling)
      try verify("out/before", bytes)
    }
  }
}

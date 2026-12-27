import Foundation

@main struct DialogTests {
  static func main() {
    precondition(DialogVolume.sizes("") == [])
    precondition(
      DialogVolume.sizes("20b 1 KiB 5 M 1gb 1T") == [
        20, 1024, 5_242_880, 1_073_741_824, 1_099_511_627_776,
      ])
    precondition(DialogVolume.sizes("4480M - DVD") == [4_697_620_480])
    for text in DialogVolume.presets { precondition(DialogVolume.sizes(text)?.count == 1) }
    for text in [
      "0", "-1", "1.2g", "3 0k", "12ib", "12bb", "1k2m", "123x", "1 -sdel", "9223372036854775808",
      "8388608T",
    ] {
      precondition(DialogVolume.sizes(text) == nil, text)
    }
    precondition(DialogCodec.levels("7z") == Array(0...9))
    precondition(DialogCodec.levels("xz") == Array(1...9))
    precondition(!DialogCodec.blocks("xz").contains("off"))
    precondition(DialogCodec.blocks("7z").count == 20)
    precondition(DialogCodec.precisions("zip", "Deflate").map { $0.0 } == [-1, 0, 1, 2])
    precondition(DialogCodec.precisions("tar", "POSIX").map { $0.0 } == [-1, 1, 19, 22, 0, 3])
    print(DialogVolume.switches(DialogVolume.sizes("20K 24K")!).joined(separator: " "))
  }
}

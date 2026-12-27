import Foundation

/// Keep the language identifiers used in 7-Zip, including nonstandard identifiers
/// such as sr-spl, separate from the locale used for native dates and numbers.
enum Languages {
  static var code: String { UserDefaults.standard.string(forKey: "language") ?? "en" }
  static var locale: Locale {
    let localeIDs = [
      "sr-spc": "sr-Cyrl", "sr-spl": "sr-Latn", "ku-ckb": "ckb",
      "va": "ca-ES-valencia", "zh-cn": "zh-Hans", "zh-tw": "zh-Hant",
      "mng": "mn-Mong", "mng2": "mn-Mong", "pa-in": "pa-IN",
    ]
    return Locale(identifier: localeIDs[code] ?? code)
  }

  private static let resources = Bundle.main.resourceURL
  static let options: [(String, String)] = {
    guard let url = resources?.appendingPathComponent("index.json"),
      let data = try? Data(contentsOf: url),
      let all = try? JSONDecoder().decode([[String]].self, from: data)
    else { return [("en", "English")] }
    return all.compactMap { row in
      guard row.count == 2 else { return nil }
      return (row[0], row[1])
    }
  }()

  private final class Table {
    let entries: [String: String]
    init(_ entries: [String: String]) { self.entries = entries }
  }
  private static let tables = NSCache<NSString, Table>()
  private static func table(_ id: String) -> [String: String] {
    if let prior = tables.object(forKey: id as NSString) { return prior.entries }
    guard options.contains(where: { $0.0 == id }),
      let file = resources?.appendingPathComponent(id + ".lproj/Localizable.strings"),
      let data = try? Data(contentsOf: file),
      let entries = try? PropertyListDecoder().decode([String: String].self, from: data)
    else { return [:] }
    tables.setObject(Table(entries), forKey: id as NSString)
    return entries
  }

  static func translate(_ key: String) -> String {
    let id = code
    return table(id)[key] ?? table("en")[key] ?? key
  }
}

func tr(_ key: String) -> String { Languages.translate(key) }

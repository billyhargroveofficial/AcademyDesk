import Foundation

enum AcademyResources {
    static func readText(_ filename: String) -> String {
        // Check Bundle.main paths FIRST before touching SwiftPM's Bundle.module (which fatalErrors if missing!)
        let mainCandidates: [URL?] = [
            Bundle.main.resourceURL?.appendingPathComponent("Academy").appendingPathComponent(filename),
            Bundle.main.resourceURL?.appendingPathComponent("AcademyDesk_AcademyDesk.bundle/Academy").appendingPathComponent(filename)
        ]
        for url in mainCandidates.compactMap({ $0 }) {
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                return text
            }
        }
        // Fallback to SwiftPM Bundle.module during `swift test` / `swift run`
        let modCandidates: [URL?] = [
            Bundle.module.resourceURL?.appendingPathComponent("Academy").appendingPathComponent(filename),
            Bundle.module.url(
                forResource: (filename as NSString).deletingPathExtension,
                withExtension: (filename as NSString).pathExtension,
                subdirectory: "Academy"
            )
        ]
        for url in modCandidates.compactMap({ $0 }) {
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                return text
            }
        }
        return ""
    }
}

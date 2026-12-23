import Foundation

/// The model list, fetched instead of frozen into the binary.
///
/// ⚠️ THE POINT IS THE GEMMA 4 BUG. v1.0 build 2 shipped pointing Gemma 4 at
/// `-qat-mobile` repos whose weights are packed 4-bit while their config declares
/// no quantization: MLX builds a dense model, the shapes disagree, and the user
/// gets `mismatched parameters` — after downloading 3.5 GB. It was fixed the same
/// day and could not reach anybody, because the catalogue was a Swift array and a
/// Swift array only changes through App Store review. This is what turns a
/// week-long fix into a five-minute one.
///
/// ⚠️ THE BUILT-IN ARRAY IS STILL THE SOURCE OF TRUTH. Everything here is an
/// override applied on top of it. Offline, first launch, a 500, a truncated body,
/// malformed JSON, an empty list — every one of those falls back to what shipped,
/// which is the list Apple reviewed. A model picker that can be emptied by a bad
/// deploy is worse than one that is merely out of date.
enum RemoteCatalog {

    static let url = URL(string: "https://www.templetongroup.dev/showcase/radiant/catalog.json")!

    /// One published row. Only `id`, `name` and `repo` are load-bearing; everything
    /// else has a sane default, so a future field cannot break an older app.
    struct Row: Codable, Equatable {
        let id: String
        let name: String
        var maker: String = ""
        var blurb: String = ""
        var gb: Double = 0
        let repo: String
        var stop: String? = nil
        var vision: Bool = false
        var video: Bool = false
        /// Opens its thinking in the prompt; see LocalModels.Entry.thinks.
        var thinks: Bool = false
        /// Only builds this new or newer may offer the row. Lives on rows in
        /// `gated`, never in `models`.
        var minBuild: Int? = nil
    }

    struct Document: Codable {
        let schema: Int
        var generated: String = ""
        let models: [Row]
        /// ⚠️ ROWS AN OLDER APP MUST NOT SEE. A model that needs a newer engine
        /// — Nemotron 3 Nano 4B needs the NemotronH fix first shipped in build
        /// 28 — would download 2 GB on an older build and then fail to load.
        /// Older builds do not know this key, so they skip the whole array;
        /// newer ones take each row whose minBuild they meet.
        var gated: [Row]? = nil
    }

    /// This app's build number (CFBundleVersion); 0 when it cannot be read,
    /// which offers no gated row at all.
    static var build: Int { Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0 }

    // MARK: - the pure part, which is where the mistakes live

    /// Decodes and validates. Returns nil for anything we should ignore in favour
    /// of the built-in list.
    ///
    /// ⚠️ A ROW WITH gb == 0 IS REJECTED, NOT DEFAULTED. The download progress bar
    /// divides by that number. Download progress has broken in production four
    /// times on this app — flatlining at 2%, starting at 100%, showing nothing, and
    /// calling a stopped download finished — and every one was arithmetic. A zero
    /// here would divide by zero on a phone, remotely, for everybody at once.
    static func decode(_ data: Data, build: Int = RemoteCatalog.build) -> [Row]? {
        guard let doc = try? JSONDecoder().decode(Document.self, from: data) else { return nil }
        guard doc.schema == 1 else { return nil }   // a newer schema is not ours to guess at
        var seen = Set<String>()
        var out: [Row] = []
        let unlocked = (doc.gated ?? []).filter { row in (row.minBuild ?? Int.max) <= build }
        for row in doc.models + unlocked {
            guard !row.id.isEmpty, !row.name.isEmpty, !row.repo.isEmpty else { continue }
            guard row.gb > 0, row.gb < 200 else { continue }   // 200 GB is not a phone model
            guard row.repo.contains("/"), !row.repo.hasPrefix("/") else { continue }
            guard seen.insert(row.id).inserted else { continue }
            out.append(row)
        }
        return out.isEmpty ? nil : out
    }

    /// What the picker should show.
    ///
    /// ⚠️ A MODEL YOU HAVE ALREADY DOWNLOADED NEVER DISAPPEARS. If a published
    /// catalogue drops a row — deliberately or by accident — someone with 4 GB of
    /// weights on disk would watch that model vanish from the app with no way to
    /// use or delete it. Anything on disk is kept, at the end, whatever the server
    /// says.
    ///
    /// Order follows the published list, because that is the curation; built-in
    /// survivors keep their relative order after it.
    static func merge(builtIn: [String], remote: [Row]?, onDisk: Set<String>) -> [String] {
        guard let remote, !remote.isEmpty else { return builtIn }
        let published = remote.map(\.id)
        let publishedSet = Set(published)
        let rescued = builtIn.filter { !publishedSet.contains($0) && onDisk.contains($0) }
        return published + rescued
    }
}

// In extensions, so Row and Document keep their memberwise initializers
// (addCustom builds a Row by hand).
extension RemoteCatalog.Row {
    /// ⚠️ WRITTEN OUT BY HAND BECAUSE THE SYNTHESIZED ONE IGNORES THE DEFAULTS
    /// ABOVE. Swift's generated decoder requires every non-optional key, so a
    /// row without `vision` — every text model, since the exporter writes it
    /// only when true — threw, the whole document failed, and every phone
    /// silently fell back to the built-in list. The published catalogue
    /// never reached a single phone until build 28. Only id, name and repo
    /// are required now; everything else falls back to its default.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        repo = try c.decode(String.self, forKey: .repo)
        maker = try c.decodeIfPresent(String.self, forKey: .maker) ?? ""
        blurb = try c.decodeIfPresent(String.self, forKey: .blurb) ?? ""
        gb = try c.decodeIfPresent(Double.self, forKey: .gb) ?? 0
        stop = try c.decodeIfPresent(String.self, forKey: .stop)
        vision = try c.decodeIfPresent(Bool.self, forKey: .vision) ?? false
        video = try c.decodeIfPresent(Bool.self, forKey: .video) ?? false
        thinks = try c.decodeIfPresent(Bool.self, forKey: .thinks) ?? false
        minBuild = try c.decodeIfPresent(Int.self, forKey: .minBuild)
    }
}

extension RemoteCatalog.Document {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schema = try c.decode(Int.self, forKey: .schema)
        generated = try c.decodeIfPresent(String.self, forKey: .generated) ?? ""
        models = try c.decode([RemoteCatalog.Row].self, forKey: .models)
        gated = try c.decodeIfPresent([RemoteCatalog.Row].self, forKey: .gated)
    }
}

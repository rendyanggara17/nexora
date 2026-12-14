import Foundation

/// One host-side permission override for a folder subtree.
///
/// Rules are applied on top of device capabilities. A device still needs the
/// matching `DeviceCapability`; a rule can only make access stricter.
struct ShareFolderRule: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var path: String
    var canRead: Bool
    var canUpload: Bool
    var canManage: Bool

    init(
        id: UUID = UUID(),
        path: String,
        canRead: Bool = true,
        canUpload: Bool = false,
        canManage: Bool = false
    ) {
        self.id = id
        self.path = ShareAccessPolicy.normalize(path)
        self.canRead = canRead
        self.canUpload = canUpload
        self.canManage = canManage
    }

    /// A rule with no path applies to the whole shared root.
    var displayPath: String {
        path.isEmpty ? "/" : "/" + path
    }
}

enum SharePermission: String, Sendable {
    case read
    case upload
    case manage
}

/// Ordered folder rules for the shared root.
///
/// An empty policy allows everything. Once rules exist, the most specific
/// matching path wins and unmatched paths keep full access. This keeps the
/// default behaviour unchanged and lets the host lock down only the subtrees
/// that need it.
struct ShareAccessPolicy: Codable, Equatable, Sendable {
    var rules: [ShareFolderRule]

    private enum CodingKeys: String, CodingKey {
        case rules
    }

    init(rules: [ShareFolderRule] = []) {
        self.rules = rules.map {
            ShareFolderRule(
                id: $0.id,
                path: $0.path,
                canRead: $0.canRead,
                canUpload: $0.canUpload,
                canManage: $0.canManage
            )
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decoded = try container.decode([ShareFolderRule].self, forKey: .rules)
        self.init(rules: decoded)
    }

    static let allowAll = ShareAccessPolicy()

    func allows(_ permission: SharePermission, at relativePath: String) -> Bool {
        guard let rule = matchingRule(for: relativePath) else { return true }

        switch permission {
        case .read: return rule.canRead
        case .upload: return rule.canUpload
        case .manage: return rule.canManage
        }
    }

    func matchingRule(for relativePath: String) -> ShareFolderRule? {
        let candidate = Self.normalize(relativePath)

        return rules
            .filter { rule in
                rule.path.isEmpty
                    || candidate == rule.path
                    || candidate.hasPrefix(rule.path + "/")
            }
            .max { lhs, rhs in
                let leftDepth = lhs.path.isEmpty ? 0 : lhs.path.split(separator: "/").count
                let rightDepth = rhs.path.isEmpty ? 0 : rhs.path.split(separator: "/").count
                if leftDepth != rightDepth { return leftDepth < rightDepth }
                return lhs.path.count < rhs.path.count
            }
    }

    func rule(forID id: UUID) -> ShareFolderRule? {
        rules.first { $0.id == id }
    }

    mutating func upsert(_ rule: ShareFolderRule) {
        if let index = rules.firstIndex(where: { $0.id == rule.id }) {
            rules[index] = rule
        } else {
            rules.append(rule)
        }
    }

    mutating func remove(id: UUID) {
        rules.removeAll { $0.id == id }
    }

    static func normalize(_ path: String) -> String {
        path
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "/", omittingEmptySubsequences: true)
            .filter { $0 != "." }
            .joined(separator: "/")
    }
}

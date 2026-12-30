import Foundation

/// A keresőmező tartalma. Csak az elindított keresés kerül a lekérdezésbe,
/// így lapozáskor, rendezéskor és kategóriaváltáskor a félig beírt szöveg nem számít.
public struct SearchDraft: Equatable, Sendable {
    public var text = ""
    public var field = SearchField.name
    public init() {}

    public func submit(to query: inout Query) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Üres keresésnél a keresés helye nem változtat a találatokon.
        guard !(text.isEmpty && query.text.isEmpty) else { return }
        query.text = text
        query.field = field
    }

    public mutating func clear(_ query: inout Query) {
        text = ""
        query.text = ""
    }
}

extension Category {
    /// A keresőmező üres állapotában a keresés hatóköre.
    public static func searchPrompt(for id: String) -> String {
        for g in groups {
            if g.id == id { return "Keresés itt: \(g.name)" }
            if let c = g.children?.first(where: { $0.id == id }) { return "Keresés itt: \(g.name), \(c.name)" }
        }
        return "Keresés mindenhol"
    }
}

/// Mely kategóriák látszanak, és melyekhez töltődik kép.
/// A kikapcsolt típusokat tárolja, így a később hozzáadott kategóriák alapból be vannak kapcsolva.
public struct CategorySettings: Codable, Equatable, Sendable {
    public private(set) var hidden: Set<String> = []
    public private(set) var withoutImage: Set<String> = []
    public init() {}

    static let key = "categorySettings"
    static let allTypes = Category.groups.flatMap(\.types)

    public static func load(_ d: UserDefaults = .standard) -> CategorySettings {
        d.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? .init()
    }

    public func save(_ d: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { d.set(data, forKey: Self.key) }
    }

    public func isVisible(_ type: String) -> Bool { !hidden.contains(type) }
    public func showsImage(_ type: String) -> Bool { !withoutImage.contains(type) }

    public mutating func setVisible(_ on: Bool, _ type: String) {
        if on { hidden.remove(type) } else { hidden.insert(type) }
    }

    public mutating func setImage(_ on: Bool, _ type: String) {
        if on { withoutImage.remove(type) } else { withoutImage.insert(type) }
    }

    /// A főkategóriák és alkategóriák, amelyek az oldalsávban megjelennek.
    /// A főkategória azonosítója nem változik, ha csak egy része rejtett.
    public var visibleGroups: [(group: Category, children: [Category])] {
        Category.groups.compactMap { g in
            let children = (g.children ?? []).filter { isVisible($0.id) }
            return children.isEmpty ? nil : (g, children)
        }
    }

    /// A keresésben szereplő típusok; üres, ha a választott kategóriában minden rejtett.
    public func searchTypes(for id: String) -> [String] {
        guard id == Category.all.id else { return id.components(separatedBy: ",").filter(isVisible) }
        let visible = Self.allTypes.filter(isVisible)
        return visible.count == Self.allTypes.count ? Category.all.types : visible
    }
}

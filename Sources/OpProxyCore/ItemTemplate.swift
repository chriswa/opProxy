import Foundation

/// An item JSON template for `op item create` and `op item edit`, read from stdin (`-`) or
/// `--template <file>` by the shim, in the caller's directory. It's the shape
/// `op item template get` prints, and `op item get --format json` too: `title`, `category`,
/// `vault`, `tags`, `urls`, `sections` and `fields`, the item's notes being the `notesPlain`
/// field. Other keys are ignored. Templates with fields opProxy can't write (addresses, SSH
/// keys, files) go to the real `op`.
public struct ItemTemplate: Equatable {
    public struct Field: Equatable {
        public let id: String?
        public let label: String
        /// The SDK field type; nil when the template gives none.
        public let type: String?
        public let section: SDK.Section?
        public let value: String

        /// "Database.password", for the dialog.
        public var name: String { (section.map { $0.title.isEmpty ? "" : "\($0.title)." } ?? "") + label }
    }

    public let title: String?
    /// The SDK category.
    public let category: String?
    /// The vault's ID, or else its name.
    public let vault: String?
    public let tags: [String]?
    public let websites: [SDK.Website]?
    /// nil when the template has no `fields`.
    public let fields: [Field]?
    public let notes: String?

    /// The largest template opProxy reads.
    public static let maxSize = 1 << 20

    /// SDK field types a template may write.
    static let writableTypes: Set<String> = [
        "Text", "Concealed", "Email", "Url", "Phone", "Totp", "Date", "MonthYear", "Menu",
        "CreditCardNumber", "CreditCardType",
    ]

    public static func parse(_ data: Data) -> Result<ItemTemplate, ItemWrite.Unsupported> {
        func refuse(_ reason: String) -> Result<ItemTemplate, ItemWrite.Unsupported> { .failure(.init(reason: reason)) }
        guard data.count <= maxSize else { return refuse("has a template over 1 MB") }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return refuse("has a template that isn't a JSON object")
        }
        for key in ["files", "documents", "document"] where object[key] != nil { return refuse("has a template with files") }
        func string(_ any: Any?) -> String? { any as? String }

        var category: String?
        if let named = string(object["category"]), !named.isEmpty {
            guard let sdk = OpOutput.sdkCategory(named: named) else { return refuse("has a template category opProxy doesn't know") }
            category = sdk
        }
        let vault = (object["vault"] as? [String: Any]).flatMap { string($0["id"]).flatMap { $0.isEmpty ? nil : $0 } ?? string($0["name"]) }
        var tags: [String]?
        if let raw = object["tags"] {
            guard let list = raw as? [String] else { return refuse("has template tags that aren't strings") }
            tags = list
        }
        var websites: [SDK.Website]?
        if let raw = object["urls"] {
            guard let list = raw as? [[String: Any]] else { return refuse("has template urls opProxy can't read") }
            var out: [SDK.Website] = []
            for url in list {
                guard let href = string(url["href"]), !href.isEmpty else { return refuse("has a template url with no href") }
                let site = SDK.Website(url: href, label: string(url["label"]).flatMap { $0.isEmpty ? nil : $0 } ?? "website")
                if url["primary"] as? Bool == true { out.insert(site, at: 0) } else { out.append(site) }
            }
            websites = out
        }

        var sections: [String: SDK.Section] = [:]
        if let raw = object["sections"] {
            guard let list = raw as? [[String: Any]] else { return refuse("has template sections opProxy can't read") }
            for s in list {
                guard let id = string(s["id"]), !id.isEmpty else { return refuse("has a template section with no id") }
                sections[id] = SDK.Section(id: id, title: string(s["label"]) ?? "")
            }
        }
        var fields: [Field]?
        var notes: String?
        if let raw = object["fields"] {
            guard let list = raw as? [[String: Any]] else { return refuse("has template fields opProxy can't read") }
            var out: [Field] = []
            for f in list {
                let id = string(f["id"]).flatMap { $0.isEmpty ? nil : $0 }
                let label = string(f["label"]).flatMap { $0.isEmpty ? nil : $0 } ?? id
                guard let label else { return refuse("has a template field with no label or id") }
                if f["value"] != nil, string(f["value"]) == nil { return refuse("has a template field whose value isn't a string") }
                let value = string(f["value"]) ?? ""
                if string(f["purpose"]) == "NOTES" || (id == "notesPlain" && f["section"] == nil) {
                    notes = value
                    continue
                }
                var type: String?
                if let opType = string(f["type"]), !opType.isEmpty {
                    guard let sdk = OpOutput.fieldTypes.first(where: { $0.value == opType.uppercased() })?.key,
                          writableTypes.contains(sdk) else { return refuse("has a template field of type \(opType)") }
                    type = sdk
                }
                var section: SDK.Section?
                if let s = f["section"] as? [String: Any] {
                    let sid = string(s["id"]).flatMap { $0.isEmpty ? nil : $0 }
                    let title = string(s["label"]) ?? sid.flatMap { sections[$0]?.title } ?? ""
                    guard sid != nil || !title.isEmpty else { return refuse("has a template section with no id or label") }
                    section = SDK.Section(id: sid ?? "", title: title)
                } else if f["section"] != nil {
                    return refuse("has a template field section opProxy can't read")
                }
                out.append(Field(id: id, label: label, type: type, section: section, value: value))
            }
            fields = out
        }
        let title = string(object["title"]).flatMap { $0.isEmpty ? nil : $0 }
        return .success(ItemTemplate(title: title, category: category, vault: vault, tags: tags, websites: websites,
                                     fields: fields, notes: notes))
    }

    /// Every value it writes, so a command line that carries the template can be shown without them.
    var values: [String] { (fields ?? []).map(\.value) + [notes].compactMap { $0 } }

    /// Puts the template's details on `item`: its fields replace the item's, as `op` does,
    /// keeping the ones it names by ID. `creating` leaves out fields with no value, which
    /// `op item template get` has for every built-in field.
    func apply(to item: inout SDK.Item, creating: Bool) {
        if let websites { item.websites = websites }
        if let notes { item.notes = notes }
        guard let fields else { return }
        var sections = item.sections
        func section(for s: SDK.Section) -> String {
            if let found = sections.first(where: { (!s.id.isEmpty && $0.id == s.id) || (s.id.isEmpty && $0.title.caseInsensitiveCompare(s.title) == .orderedSame) }) {
                return found.id
            }
            let made = SDK.Section(id: s.id.isEmpty ? ItemWrite.newId() : s.id, title: s.title)
            sections.append(made)
            return made.id
        }
        var out: [SDK.Field] = []
        for f in fields where !(creating && f.value.isEmpty) {
            var field: SDK.Field
            if let id = f.id, let existing = item.fields.first(where: { $0.id == id }), !out.contains(where: { $0.id == id }) {
                field = existing
                field.title = f.label
                field.value = f.value
                if let type = f.type, type != field.fieldType { field.fieldType = type; field.details = nil }
                if let s = f.section { field.sectionId = section(for: s) }
            } else if f.section == nil, let builtIn = ItemWrite.builtIn[item.category]?[f.id?.lowercased() ?? f.label.lowercased()]
                        ?? ItemWrite.builtIn[item.category]?[f.label.lowercased()],
                      !out.contains(where: { $0.id == builtIn.id }) {
                field = SDK.Field(id: builtIn.id, title: f.label, fieldType: f.type ?? builtIn.type, value: f.value)
            } else {
                let sectionId = section(for: f.section ?? ItemWrite.looseSection)
                let id = f.id.flatMap { id in out.contains { $0.id == id } || item.fields.contains { $0.id == id } ? nil : id }
                field = SDK.Field(id: id ?? ItemWrite.newId(), title: f.label, sectionId: sectionId, fieldType: f.type ?? "Text",
                                  value: f.value)
            }
            out.append(field)
        }
        item.fields = out
        item.sections = sections
    }
}

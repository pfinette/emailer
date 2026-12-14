import Contacts
import Foundation

// Names and addresses from macOS Contacts, held in memory for To-field suggestions.

struct Person: Sendable, Equatable {
    let name: String
    let email: String
    /// The whole name, then each word of name and address, folded once so `suggest` stays fast.
    let words: [String]

    init(name: String, email: String) {
        self.name = name
        self.email = email
        let fold = { (s: String) in s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        words = [fold(name)] + fold("\(name) \(email)").split(whereSeparator: { " .@_-".contains($0) }).map(String.init)
    }

    var display: String { name.isEmpty ? email : "\(name) <\(email)>" }
}

@MainActor
final class Book {
    private(set) var people: [Person] = [] { didSet { version += 1 } }
    /// Goes up on every change, so a cache of `people` knows when it is stale.
    private(set) var version = 0
    private var watching = false

    init(demo: Bool) {
        guard demo else { return }
        people = [
            Person(name: "Lena Hoffmann", email: "lena.hoffmann@esade.edu"),
            Person(name: "Lena Park", email: "lena@parkstudio.co"),
            Person(name: "Marc Schröder", email: "marc@example.com"),
            Person(name: "Ana Ruiz", email: "ana.ruiz@esade.edu"),
        ]
    }

    /// Reads Contacts. `ask` lets macOS show its permission prompt the first time.
    /// A build without a usage description in Info.plist would crash on access, so it reads nothing.
    func load(ask: Bool) {
        guard Bundle.main.object(forInfoDictionaryKey: "NSContactsUsageDescription") != nil else { return }
        let status = CNContactStore.authorizationStatus(for: .contacts)
        guard status == .authorized || (ask && status == .notDetermined) else { return }
        if !watching {
            watching = true
            NotificationCenter.default.addObserver(forName: .CNContactStoreDidChange, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { [weak self] in self?.load(ask: false) }
            }
        }
        Task {
            let read = await Task.detached { await Self.read() }.value
            if let read { people = read }
        }
    }

    private nonisolated static func read() async -> [Person]? {
        let store = CNContactStore()
        guard (try? await store.requestAccess(for: .contacts)) == true else { return nil }
        let keys = [CNContactFormatter.descriptorForRequiredKeys(for: .fullName), CNContactEmailAddressesKey as CNKeyDescriptor, CNContactOrganizationNameKey as CNKeyDescriptor]
        var out: [Person] = []
        try? store.enumerateContacts(with: CNContactFetchRequest(keysToFetch: keys)) { c, _ in
            let name = CNContactFormatter.string(from: c, style: .fullName) ?? c.organizationName
            for e in c.emailAddresses { out.append(Person(name: name, email: e.value as String)) }
        }
        return out
    }
}

/// Up to five people with a name or address word that starts with what was typed.
func suggest(_ people: [Person], _ typed: String) -> [Person] {
    let q = typed.trimmingCharacters(in: .whitespaces).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    guard !q.isEmpty else { return [] }
    return Array(people.lazy.filter { $0.words.contains { $0.hasPrefix(q) } }.prefix(5))
}

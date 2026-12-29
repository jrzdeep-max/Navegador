import Foundation
import Observation

/// Lista de proxys guardados y cuál está activo.
@MainActor @Observable
final class ProxyStore {
    private(set) var profiles: [ProxyProfile]
    private(set) var activeID: UUID?

    init() {
        let defaults = UserDefaults.standard
        profiles = defaults.data(forKey: "proxies").flatMap { try? JSONDecoder().decode([ProxyProfile].self, from: $0) } ?? []
        activeID = defaults.string(forKey: "activeProxy").flatMap(UUID.init(uuidString:))
    }

    var active: ProxyProfile? { profiles.first { $0.id == activeID } }

    var route: Route { route(for: active) }

    func route(for profile: ProxyProfile?) -> Route {
        guard let profile else { return Route() }
        return Route(proxy: profile, password: Keychain.password(for: profile.id))
    }

    func setActive(_ id: UUID?) {
        activeID = id
        UserDefaults.standard.set(id?.uuidString, forKey: "activeProxy")
    }

    func save(_ profile: ProxyProfile, password: String) {
        Keychain.setPassword(password, for: profile.id)
        if let index = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[index] = profile
        } else {
            profiles.append(profile)
        }
        persist()
    }

    func delete(_ profile: ProxyProfile) {
        guard profile.id != activeID else { return }
        Keychain.setPassword("", for: profile.id)
        profiles.removeAll { $0.id == profile.id }
        persist()
    }

    private func persist() {
        UserDefaults.standard.set(try? JSONEncoder().encode(profiles), forKey: "proxies")
    }
}

/// Which apps play on a device of their own. Pure logic, so it can be tested.
enum AppRouting {
    /// `choices`: device UID by bundle id. `apps`: app path and bundle id. Returns device by app path,
    /// only for apps whose chosen device is here. The rest follow the main output, also while their
    /// device is away, and return to it when it comes back.
    static func routes(
        choices: [String: String],
        apps: [(path: String, bundleID: String)],
        present: [(id: UInt32, uid: String)]
    ) -> [String: UInt32] {
        var routes: [String: UInt32] = [:]
        for app in apps {
            guard let uid = choices[app.bundleID], let device = present.first(where: { $0.uid == uid }) else { continue }
            routes[app.path] = device.id
        }
        return routes
    }
}

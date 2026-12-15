import Testing

struct AppRoutingTests {
    let present: [(id: UInt32, uid: String)] = [(id: 10, uid: "speakers"), (id: 20, uid: "airpods")]
    let apps: [(path: String, bundleID: String)] = [
        (path: "/Applications/Music.app", bundleID: "com.apple.Music"),
        (path: "/Applications/Discord.app", bundleID: "com.hnc.Discord"),
    ]

    @Test func appsWithoutAChoiceFollowTheMainOutput() {
        #expect(AppRouting.routes(choices: [:], apps: apps, present: present).isEmpty)
    }

    @Test func chosenDeviceIsUsedByThatAppOnly() {
        let routes = AppRouting.routes(choices: ["com.apple.Music": "speakers"], apps: apps, present: present)
        #expect(routes == ["/Applications/Music.app": 10])
    }

    @Test func appOfAGoneDeviceFollowsTheMainOutputAndComesBack() {
        let choices = ["com.hnc.Discord": "airpods"]
        #expect(AppRouting.routes(choices: choices, apps: apps, present: present.filter { $0.uid != "airpods" }).isEmpty)
        #expect(AppRouting.routes(choices: choices, apps: apps, present: present) == ["/Applications/Discord.app": 20])
    }

    @Test func choiceOfAnAppThatIsNotRunningChangesNothing() {
        #expect(AppRouting.routes(choices: ["com.example.Gone": "speakers"], apps: apps, present: present).isEmpty)
    }
}

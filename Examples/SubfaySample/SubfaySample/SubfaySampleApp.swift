import SwiftUI

@main
struct SubfaySampleApp: App {
    @StateObject private var log = FlowLog()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(log)
        }
    }
}

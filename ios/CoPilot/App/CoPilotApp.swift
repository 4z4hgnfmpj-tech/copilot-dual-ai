import SwiftUI

@main
struct CoPilotApp: App {
    @StateObject private var settingsStore = SettingsStore()
    @StateObject private var conversationStore = ConversationStore()
    @StateObject private var toolRegistry = ToolRegistry()

    var body: some Scene {
        WindowGroup {
            ChatView()
                .environmentObject(settingsStore)
                .environmentObject(conversationStore)
                .environmentObject(toolRegistry)
        }
    }
}

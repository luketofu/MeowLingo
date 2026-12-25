#if DEBUG
import SwiftUI

// Use the production views. A preview starts idle, just like the app.
// Each canvas keeps its own session while the controls are being edited.
private struct ConversationCanvas: View {
    @StateObject private var session = Session()
    @ViewState private var expanded = false

    var body: some View {
        Workspace(session: session, expanded: $expanded)
            .frame(width: 1070, height: 598)
            .background(.background)
    }
}

private struct SettingsCanvas: View {
    @StateObject private var session = Session()

    var body: some View {
        PreferencesView(session: session)
            .frame(width: 800, height: 620)
    }
}

struct MeowLingo_Previews: PreviewProvider {
    static var previews: some View {
        ConversationCanvas()
            .previewDisplayName("Conversation")
            .previewLayout(.sizeThatFits)
        SettingsCanvas()
            .previewDisplayName("Settings")
            .previewLayout(.sizeThatFits)
    }
}
#endif

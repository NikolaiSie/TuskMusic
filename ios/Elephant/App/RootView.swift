import SwiftUI

struct RootView: View {
    var body: some View {
        TabView {
            Tab("Capture", systemImage: "waveform") {
                CaptureView()
            }
            Tab("Files", systemImage: "folder") {
                FilesView()
            }
            Tab("Key", systemImage: "circle.dashed") {
                KeyMapView()
            }
        }
    }
}

#Preview {
    RootView()
}

import AppKit
import SwiftUI

@main
struct VIPERDesktopApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup("VIPER") {
            RootView()
                .environmentObject(model)
                .frame(minWidth: 1080, minHeight: 700)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1320, height: 840)
        .commands {
            CommandMenu("Robot") {
                Button("Stop") { model.stop() }
                    .keyboardShortcut(".", modifiers: .command)
                    .disabled(model.runId == nil)
                Button("Deploy to robot") { model.requestDeploy() }
                    .keyboardShortcut(.return, modifiers: [.command, .shift])
                    .disabled(!model.view.policyReady || model.view.alive)
                Divider()
                Button("New task") { model.backToTasks() }
                    .disabled(model.phase != .studio)
                Button("Disconnect robot") { model.disconnect() }
                    .disabled(model.phase == .connect)
            }
        }

        Settings {
            SettingsView().environmentObject(model)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            switch model.phase {
            case .connect: ConnectView().transition(.opacity)
            case .task: TaskView().transition(.opacity)
            case .studio: StudioView().transition(.opacity)
            }
            if model.confirmDeploy { DeployConfirm().transition(.opacity) }
            if let toast = model.toast {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Palette.onInk)
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(Capsule().fill(Palette.ink))
                        .padding(.bottom, 28)
                }
                .transition(.opacity)
                .allowsHitTesting(false)
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.confirmDeploy)
    }
}

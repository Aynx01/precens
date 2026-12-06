import SwiftUI

struct MainWindow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.betaExpired {
            BetaEndedView()
                .frame(minWidth: 820, minHeight: 560)
        } else {
            content
        }
    }

    private var content: some View {
        @Bindable var model = model
        return NavigationSplitView {
            Sidebar(selection: $model.selection)
                .navigationSplitViewColumnWidth(min: 210, ideal: 232, max: 280)
        } detail: {
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.Palette.canvas)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        let presentation = model.presenceState.presentation
                        StatusCapsule(tone: presentation.tone, text: presentation.eyebrow, pulsing: model.monitor.isCameraActive)
                    }
                }
        }
        .frame(minWidth: 820, minHeight: 560)
        .onChange(of: model.settings.value.appearance, initial: true) { _, _ in
            model.applyAppearance()
            model.applyActivationPolicy()
        }
        .sheet(isPresented: onboardingPresented) {
            OnboardingView()
                .interactiveDismissDisabled()
        }
    }

    private var onboardingPresented: Binding<Bool> {
        Binding(
            get: { !model.settings.value.hasCompletedOnboarding && !Self.isSelfTest },
            set: { presented in
                if !presented, !model.settings.value.hasCompletedOnboarding {
                    model.settings.value.hasCompletedOnboarding = true
                }
            }
        )
    }

    private static var isSelfTest: Bool {
        #if DEBUG
        DetectorSelfTest.isRequested || DebugSnapshots.isRequested
        #else
        false
        #endif
    }

    @ViewBuilder
    private var detail: some View {
        switch model.selection ?? .dashboard {
        case .dashboard:
            DashboardView()
        case .detection:
            DetectionSettingsView()
        case .rules:
            RulesView()
        case .privacyMode:
            PrivacyModeView()
        case .activity:
            ActivityView()
        }
    }
}

import SwiftUI

enum WindowTab: CaseIterable {
    case output, microphone

    var symbol: String {
        switch self {
        case .output: "headphones"
        case .microphone: "mic"
        }
    }

    var name: LocalizedStringKey {
        switch self {
        case .output: "Sound output"
        case .microphone: "Microphone"
        }
    }

    var hint: LocalizedStringKey {
        switch self {
        case .output: "Sound output and apps"
        case .microphone: "The microphone chosen here stays when headphones connect, so they keep high-quality sound in calls."
        }
    }
}

/// Two icons in one capsule. A piece of glass slides under the chosen one.
struct TabSwitch: View {
    @Binding var tab: WindowTab
    @Namespace private var glass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            ForEach(WindowTab.allCases, id: \.self) { item in
                let isChosen = item == tab
                Button {
                    withAnimation(reduceMotion ? nil : .spring(duration: 0.35, bounce: 0.25)) { tab = item }
                } label: {
                    Image(systemName: item.symbol)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isChosen ? .primary : .secondary)
                        .frame(width: 30, height: 22)
                        .background {
                            if isChosen {
                                ChosenGlass()
                                    .matchedGeometryEffect(id: "chosen", in: glass)
                            }
                        }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .help(item.hint)
                .accessibilityLabel(item.name)
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
        .padding(2)
        .background(.quaternary.opacity(0.6), in: .capsule)
    }
}

/// Liquid glass where macOS has it, frosted material before macOS 26.
private struct ChosenGlass: View {
    var body: some View {
        if #available(macOS 26, *) {
            Capsule().fill(.clear).glassEffect(.regular, in: .capsule)
        } else {
            Capsule().fill(.ultraThickMaterial)
        }
    }
}

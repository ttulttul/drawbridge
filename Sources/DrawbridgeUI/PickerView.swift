import DrawbridgeCore
import SwiftUI

package enum PickerStage {
    case finding
    case choosing([Account])
    case authorizing(Account)
    case retrieving(Account)
    case message(String, String)
}

@MainActor @Observable
package final class PickerModel {
    package let origin: Origin
    package var stage: PickerStage
    package var selected = 0
    var hovered: Int?
    package var pick: (Int) -> Void = { _ in }
    package var cancel: () -> Void = {}

    package init(origin: Origin, stage: PickerStage = .finding) {
        self.origin = origin
        self.stage = stage
    }

    package func move(_ delta: Int) {
        guard case .choosing(let rows) = stage, !rows.isEmpty else { return }
        selected = min(max(0, selected + delta), rows.count - 1)
    }

    package func confirm() {
        switch stage {
        case .choosing: pick(selected)
        case .message: cancel()
        default: break
        }
    }
}

package struct PickerView: View {
    @Environment(\.colorScheme) private var scheme
    private let model: PickerModel
    private let rowHeight: CGFloat = 60
    private var dark: Bool { scheme == .dark }
    private var ink: Color { Color(rgb: dark ? 0xF4F7FD : 0x16243A) }
    private var muted: Color { Color(rgb: dark ? 0xB2BDD1 : 0x55647B) }
    private var surface: Color { Color(rgb: dark ? 0x202630 : 0xFCFDFF) }
    private var accent: Color { Color(rgb: dark ? 0x325FB0 : 0x205AC0) }

    package init(_ model: PickerModel) { self.model = model }

    package var body: some View {
        VStack(spacing: 0) {
            destination
            switch model.stage {
            case .finding:
                progress("Looking for logins in 1Password…")
            case .choosing(let accounts):
                accountList(accounts)
                footer
            case .authorizing(let account), .retrieving(let account):
                row(account, selected: true, showVault: false)
                    .padding(.horizontal, 12).padding(.bottom, 12)
                footer
            case .message(let title, let details):
                message(title, details)
            }
        }
        .foregroundStyle(ink)
        .frame(width: 534)
        .background(surface)
        .clipShape(RoundedRectangle(cornerRadius: 21, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 21, style: .continuous)
                .strokeBorder(ink.opacity(0.13), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var destination: some View {
        HStack(alignment: .top, spacing: 14) {
            DrawbridgeMark().frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text("Sign in with Drawbridge").font(.system(size: 13, weight: .medium)).foregroundStyle(muted)
                Text(verbatim: model.origin.value)
                    .font(.system(size: 20, weight: .semibold))
                    .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: model.cancel) {
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold))
                    .foregroundStyle(muted).frame(width: 24, height: 24)
                    .background(ink.opacity(0.065), in: Circle())
            }
            .buttonStyle(.plain).help("Cancel (Esc)").accessibilityLabel("Cancel")
        }
        .padding(.horizontal, 22).padding(.vertical, 21)
    }

    @ViewBuilder private func accountList(_ accounts: [Account]) -> some View {
        let showVault = Set(accounts.map(\.vault)).count > 1
        let list = VStack(spacing: 0) {
            ForEach(accounts.indices, id: \.self) { index in
                Button {
                    model.pick(index)
                } label: {
                    row(accounts[index], selected: index == model.selected, showVault: showVault)
                        .background {
                            if model.hovered == index {
                                RoundedRectangle(cornerRadius: 12).fill(ink.opacity(0.06))
                            }
                        }
                }
                .buttonStyle(.plain)
                .onHover { inside in model.hovered = inside ? index : nil }
                .accessibilityAddTraits(index == model.selected ? .isSelected : [])
                .id(index)
            }
        }
        Group {
            if accounts.count > 5 {
                ScrollViewReader { proxy in
                    ScrollView { list }
                        .frame(height: 5 * rowHeight)
                        .onChange(of: model.selected, initial: true) { _, index in
                            proxy.scrollTo(index)
                        }
                }
            } else {
                list
            }
        }
        .padding(.horizontal, 12).padding(.bottom, 12)
    }

    private func row(_ account: Account, selected: Bool, showVault: Bool) -> some View {
        HStack(spacing: 13) {
            Image(systemName: "person.crop.circle").font(.system(size: 24, weight: .light))
                .foregroundStyle(selected ? Color.white : muted).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: display(account.title)).font(.system(size: 15, weight: .semibold))
                Text(verbatim: display(account.subtitle.isEmpty ? account.vault : account.subtitle))
                    .font(.system(size: 13))
                    .foregroundStyle(selected ? Color.white.opacity(0.92) : muted)
            }
            .truncationMode(.middle)
            Spacer(minLength: 4)
            if showVault && !account.subtitle.isEmpty {
                Text(verbatim: display(account.vault)).font(.system(size: 12))
                    .foregroundStyle(selected ? Color.white.opacity(0.9) : muted)
                    .frame(maxWidth: 120, alignment: .trailing)
            }
            Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold))
                .opacity(selected ? 1 : 0).accessibilityHidden(true)
        }
        .lineLimit(1).foregroundStyle(selected ? .white : ink)
        .padding(.horizontal, 15).frame(height: rowHeight)
        .background(selected ? accent : .clear, in: RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
    }

    // A vault entry must never push other rows or the trusted destination out of view.
    private func display(_ value: String) -> String {
        String(
            value.prefix(256).unicodeScalars.filter {
                !$0.properties.isBidiControl && !$0.properties.isWhitespace || $0 == " "
            })
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if case .retrieving = model.stage {
                ProgressView().controlSize(.small)
                Text("Getting login from 1Password…")
            } else {
                Image(systemName: "touchid").font(.system(size: 19, weight: .medium))
                    .foregroundStyle(Color(rgb: dark ? 0xFF8A9A : 0xBE3450))
                Text("Confirm with Touch ID")
            }
            Spacer()
            if case .choosing = model.stage {
                key("arrow.up")
                key("arrow.down").padding(.leading, -5)
                Text("Select").padding(.trailing, 6)
                key("return")
                Text("Continue")
            }
        }
        .font(.system(size: 12, weight: .medium)).foregroundStyle(muted)
        .padding(.horizontal, 23).frame(height: 48)
        .background(ink.opacity(0.035))
        .overlay(alignment: .top) { Divider() }
    }

    private func key(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 10, weight: .semibold))
            .frame(width: 19, height: 18).background(surface, in: RoundedRectangle(cornerRadius: 4))
            .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(muted.opacity(0.3)) }
    }

    private func progress(_ text: String) -> some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(text).foregroundStyle(muted)
            Spacer()
        }
        .padding(.horizontal, 24).padding(.bottom, 24)
    }

    private func message(_ title: String, _ details: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider().padding(.bottom, 9)
            Text(title).font(.system(size: 15, weight: .semibold))
            Text(details).font(.system(size: 13)).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: model.cancel) {
                Text("Close").font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 17).padding(.vertical, 5)
                    .background(accent, in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(.top, 8)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 23).padding(.bottom, 18)
    }
}

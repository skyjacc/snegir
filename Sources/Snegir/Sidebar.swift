// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import SwiftUI

struct SettingsSidebar: View {
    @ThemePalette private var palette
    @ObservedObject private var router = Router.shared
    @ObservedObject private var store = Store.shared
    @ObservedObject private var updates = Updates.shared
    @ObservedObject private var access = Access.shared
    @ViewState private var over: Page?
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceTransparency) private var solid

    private var searching: Bool { !router.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            searchBar.padding(.horizontal, 3).padding(.bottom, 16)
            if !searching {
                group([.home, .access])
                caption(tr("Модули"))
                group([.pad, .notch, .windows, .clipboard])
                caption(tr("Система"))
                group([.appearance, .health, .updates])
            } else {
                let results = Page.matching(router.query)
                if results.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").font(.system(size: 22))
                        Text(tr("Раздел не найден")).font(.system(size: 13, weight: .medium))
                        Button(tr("Сбросить поиск")) { router.query = ""; focused = true }.controlSize(.small)
                    }.frame(maxWidth: .infinity).foregroundStyle(.secondary).padding(.vertical, 28)
                } else {
                    group(results)
                }
            }
            Spacer(minLength: 14)
            Divider().padding(.horizontal, 5).padding(.bottom, 13)
            Button { navigate(to: .updates) } label: {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tr("Снегирь")).font(.system(size: 13, weight: .semibold))
                        Text(ReleaseVersion.current?.description ?? tr("локальная сборка"))
                            .font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "info.circle").foregroundStyle(.secondary)
                }.padding(.horizontal, 11).contentShape(Rectangle())
            }.buttonStyle(.plain).help(tr("Обновления"))
        }
        .padding(.horizontal, 12).padding(.top, 49).padding(.bottom, 17)
        .frame(width: 216)
        .background(Look.sidebar.opacity(solid || !store.s.glass ? 1 : 0.65))
        .onChange(of: router.focusRequest) { focused = true }
        .onChange(of: router.page) { focused = false }
    }

    private func navigate(to page: Page) {
        focused = false
        router.page = page
    }

    private var searchBar: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(tr("Найти настройку"), text: $router.query)
                .textFieldStyle(.plain).focused($focused).font(.system(size: 13))
                .onSubmit {
                    if let first = Page.matching(router.query).first, searching { navigate(to: first) }
                }
                .onExitCommand { router.query = ""; focused = false }
            if !router.query.isEmpty {
                Button { router.query = ""; focused = true } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }.buttonStyle(.plain).accessibilityLabel(tr("Сбросить поиск"))
            } else if !focused {
                Text("⌘F").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 10).frame(height: 34)
        .background(RoundedRectangle(cornerRadius: 11).fill(.primary.opacity(0.058)))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(focused ? palette[.navigation].mark : .primary.opacity(0.065), lineWidth: focused ? 1.5 : 1).allowsHitTesting(false))
    }

    private func caption(_ title: String) -> some View {
        Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            .padding(.leading, 11).padding(.top, 17).padding(.bottom, 6)
    }

    private func group(_ pages: [Page]) -> some View {
        VStack(spacing: 3) {
            ForEach(pages) { page in
                let selected = !searching && router.page == page
                Button { navigate(to: page) } label: {
                    HStack(spacing: 9) {
                        Image(systemName: page.icon).frame(width: 21).font(.system(size: 15, weight: .medium))
                            .foregroundStyle(palette[.navigation].mark)
                        Text(page.title).font(.system(size: 14, weight: selected ? .semibold : .regular))
                            .lineLimit(1).minimumScaleFactor(0.85).layoutPriority(1)
                        Spacer(minLength: 0)
                        if page == .updates, updates.offer != nil {
                            Circle().fill(palette[.navigation].mark).frame(width: 7, height: 7).accessibilityLabel(tr("Есть обновление"))
                        }
                        if page == .access, !access.accessibility || access.listenerUnavailable {
                            Circle().fill(.orange).frame(width: 7, height: 7).accessibilityLabel(tr("Нужно разрешение"))
                        }
                        if searching, page == pages.first {
                            Image(systemName: "return").font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 10).frame(height: 37)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(selected ? palette[.navigation].mark.opacity(0.15) : .primary.opacity(over == page ? 0.07 : 0)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { if $0 { over = page } else if over == page { over = nil } }
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}

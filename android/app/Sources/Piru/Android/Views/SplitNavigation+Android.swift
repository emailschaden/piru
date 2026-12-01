// Piru/Navigation/SplitNavigationView.swift for Android. SkipFuseUI provides no
// NavigationSplitView, so a window with room for both (a tablet, an unfolded foldable) lays the
// list and the opened record side by side in two stacks. Whether there is room, and where the
// boundary goes, is upstream's SplitPaneGeometry on the tab's own size, so the split appears at
// the widths it does on iOS and a half-open foldable divides at its hinge
// (WindowPosture+Android.swift). The path rules are upstream's SplitPath.
//
// One structure at every width: the list's stack stays where it is when the window folds or
// unfolds and only its path changes, so the list keeps its place. Narrow, it holds the whole
// path and a record opens on top of it, as on a phone.

import SwiftUI

struct AndroidSplitNavigation<Root: View>: View {
    @Environment(\.appNavigator) private var navigator
    let tab: TabID
    let root: Root
    /// The tab's frame in window coordinates, which the fold is placed against.
    @State private var frame: CGRect = .zero
    @ScaledMetric(relativeTo: .body) private var minimumPaneWidth = SplitPaneGeometry.minimumPaneWidth

    private var split: SplitPath {
        SplitPath(navigator.path(for: tab))
    }

    var body: some View {
        let split = split
        let division = foldDivision(in: frame)
        let canSplit = SplitPaneGeometry(
            size: frame.size, hasSelection: true, division: division, minimumPaneWidth: minimumPaneWidth,
        ).showsBoth
        let geometry = SplitPaneGeometry(
            size: frame.size, hasSelection: split.record != nil, division: division, minimumPaneWidth: minimumPaneWidth,
        )

        let listPath: Binding<[PushRoute]> = canSplit
            ? Binding(get: { split.list }, set: { navigator.setList($0, in: tab) })
            : navigator.pathBinding(for: tab)

        HStack(spacing: 0) {
            NavigationStack(path: listPath) {
                root
                    .withAppDestinations()
            }
            .environment(\.opensRecordsBesideList, canSplit)
            .environment(\.selectedRecord, geometry.showsBoth ? split.record : nil)
            .frame(
                minWidth: geometry.showsBoth ? geometry.listWidth : nil,
                maxWidth: geometry.showsBoth ? geometry.listWidth : .infinity,
            )

            if geometry.showsBoth, let record = split.record {
                Divider()
                NavigationStack(path: Binding(
                    get: { Array(split.detail.dropFirst()) },
                    set: { navigator.setPath(self.split.detailChanged(to: $0), in: tab) },
                )) {
                    PushRouteView(route: record)
                        .id(record)
                        .withAppDestinations()
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Close record", systemImage: "xmark") {
                                    navigator.closeRecord(in: tab)
                                }
                            }
                        }
                }
                // A hinge with width of its own hides what is under it; the record starts past it.
                .padding(.leading, max(0, (division?.width ?? 0) - 1))
                .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .global)
        } action: { frame = $0 }
        .confirmationDialog(
            "Discard your changes?",
            isPresented: Binding(
                get: { navigator.pendingRecordChange?.tab == tab },
                set: { if !$0 { navigator.resolvePendingRecordChange(discard: false) } },
            ),
            titleVisibility: .visible,
        ) {
            Button("Discard Changes", role: .destructive) {
                navigator.resolvePendingRecordChange(discard: true)
            }
            Button("Keep Editing", role: .cancel) {
                navigator.resolvePendingRecordChange(discard: false)
            }
        } message: {
            Text("The entry you are editing has changes that are not saved.")
        }
    }

    /// The window's fold in the tab's own coordinates, when it crosses the tab.
    private func foldDivision(in frame: CGRect) -> CGRect? {
        guard let fold = WindowPosture.shared.fold, fold.minX > frame.minX, fold.maxX < frame.maxX else { return nil }
        return fold.offsetBy(dx: -frame.minX, dy: -frame.minY)
    }
}

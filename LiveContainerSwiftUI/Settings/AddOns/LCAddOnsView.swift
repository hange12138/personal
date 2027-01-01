//
//  LCAddOnsView.swift
//  LiveContainerSwiftUI
//
//  Settings > Add-Ons, below Multitasking: the add-on management page
//  official LiveContainer keeps in its settings, in Ncontainer's
//  settings dress, in official's own order -- the master switch,
//  the built-in add-ons, then the external ones. The one built-in
//  add-on is App Sources itself, under its own switch: off, its
//  icon leaves the Home Screen and the dock at once and the
//  feature itself stops -- no source refresh, no update check,
//  no source download, no source-update notification, and its
//  switch in Settings > Notifications goes with it -- as
//  official's source manager, a separate add-on, is simply not
//  loaded while off; on again, the icon returns where it stood
//  and the feature resumes (HomeScreenModel and the source
//  store follow the same key). The master switch over them all
//  does the same to App Sources at once: off, the whole
//  feature stops exactly as its own switch off stops it, and
//  its own switch is left as it stood for the master's return.
//  Each source's own switch is not
//  here: managing sources
//  belongs to the Sources page, whose + opens Manage Sources, as
//  it always has. The external add-ons are the ones already
//  synced underneath (LCAddOn): a dylib or framework in
//  Tweaks/UIAddOns, loaded into Ncontainer itself at launch and
//  registering through LCUITweakHelper, a `.disabled` suffix
//  turning one off, each with its switch and swipe/context-menu
//  delete, under the master switch LCBootstrap reads at launch.
//  An add-on with something to show -- its own settings page, a
//  whole page it registered (`registerAddOnPageWithID`), or
//  both -- opens its detail page from its name: its settings
//  page alone full-screen, as official presents it, or, where
//  it registered a whole page but no settings page, the
//  host's own rows for its pages. Importing takes a dylib, a framework or a zip
//  holding them: every candidate is validated where it
//  stands, then it moves into UIAddOns over any add-on of
//  the same name (the old one kept aside until the new one
//  stands, and put back where anything fails). Nothing is
//  patched and nothing is force-signed on import, as
//  official LiveContainer has no add-on import at all; the
//  one automatic-signing addition signs only what this
//  import just landed, unless its switch is off.
//

import SwiftUI
import UniformTypeIdentifiers

struct LCAddOnsView: View {
    /// The stand-in copy that stands behind an add-on detail
    /// in the presented stack (see LCAddOnDetailPresenter):
    /// same content, no interaction, scrolled where the real
    /// page stood, so the system's push and pop run against
    /// a page indistinguishable from the real one.
    var isReplica = false
    var replicaScrollOffset: CGPoint = .zero

    init(isReplica: Bool = false, replicaScrollOffset: CGPoint = .zero,
         preloadedAddOns: [LCAddOn] = [],
         preloadedPageOwnerIDs: Set<String> = []) {
        self.isReplica = isReplica
        self.replicaScrollOffset = replicaScrollOffset
        // The replica stands preloaded with the real page's
        // snapshot: first frame identical, no empty-list
        // frame for the push to reveal (the down-shift).
        _addOns = State(initialValue: preloadedAddOns)
        _pageOwnerIDs = State(initialValue: preloadedPageOwnerIDs)
    }

    @Environment(\.scenePhase) private var scenePhase

    /// The master switch, the same key and default LCBootstrap and
    /// the Settings.bundle switch read: off, no external add-on
    /// loads at the next launch and the built-in App Sources
    /// feature stops at once, whatever each one's own switch
    /// says. The rows below stay usable while it is off, so the
    /// set can be put in order before it is turned back on.
    @AppStorage(NCSourceStore.masterSettingKey) private var enabled = true

    /// The built-in App Sources add-on's switch, the same key the
    /// Home Screen and the source feature itself follow: off, the
    /// Sources icon is gone from the desktop and the dock in the
    /// same breath and nothing source-shaped runs, with no
    /// restart either way.
    @AppStorage(NCSourceStore.builtInSettingKey) private var sourcesEnabled = true
    // Sources belong to the primary container, as the Settings
    // root's source row is gated the same way: a secondary
    // container has no Sources icon, and no built-in section here
    // either.
    @ObservedObject private var dataModel = DataManager.shared.model

    @State private var addOns: [LCAddOn] = []
    /// Which add-ons registered a whole page, by identifier, so a
    /// row knows whether its name opens the detail page even
    /// where the add-on registered no settings page of its own.
    @State private var pageOwnerIDs: Set<String> = []
    @State private var errorMessage: String?
    @State private var choosingAddOn = false
    @State private var isImporting = false
    @State private var isSigning = false
    @State private var addOnPendingDeletion: LCAddOn?
    /// Finds this page's own scroll view and presenting
    /// controller, so a row tap can hand the presenter the
    /// real scroll position to stand the replica at.
    @State private var anchor = LCAddOnsAnchor()

    var body: some View {
        List {
            Section {
                Toggle("nc.addOns.enable".loc, isOn: $enabled)
            } footer: {
                Text("nc.addOns.restart".loc)
            }

            if dataModel.multiLCStatus != 2 {
                Section {
                    HStack(spacing: 12) {
                        HomeSourcesArtwork(size: 29, cornerRadius: 7)
                        Text("nc.sources.title".loc)
                        Spacer()
                        Toggle("", isOn: $sourcesEnabled)
                            .labelsHidden()
                            .accessibilityLabel("nc.sources.title".loc)
                    }
                } header: {
                    Text("nc.addOns.builtIn".loc)
                } footer: {
                    Text("nc.addOns.builtInFooter".loc)
                }
            }

            Section {
                if addOns.isEmpty {
                    Text("nc.addOns.empty".loc)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(addOns, id: \.fileURL) { addOn in
                        addOnRow(addOn)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    addOnPendingDeletion = addOn
                                } label: {
                                    Label("lc.common.delete".loc, systemImage: "trash")
                                }
                                // The brand tint can otherwise paint the
                                // destructive action blue; force the
                                // native delete red, as Manage Sources
                                // does.
                                .tint(.red)
                            }
                            .contextMenu {
                                Button(role: .destructive) {
                                    addOnPendingDeletion = addOn
                                } label: {
                                    Label("lc.common.delete".loc, systemImage: "trash")
                                }
                            }
                    }
                }
            } header: {
                Text("nc.addOns.external".loc + " (\(addOns.count))")
            } footer: {
                Text("nc.addOns.importFooter".loc)
            }
        }
        .navigationTitle("nc.addOns.title".loc)
        .navigationBarTitleDisplayMode(.inline)
        .background {
            LCAddOnsAnchorView(anchor: anchor,
                               replicaScrollOffset: isReplica ? replicaScrollOffset : nil)
                .frame(width: 0, height: 0)
        }
        .toolbar {
            // The module page's own sign button, same function:
            // force-sign everything in UIAddOns, only where a
            // certificate stands, progress in its place. Zero
            // standing cost; signing runs on the tap alone.
            ToolbarItem(placement: .topBarTrailing) {
                if isSigning {
                    ProgressView()
                } else if LCSharedUtils.certificatePassword() != nil {
                    Button {
                        Task { await signAddOns() }
                    } label: {
                        Label("sign".loc, systemImage: "signature")
                            .foregroundStyle(.primary)
                    }
                    .tint(.primary)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                if isImporting {
                    ProgressView()
                } else {
                    Button {
                        choosingAddOn = true
                    } label: {
                        // The normal toolbar color, not the brand
                        // tint the root view hands every button.
                        Label("nc.addOns.import".loc, systemImage: "plus")
                            .foregroundStyle(.primary)
                    }
                    .tint(.primary)
                }
            }
        }
        .betterFileImporter(isPresented: $choosingAddOn, types: [.dylib, .lcFramework, .zip], multiple: true, callback: { fileUrls in
            Task { await importAddOns(fileUrls) }
        }, onDismiss: {
            choosingAddOn = false
        })
        .onChange(of: enabled) {
            // The master switch over every AddOn page at once.
            LCAddOnPages.postEnabledStateDidChange()
        }
        .onAppear { if !isReplica { reload() } }
        .onChange(of: scenePhase) { _, phase in
            // An add-on dropped into UIAddOns from Files while this
            // page stood open shows on the return, as official's
            // page reloads.
            if phase == .active && !isReplica { reload() }
        }
        .alert("lc.common.error".loc, isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("lc.common.ok".loc, role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .confirmationDialog(
            "nc.addOns.deleteTitle %@".localizeWithFormat(addOnPendingDeletion?.title ?? ""),
            isPresented: Binding(
                get: { addOnPendingDeletion != nil },
                set: { if !$0 { addOnPendingDeletion = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("lc.common.delete".loc, role: .destructive) {
                if let addOnPendingDeletion {
                    delete(addOnPendingDeletion)
                }
                addOnPendingDeletion = nil
            }
            Button("lc.common.cancel".loc, role: .cancel) {
                addOnPendingDeletion = nil
            }
        } message: {
            Text("nc.addOns.deleteMessage".loc)
        }
    }

    private func reload() {
        do {
            addOns = try LCAddOn.externalAddOns()
        } catch {
            errorMessage = error.localizedDescription
        }
        pageOwnerIDs = Set(LCUITweakHelper.addOnPages().map(\.ownerIdentifier))
        anchor.snapshotAddOns = addOns
        anchor.snapshotPageOwnerIDs = pageOwnerIDs
    }

    /// One add-on: its name, a chevron into its detail page where it
    /// has one to show -- a settings page of its own, a whole
    /// page registered under its name, or both -- and its switch.
    /// The link is hidden behind the name, as a tweak folder's
    /// row hides its own, so flipping the switch never pushes
    /// the page; an add-on with neither is a plain switch row.
    private func addOnRow(_ addOn: LCAddOn) -> some View {
        let hasDetail = pageOwnerIDs.contains(addOn.identifier)
            || LCUITweakHelper.settingsPage(forAddOn: addOn.identifier) != nil
        return HStack(spacing: 8) {
            Group {
                if hasDetail {
                    // Not pushed on the settings stack: every
                    // push form reconciled straight back to
                    // Settings' root on device, the detail's
                    // live add-on controller collapsing the
                    // typed path. The presenter stands a
                    // replica of this page in its own stack
                    // and pushes the detail there, so entry,
                    // back button and edge swipe are the
                    // system's own, as official's push is.
                    Button {
                        if !isReplica {
                            LCAddOnDetailPresenter.present(
                                identifier: addOn.identifier,
                                from: anchor)
                        }
                    } label: {
                        HStack {
                            Text(addOn.title)
                            Spacer()
                            Image(systemName: "chevron.forward")
                                .font(.footnote.weight(.semibold))
                                .foregroundColor(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else {
                    Text(addOn.title)
                    Spacer()
                }
            }
            .opacity(addOn.isEnabled ? 1 : 0.4)
            Toggle("", isOn: Binding(
                get: { addOn.isEnabled },
                set: { value in
                    do {
                        try addOn.setEnabled(value)
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                    reload()
                    // Its whole page's icon, card and kept
                    // screen answer in the same breath, as
                    // Sources' do at its switch.
                    LCAddOnPages.postEnabledStateDidChange()
                }
            ))
            .labelsHidden()
        }
    }

    /// Imports each picked file (see the file header), one
    /// failing file neither stopping the rest nor hiding: the
    /// first error is the one shown. The list reloads whatever
    /// landed, signed or not.
    @MainActor
    private func importAddOns(_ urls: [URL]) async {
        guard !urls.isEmpty, !isImporting else { return }
        isImporting = true
        defer {
            isImporting = false
            reload()
            LCAddOnPages.postEnabledStateDidChange()
        }
        var firstError: String?
        var imported: [URL] = []
        for url in urls {
            // Unpacking, validating and installing run off the
            // main thread; only the answer comes back here.
            let result = await Task.detached(priority: .userInitiated) { () -> ([URL], String?) in
                do {
                    return (try await LCAddOnImporter.importPicked(url), nil)
                } catch {
                    return ([], error.localizedDescription)
                }
            }.value
            imported.append(contentsOf: result.0)
            if firstError == nil {
                firstError = result.1
            }
        }
        // The one automatic-signing addition answers here
        // and at a module import only, signing only the
        // add-ons this import just landed in UIAddOns, since
        // nothing above patches or signs them. Nothing
        // already installed is scanned again. With the switch
        // off the add-on stands unsigned until the sign button
        // in Tweaks > UIAddOns, as a hand-dropped one would.
        if !imported.isEmpty {
            do {
                try await LCUtils.autoSignAfterImportIfEnabled(imported: imported)
            } catch {
                if firstError == nil {
                    firstError = error.localizedDescription
                }
            }
        }
        if let firstError {
            errorMessage = firstError
        }
    }

    /// Force-signs UIAddOns whole, the module page's sign
    /// button over its folder: same call, same force, the
    /// progress standing in the button's place.
    @MainActor
    private func signAddOns() async {
        guard !isSigning else { return }
        isSigning = true
        defer { isSigning = false }
        do {
            try await LCUtils.signTweaks(tweakFolderUrl: LCAddOn.folderURL,
                                         force: true) { _ in }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func delete(_ addOn: LCAddOn) {
        do {
            try addOn.delete()
        } catch {
            errorMessage = error.localizedDescription
        }
        reload()
        LCAddOnPages.postEnabledStateDidChange()
    }
}

/// The anchor a row tap reads: this page's scroll view (for
/// its offset) and a view in its hierarchy (for the
/// controller to present from).
final class LCAddOnsAnchor {
    weak var view: UIView?
    weak var scrollView: UIScrollView?
    var snapshotAddOns: [LCAddOn] = []
    var snapshotPageOwnerIDs: Set<String> = []

    var scrollOffset: CGPoint { scrollView?.contentOffset ?? .zero }

    var presenter: UIViewController? {
        var responder: UIResponder? = view
        while let current = responder {
            if let controller = current as? UIViewController {
                var top = controller
                while let presented = top.presentedViewController {
                    top = presented
                }
                return top
            }
            responder = current.next
        }
        return nil
    }
}

/// Zero-size probe in the page's background: walks up to the
/// list's scroll view and records it on the anchor. On the
/// replica it also stands that scroll view at the real
/// page's offset once it has laid out, so the page behind
/// the push and the pop is the page the user left.
private struct LCAddOnsAnchorView: UIViewRepresentable {
    let anchor: LCAddOnsAnchor
    let replicaScrollOffset: CGPoint?

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.anchor = anchor
        view.replicaScrollOffset = replicaScrollOffset
        return view
    }

    func updateUIView(_ uiView: ProbeView, context: Context) {
        uiView.anchor = anchor
        uiView.replicaScrollOffset = replicaScrollOffset
    }

    final class ProbeView: UIView {
        weak var anchor: LCAddOnsAnchor?
        var replicaScrollOffset: CGPoint?
        private var stoodReplica = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            anchor?.view = self
            findScrollView()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            if anchor?.scrollView == nil { findScrollView() }
            standReplicaIfNeeded()
        }

        private func findScrollView() {
            // Nearest ancestor whose subtree holds a scroll
            // view: the list itself where the probe stands
            // inside it, else the page container holding both
            // probe and list. Pre-order finds the list before
            // any scroll view nested in its rows.
            var ancestor = superview
            while let current = ancestor {
                if let scroll = current as? UIScrollView {
                    anchor?.scrollView = scroll
                    return
                }
                if let scroll = Self.firstScrollView(in: current) {
                    anchor?.scrollView = scroll
                    return
                }
                ancestor = current.superview
            }
        }

        private static func firstScrollView(in view: UIView) -> UIScrollView? {
            for subview in view.subviews {
                if let scroll = subview as? UIScrollView,
                   scroll.bounds.height > 100 {
                    return scroll
                }
                if let found = firstScrollView(in: subview) {
                    return found
                }
            }
            return nil
        }

        private func standReplicaIfNeeded() {
            // Only a real (nonzero) offset needs standing, and
            // only once layout has given the scroll view its
            // final bounds/content -- standing earlier is the
            // replica jumping under the push.
            guard !stoodReplica, let offset = replicaScrollOffset,
                  offset != .zero,
                  let scroll = anchor?.scrollView,
                  scroll.bounds.height > 0,
                  scroll.contentSize.height > scroll.bounds.height else { return }
            stoodReplica = true
            let maxY = max(0, scroll.contentSize.height - scroll.bounds.height
                           + scroll.adjustedContentInset.bottom)
            scroll.setContentOffset(
                CGPoint(x: offset.x, y: min(offset.y, maxY)), animated: false)
        }
    }
}

/// Presents an add-on's detail with the system's own push:
/// a navigation controller holding a replica of the Add-Ons
/// page, presented without animation over the real page it
/// copies, then the detail pushed animated at once -- entry
/// from the right, back button and left-edge swipe back all
/// the system's, as official's push has them. The detail
/// cannot stand on the settings stack itself: its live
/// add-on controller collapses the typed path back to
/// Settings' root on device, whichever link form pushes it.
/// Here the add-on can hide bars and nest its own stack
/// freely; the worst it collapses to is the replica. When
/// the pop lands back on the replica, the whole stack is
/// dismissed without animation, revealing the real page
/// standing exactly where the replica stood.
@MainActor
enum LCAddOnDetailPresenter {
    private static var session: Session?

    static func present(identifier: String, from anchor: LCAddOnsAnchor) {
        guard session == nil, let presenter = anchor.presenter else {
            LCNavLog("[LCTime] addOnDetail present refused session=%@ presenter=%@ id=%@",
                     session == nil ? "none" : "standing",
                     anchor.presenter == nil ? "nil" : "yes", identifier)
            return
        }
        LCNavLog("[LCTime] addOnDetail present begin id=%@ presenter=%@ anchorOffset=%.1f,%.1f snapshot=%d owners=%d",
                 identifier, String(describing: type(of: presenter)),
                 anchor.scrollOffset.x, anchor.scrollOffset.y,
                 anchor.snapshotAddOns.count, anchor.snapshotPageOwnerIDs.count)
        // The replica wears the real page's dress whole: the
        // settings stack hands the real page its UIKit page
        // margins and the named inset-grouped list style
        // (SettingsPageView), and a replica built bare took
        // SwiftUI's wider default top margin instead -- the
        // page standing a step lower than the one it copies,
        // seen at every entry and return.
        let replica = UIHostingController(
            rootView: LCAddOnsView(isReplica: true,
                                   replicaScrollOffset: anchor.scrollOffset,
                                   preloadedAddOns: anchor.snapshotAddOns,
                                   preloadedPageOwnerIDs: anchor.snapshotPageOwnerIDs)
                .settingsPageMargins()
                .listStyle(.insetGrouped)
                .formStyle(.grouped))
        replica.title = "nc.addOns.title".loc
        // The replica is scenery for the transition: the real
        // page under it takes every touch once revealed.
        replica.view.isUserInteractionEnabled = false
        let detail = UIHostingController(
            rootView: LCAddOnDetailView(identifier: identifier))
        // An empty root under the replica, so the replica
        // itself stands in push form with a real back
        // button (titled as Settings, as the real page's
        // is) instead of root form with none.
        let pad = UIViewController()
        pad.title = "lc.tabView.settings".loc
        pad.view.backgroundColor = .systemBackground
        let navigation = UINavigationController()
        navigation.setViewControllers([pad, replica], animated: false)
        navigation.modalPresentationStyle = .fullScreen
        let session = Session(navigation: navigation, replica: replica,
                              detail: detail)
        navigation.delegate = session
        self.session = session
        // No presentation animation of its own: the replica
        // lands over its identical original unseen, and the
        // push that follows in the same breath is the one
        // animation the user sees.
        presenter.present(navigation, animated: false) {
            LCNavLog("[LCTime] addOnDetail present done, push detail id=%@ stack=%d",
                     identifier, navigation.viewControllers.count)
            session.logGeometry("replicaAtPresent", of: replica)
            navigation.pushViewController(detail, animated: true)
        }
    }

    /// The add-on's inner navigation controllers, handed over
    /// by LCAddOnSettingsPage as it builds them, so the host
    /// stack's pop and theirs can take turns by level.
    static func attachInner(_ inners: [UINavigationController]) {
        session?.attachInner(inners)
    }

    private final class Session: NSObject, UINavigationControllerDelegate,
                                 UIGestureRecognizerDelegate {
        weak var navigation: UINavigationController?
        weak var replica: UIViewController?
        weak var detail: UIViewController?
        private var pushedDetail = false
        /// The host pop's original delegate, chained: the guard
        /// answers first, everything else forwards.
        private weak var hostPopDelegate: UIGestureRecognizerDelegate?
        private var inners: [WeakInner] = []
        private var lastAttachReading = ""

        private final class WeakInner {
            weak var navigation: UINavigationController?
            weak var delegate: UINavigationControllerDelegate?
            init(_ navigation: UINavigationController) {
                self.navigation = navigation
                self.delegate = navigation.delegate
            }
        }

        init(navigation: UINavigationController, replica: UIViewController,
             detail: UIViewController) {
            self.navigation = navigation
            self.replica = replica
            self.detail = detail
            super.init()
            if let pop = navigation.interactivePopGestureRecognizer {
                hostPopDelegate = pop.delegate
                pop.delegate = self
                pop.isEnabled = true
            }
            LCNavLog("[LCTime] addOnDetail session hostPop=%@ chainedDelegate=%@",
                     navigation.interactivePopGestureRecognizer == nil ? "nil" : "yes",
                     hostPopDelegate.map { String(describing: type(of: $0)) } ?? "nil")
        }

        /// One geometry line for a page of this stack: where it
        /// stands, what safe area it was handed, and where its
        /// list is scrolled -- the three readings a shifted
        /// replica separates on.
        func logGeometry(_ label: String, of controller: UIViewController?) {
            guard let controller else { return }
            let view = controller.view
            let scroll = Self.firstScrollView(in: view)
            LCNavLog("[LCTime] addOnDetail %@ frame=%.1f,%.1f %.1fx%.1f safeArea=%.1f,%.1f,%.1f,%.1f navBarHidden=%@ navBar=%.1f,%.1f %.1fx%.1f scrollOffset=%@ adjustedInsetTop=%@ content=%.1fx%.1f",
                     label,
                     view.frame.origin.x, view.frame.origin.y,
                     view.frame.width, view.frame.height,
                     view.safeAreaInsets.top, view.safeAreaInsets.left,
                     view.safeAreaInsets.bottom, view.safeAreaInsets.right,
                     navigation?.isNavigationBarHidden == true ? "yes" : "no",
                     navigation?.navigationBar.frame.origin.x ?? -1,
                     navigation?.navigationBar.frame.origin.y ?? -1,
                     navigation?.navigationBar.frame.width ?? -1,
                     navigation?.navigationBar.frame.height ?? -1,
                     scroll.map { String(format: "%.1f,%.1f",
                                         $0.contentOffset.x, $0.contentOffset.y) } ?? "none",
                     scroll.map { String(format: "%.1f", $0.adjustedContentInset.top) } ?? "none",
                     scroll?.contentSize.width ?? -1,
                     scroll?.contentSize.height ?? -1)
        }

        private static func firstScrollView(in view: UIView) -> UIScrollView? {
            for subview in view.subviews {
                if let scroll = subview as? UIScrollView,
                   scroll.bounds.height > 100 {
                    return scroll
                }
                if let found = firstScrollView(in: subview) {
                    return found
                }
            }
            return nil
        }

        private var innerDepths: String {
            inners.map { String($0.navigation?.viewControllers.count ?? -1) }
                .joined(separator: ",")
        }

        /// Whether every inner stack stands at its root, so the
        /// swipe belongs to the host stack (back to Add-Ons).
        private var innerAtRoot: Bool {
            inners.allSatisfy { ($0.navigation?.viewControllers.count ?? 1) <= 1 }
        }

        func attachInner(_ controllers: [UINavigationController]) {
            for controller in controllers
            where !inners.contains(where: { $0.navigation === controller }) {
                inners.append(WeakInner(controller))
                controller.delegate = self
            }
            inners.removeAll { $0.navigation == nil }
            syncPopEnabled()
            // Attach is re-asked on every SwiftUI update of the
            // detail; only a changed stack earns a line.
            let reading = "\(inners.count):\(innerDepths)"
            if reading != lastAttachReading {
                lastAttachReading = reading
                LCNavLog("[LCTime] addOnDetail attachInner inners=%d depths=%@ hostPopEnabled=%@",
                         inners.count, innerDepths,
                         navigation?.interactivePopGestureRecognizer?.isEnabled == true ? "yes" : "no")
            }
        }

        /// Every pop recognizer stays enabled, and the level
        /// guard in each `gestureRecognizerShouldBegin` decides
        /// whose swipe it is at the moment the finger moves.
        /// Toggling `isEnabled` by level cached that decision
        /// at attach/willShow time: a stack whose depth settled
        /// afterwards (the add-on standing its own stack up
        /// after the first build, a level changed without this
        /// delegate hearing) left the host pop switched off at
        /// the add-on's root -- no swipe back, the button
        /// alone answering. A refused recognizer fails alone;
        /// the other stack's pop still begins, which is how
        /// nested navigation controllers arbitrate unassisted.
        private func syncPopEnabled() {
            navigation?.interactivePopGestureRecognizer?.isEnabled = true
            for inner in inners {
                inner.navigation?.interactivePopGestureRecognizer?.isEnabled = true
            }
        }

        // MARK: Host pop guard

        func gestureRecognizerShouldBegin(
            _ gestureRecognizer: UIGestureRecognizer) -> Bool {
            // The host swipe answers only from the detail, at
            // the add-on's root, with no transition already
            // running. The chained system delegate is asked and
            // logged but no longer vetoes: its answer also
            // weighs the scene's activation, which the holds
            // standing over other scenes can leave reading
            // deactivated here -- the swipe refused whole while
            // the back button, no gesture at all, still pops.
            let chained = hostPopDelegate?.gestureRecognizerShouldBegin?(gestureRecognizer)
            let topIsDetail = navigation?.topViewController === detail
            let transitioning = navigation?.transitionCoordinator != nil
            let answer = innerAtRoot && topIsDetail && !transitioning
            LCNavLog("[LCTime] addOnDetail hostPop shouldBegin=%@ innerAtRoot=%@ depths=%@ topIsDetail=%@ transitioning=%@ chained=%@ hostPopEnabled=%@",
                     answer ? "yes" : "no",
                     innerAtRoot ? "yes" : "no", innerDepths,
                     topIsDetail ? "yes" : "no",
                     transitioning ? "yes" : "no",
                     chained.map { $0 ? "yes" : "no" } ?? "none",
                     gestureRecognizer.isEnabled ? "yes" : "no")
            return answer
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldReceive touch: UITouch) -> Bool {
            hostPopDelegate?.gestureRecognizer?(gestureRecognizer, shouldReceive: touch) ?? true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            hostPopDelegate?.gestureRecognizer?(
                gestureRecognizer, shouldRecognizeSimultaneouslyWith: other) ?? false
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
            hostPopDelegate?.gestureRecognizer?(
                gestureRecognizer, shouldRequireFailureOf: other) ?? false
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            hostPopDelegate?.gestureRecognizer?(
                gestureRecognizer, shouldBeRequiredToFailBy: other) ?? false
        }

        func navigationController(
            _ navigationController: UINavigationController,
            willShow viewController: UIViewController, animated: Bool) {
            if let inner = inners.first(where: { $0.navigation === navigationController }) {
                // The inner stack moved a level: hand the left
                // edge to whichever pop now owns it, and let the
                // add-on's own delegate hear of it as before.
                syncPopEnabled()
                inner.delegate?.navigationController?(
                    navigationController, willShow: viewController, animated: animated)
                return
            }
            if viewController === replica {
                // Whatever the add-on did to the bar while its
                // page stood, the replica shows it as the real
                // page does.
                navigationController.setNavigationBarHidden(false, animated: animated)
                if pushedDetail {
                    LCNavLog("[LCTime] addOnDetail return willShow replica via=%@ animated=%@ depths=%@",
                             navigationController.transitionCoordinator?.isInteractive == true
                                 ? "gesture" : "button",
                             animated ? "yes" : "no", innerDepths)
                }
            } else if viewController === detail {
                LCNavLog("[LCTime] addOnDetail push willShow detail animated=%@ stack=%d",
                         animated ? "yes" : "no",
                         navigationController.viewControllers.count)
            }
        }

        func navigationController(
            _ navigationController: UINavigationController,
            didShow viewController: UIViewController, animated: Bool) {
            if let inner = inners.first(where: { $0.navigation === navigationController }) {
                syncPopEnabled()
                inner.delegate?.navigationController?(
                    navigationController, didShow: viewController, animated: animated)
                return
            }
            if viewController !== replica {
                pushedDetail = true
                LCNavLog("[LCTime] addOnDetail push didShow detail stack=%d depths=%@ hostPopEnabled=%@",
                         navigationController.viewControllers.count, innerDepths,
                         navigationController.interactivePopGestureRecognizer?.isEnabled == true
                             ? "yes" : "no")
                logGeometry("detailAtDidShow", of: detail)
                return
            }
            guard pushedDetail else { return }
            // The pop has landed on the replica: dismiss
            // without animation onto the identical real page.
            pushedDetail = false
            LCNavLog("[LCTime] addOnDetail return didShow replica, dismiss stack=%d",
                     navigationController.viewControllers.count)
            logGeometry("replicaAtReturn", of: replica)
            navigationController.dismiss(animated: false) {
                LCNavLog("[LCTime] addOnDetail dismiss done")
                LCAddOnDetailPresenter.session = nil
            }
        }
    }
}

/// One add-on's detail page, behind its row: where it
/// registered a settings page, that page stands full-screen
/// alone, as official presents it -- nothing of the host's
/// above it pushing it down. Where it registered a whole
/// page but no settings page, the host's rows for its pages
/// stand instead; where it has neither -- a restored path to
/// an add-on since deleted -- the list itself stands, as it
/// did before.
struct LCAddOnDetailView: View {
    let identifier: String

    private let pages: [LCUIAddOnPage]
    private let builder: LCUISettingsPageBuilder?
    /// Whether the owning add-on is on, answered once as the
    /// page opens: every page here has the same owner, and
    /// asking per row per render re-scanned the UIAddOns folder
    /// (its whole listing, with a stat per file) for each row.
    /// The switches that change the answer stand on the page
    /// behind this one, so it cannot move while this shows.
    private let ownerEnabled: Bool

    init(identifier: String) {
        self.identifier = identifier
        let pages = LCUITweakHelper.addOnPages()
            .filter { $0.ownerIdentifier == identifier }
        self.pages = pages
        self.builder = LCUITweakHelper.settingsPage(forAddOn: identifier)
        self.ownerEnabled = pages.first.map(LCAddOnPages.isOwnerEnabled) ?? false
    }

    /// The add-on's name, as its row has it: the identifier
    /// without the host's prefix.
    private var title: String {
        for prefix in ["external.", "builtin."] where identifier.hasPrefix(prefix) {
            return String(identifier.dropFirst(prefix.count))
        }
        return identifier
    }

    var body: some View {
        Group {
            if let builder {
                LCAddOnSettingsPage(builder: builder)
                    .ignoresSafeArea(.container)
            } else if !pages.isEmpty {
                VStack(spacing: 0) {
                    hostSection
                    Spacer(minLength: 0)
                }
                .background(Color(.systemGroupedBackground).ignoresSafeArea())
            } else {
                LCAddOnsView()
                    .settingsPageMargins()
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    /// The host's own card over the add-on's settings page: one
    /// row per whole page it registered, in registration order.
    private var hostSection: some View {
        VStack(spacing: 0) {
            ForEach(pages, id: \.pageID) { page in
                if page.pageID != pages.first?.pageID {
                    Divider()
                        .padding(.leading, 57)
                }
                pageIconRow(page)
            }
        }
        .background(Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 16)
    }

    /// One registered whole page: its icon and title as the
    /// desktop has them. No switch stands here: hiding the
    /// icon alone would leave the page with no door, which is
    /// what the add-on's own switch on the page behind this
    /// one already says whole.
    private func pageIconRow(_ page: LCUIAddOnPage) -> some View {
        HStack(spacing: 12) {
            Group {
                HomeAddOnArtwork(pageID: page.pageID, size: 29, cornerRadius: 7)
                Text(page.title)
            }
            .opacity(ownerEnabled ? 1 : 0.4)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

/// An add-on's own settings page, built by the add-on when opened,
/// as official's management page presents it.
///
/// Wherever the add-on's controller holds a navigation
/// controller -- itself, or nested in its subtree, as a
/// SwiftUI hosting controller wrapping its own stack does --
/// the host takes over that stack's interactive pop: below
/// the add-on's root the swipe pops one inner level with the
/// system's own gesture, the layered swipe official's host
/// cannot offer; at the root the inner pop stands down
/// (refused at swipe time) so the host stack's pop owns the
/// swipe back to Add-Ons. The takeover is unconditional but
/// chained: the add-on's own gesture delegate still hears
/// every question after the host's level guard. The presenter
/// is handed the inner stacks so its host pop guard and the
/// recognizers' enabled state follow the inner level.
struct LCAddOnSettingsPage: UIViewControllerRepresentable {
    let builder: LCUISettingsPageBuilder

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIViewController(context: Context) -> UIViewController {
        let controller = builder()
        let inners = Self.navigationControllers(in: controller)
        LCNavLog("addOnSettings builder controller=%@ innerNavs=%d",
                 String(describing: type(of: controller)), inners.count)
        context.coordinator.takeOver(inners)
        LCAddOnDetailPresenter.attachInner(inners)
        return controller
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
        // An inner stack can arrive after the first build (a
        // hosting controller standing its stack up in update);
        // taking over is idempotent, so re-scan whole.
        let inners = Self.navigationControllers(in: uiViewController)
        context.coordinator.takeOver(inners)
        LCAddOnDetailPresenter.attachInner(inners)
    }

    /// Every navigation controller in the subtree, the
    /// controller itself included, parents before children.
    private static func navigationControllers(
        in controller: UIViewController) -> [UINavigationController] {
        var found: [UINavigationController] = []
        if let navigation = controller as? UINavigationController {
            found.append(navigation)
        }
        for child in controller.children {
            found.append(contentsOf: navigationControllers(in: child))
        }
        return found
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        private var taken: [Taken] = []

        private final class Taken {
            weak var navigation: UINavigationController?
            weak var delegate: UIGestureRecognizerDelegate?
            init(_ navigation: UINavigationController) {
                self.navigation = navigation
                self.delegate = navigation.interactivePopGestureRecognizer?.delegate
            }
        }

        func takeOver(_ inners: [UINavigationController]) {
            for navigation in inners {
                guard let pop = navigation.interactivePopGestureRecognizer else { continue }
                if pop.delegate !== self {
                    taken.append(Taken(navigation))
                    pop.delegate = self
                    LCNavLog("[LCTime] addOnDetail innerPop takenOver depth=%d",
                             navigation.viewControllers.count)
                }
                // Always enabled, as the host pop is: the
                // root refusal below is asked at swipe time,
                // where a cached enabled state only goes stale.
                pop.isEnabled = true
            }
            taken.removeAll { $0.navigation == nil }
        }

        private func taken(for gestureRecognizer: UIGestureRecognizer) -> Taken? {
            taken.first {
                $0.navigation?.interactivePopGestureRecognizer === gestureRecognizer
            }
        }

        /// Root page: refuse, so the host stack's pop owns the
        /// swipe back to Add-Ons. Any deeper page: the add-on's
        /// own pop, one level, system-driven -- and the
        /// add-on's delegate still answers for itself.
        func gestureRecognizerShouldBegin(
            _ gestureRecognizer: UIGestureRecognizer) -> Bool {
            let depth = taken(for: gestureRecognizer)?.navigation?.viewControllers.count ?? -1
            guard let taken = taken(for: gestureRecognizer), depth > 1 else {
                LCNavLog("[LCTime] addOnDetail innerPop shouldBegin=no depth=%d (host owns the swipe)",
                         depth)
                return false
            }
            let answer = taken.delegate?.gestureRecognizerShouldBegin?(gestureRecognizer) ?? true
            LCNavLog("[LCTime] addOnDetail innerPop shouldBegin=%@ depth=%d",
                     answer ? "yes" : "no", depth)
            return answer
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldReceive touch: UITouch) -> Bool {
            taken(for: gestureRecognizer)?.delegate?.gestureRecognizer?(
                gestureRecognizer, shouldReceive: touch) ?? true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            taken(for: gestureRecognizer)?.delegate?.gestureRecognizer?(
                gestureRecognizer, shouldRecognizeSimultaneouslyWith: other) ?? false
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
            taken(for: gestureRecognizer)?.delegate?.gestureRecognizer?(
                gestureRecognizer, shouldRequireFailureOf: other) ?? false
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            taken(for: gestureRecognizer)?.delegate?.gestureRecognizer?(
                gestureRecognizer, shouldBeRequiredToFailBy: other) ?? false
        }
    }
}

/// Importing a picked add-on, whole and off the main thread: a
/// dylib or framework as picked, or every add-on a zip holds.
/// Nothing under UIAddOns is touched until every candidate has
/// been validated where it stands -- the staging folder a zip
/// unpacks into, or the copy the picker handed over -- so a
/// refused package leaves the installed set exactly as it
/// was, and a failure while installing puts the replaced
/// add-ons back. No rpath patch, no force sign: official
/// LiveContainer does neither to an add-on.
private enum LCAddOnImporter {
    /// One add-on ready to install: its name in UIAddOns and
    /// where it stands now.
    private struct Candidate {
        let name: String
        let sourceURL: URL
    }

    /// Returns where each imported add-on landed in UIAddOns,
    /// for the automatic-signing addition to sign exactly
    /// those and nothing already installed.
    static func importPicked(_ url: URL) async throws -> [URL] {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory
            .appendingPathComponent("LCAddOnImport-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }

        let candidateURLs: [URL]
        if url.pathExtension.lowercased() == "zip" {
            let extracted = staging.appendingPathComponent("Extracted", isDirectory: true)
            try fm.createDirectory(at: extracted, withIntermediateDirectories: true)
            // The same libarchive unpacking an IPA takes, path
            // traversal refused there, under a ceiling an
            // add-on package has no business passing.
            let result = extractWithLimits(url.path, extracted.path, Progress(),
                                           200 * 1024 * 1024, 10_000)
            guard result == 0 else {
                throw (result == 2 ? "nc.addOns.zipTooLarge"
                                   : "nc.addOns.zipExtractFailed").loc
            }
            candidateURLs = try discoverCandidates(in: extracted)
        } else {
            candidateURLs = [url]
        }

        // One name twice refuses the whole package: which of
        // the two would stand in UIAddOns is not a guess to
        // make. Names are compared as the filesystem holds
        // them, case aside.
        var seen: Set<String> = []
        for candidateURL in candidateURLs {
            let name = candidateURL.lastPathComponent
            guard seen.insert(name.lowercased()).inserted else {
                throw "nc.addOns.zipDuplicate %@".localizeWithFormat(name)
            }
        }

        let candidates = try candidateURLs.map(validate)
        return try install(candidates, staging: staging)
    }

    // MARK: What a zip holds

    /// The add-ons at the top of an unpacked zip: dylib files
    /// and framework folders, all of them, and nothing else
    /// besides the packaging noise every zip carries. Where
    /// the top holds no add-on and one plain folder, that
    /// folder is peeled once -- the shape a zipped folder
    /// takes -- and the same rule stands inside it. Anything
    /// else is refused by name rather than guessed at: loose
    /// files, a framework's contents scattered bare, an app.
    private static func discoverCandidates(in folder: URL, peeling: Bool = true) throws -> [URL] {
        let entries = try visibleEntries(in: folder)
        if let app = entries.first(where: { $0.lastPathComponent.hasSuffix(".app") }) {
            throw "nc.addOns.zipAppUnsupported %@".localizeWithFormat(app.lastPathComponent)
        }
        let candidates = entries.filter(isCandidateShape)
        let others = entries.filter { !isCandidateShape($0) }
        if !candidates.isEmpty {
            guard others.isEmpty else {
                throw "nc.addOns.zipUnexpected %@".localizeWithFormat(
                    others.map(\.lastPathComponent).sorted().joined(separator: ", "))
            }
            return candidates.sorted { $0.lastPathComponent < $1.lastPathComponent }
        }
        if peeling, entries.count == 1, let only = entries.first, isDirectory(only) {
            return try discoverCandidates(in: only, peeling: false)
        }
        guard !entries.isEmpty else {
            throw "nc.addOns.zipNoAddOn".loc
        }
        throw "nc.addOns.zipUnexpected %@".localizeWithFormat(
            entries.map(\.lastPathComponent).sorted().joined(separator: ", "))
    }

    /// A folder's entries without the noise macOS zips carry:
    /// `__MACOSX`, `.DS_Store` and the `._` AppleDouble files.
    private static func visibleEntries(in folder: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.fileResourceTypeKey], options: []
        ).filter { entry in
            let name = entry.lastPathComponent
            return name != "__MACOSX" && name != ".DS_Store" && !name.hasPrefix("._")
        }
    }

    private static func isCandidateShape(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        return (name.hasSuffix(".dylib") && isRegularFile(url))
            || (name.hasSuffix(".framework") && isDirectory(url))
    }

    private static func fileResourceType(_ url: URL) -> URLFileResourceType? {
        try? url.resourceValues(forKeys: [.fileResourceTypeKey]).fileResourceType
    }

    private static func isRegularFile(_ url: URL) -> Bool {
        fileResourceType(url) == .regular
    }

    private static func isDirectory(_ url: URL) -> Bool {
        fileResourceType(url) == .directory
    }

    // MARK: Validating

    /// One candidate checked whole, before UIAddOns is touched:
    /// a dylib that is a regular Mach-O file, or a framework
    /// whose Info.plist parses, names its executable by one
    /// plain file name, and holds that executable as a regular
    /// Mach-O file. A symbolic link is none of these, wherever
    /// it points.
    private static func validate(_ url: URL) throws -> Candidate {
        let name = url.lastPathComponent
        if name.hasSuffix(".dylib") {
            guard name != ".dylib", isRegularFile(url) else {
                throw "nc.addOns.invalidMachO %@".localizeWithFormat(name)
            }
            try checkMachO(url, name: name)
            return Candidate(name: name, sourceURL: url)
        }
        guard name.hasSuffix(".framework") else {
            throw "nc.addOns.importUnsupported".loc
        }
        let infoURL = url.appendingPathComponent("Info.plist")
        let info = (try? Data(contentsOf: infoURL)).flatMap {
            try? PropertyListSerialization.propertyList(from: $0, format: nil)
        } as? [String: Any]
        guard name != ".framework", isDirectory(url), isRegularFile(infoURL),
              let executable = info?["CFBundleExecutable"] as? String,
              isSingleFileName(executable) else {
            throw "nc.addOns.invalidFramework %@".localizeWithFormat(name)
        }
        let executableURL = url.appendingPathComponent(executable)
        guard isRegularFile(executableURL) else {
            throw "nc.addOns.invalidFramework %@".localizeWithFormat(name)
        }
        try checkMachO(executableURL, name: name)
        return Candidate(name: name, sourceURL: url)
    }

    /// Whether a name is one plain file name, as a framework's
    /// executable must be: no path, no `.` or `..`, nothing
    /// empty or NUL-bearing to lead the patch outside the
    /// framework.
    private static func isSingleFileName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".."
            && !name.contains("/") && !name.contains("\0")
    }

    /// Whether a file opens as a Mach-O this host can load:
    /// a thin 64-bit image or a fat one, by the magic
    /// LCParseMachO reads. Anything else -- a text file named
    /// .dylib, a 32-bit image, a fat64 -- is refused here
    /// rather than failing obscurely at the next launch.
    private static func checkMachO(_ url: URL, name: String) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let magicData = try handle.read(upToCount: 4) ?? Data()
        let magic = magicData.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        // The magics as they stand in the file: a thin 64-bit
        // image little-endian (cf fa ed fe), a fat header
        // big-endian (ca fe ba be).
        guard magicData.count == 4, magic == 0xCFFA_EDFE || magic == 0xCAFE_BABE else {
            throw "nc.addOns.invalidMachO %@".localizeWithFormat(name)
        }
    }

    // MARK: Installing

    /// Moves every candidate into UIAddOns, over any add-on of
    /// the same name -- enabled or `.disabled`, so the list
    /// never holds both spellings of one name. What stood
    /// there is kept in staging until every candidate stands;
    /// where anything fails, the new files come back out and
    /// the old ones return, so a failed update is not a lost
    /// add-on. Signing is not done here. Returns the
    /// destinations that landed.
    private static func install(_ candidates: [Candidate], staging: URL) throws -> [URL] {
        let fm = FileManager.default
        let root = LCAddOn.folderURL
        try fm.createDirectory(at: LCPath.tweakPath, withIntermediateDirectories: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let backupFolder = staging.appendingPathComponent("Backup", isDirectory: true)
        try fm.createDirectory(at: backupFolder, withIntermediateDirectories: true)

        var installed: [(destination: URL, saved: [(from: URL, to: URL)])] = []
        do {
            for candidate in candidates {
                var saved: [(from: URL, to: URL)] = []
                for existingName in [candidate.name,
                                     candidate.name + LCTweakItem.disabledSuffix] {
                    let existing = root.appendingPathComponent(existingName)
                    if exists(existing) {
                        let savedURL = backupFolder.appendingPathComponent(existingName)
                        try fm.moveItem(at: existing, to: savedURL)
                        saved.append((from: existing, to: savedURL))
                    }
                }
                let destination = root.appendingPathComponent(candidate.name)
                installed.append((destination: destination, saved: saved))
                try fm.moveItem(at: candidate.sourceURL, to: destination)
            }
        } catch {
            for (destination, saved) in installed.reversed() {
                try? fm.removeItem(at: destination)
                for (from, to) in saved {
                    try? fm.moveItem(at: to, to: from)
                }
            }
            throw error
        }
        return installed.map(\.destination)
    }

    /// Whether anything stands at a path, a symbolic link
    /// included even where its target is gone.
    private static func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
            || (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil
    }
}

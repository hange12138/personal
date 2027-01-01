//
//  HomeScreenModel+Folders.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// Folders, as on iOS: one opens over the Home Screen out of its icon, shows
/// its icons in pages of nine and its name above them, which edit mode lets
/// the person change, and goes back into its icon when the person taps
/// beside it or presses Home. Dragging makes and fills folders; that lives
/// with the rest of dragging, in the Editing extension.
extension HomeScreenModel {
    /// Opens a folder from its icon, in edit mode too, on its first page. One
    /// opened again while it's still going back into its icon comes out again
    /// from there.
    func openFolder(_ id: String) {
        guard !isSearching, displayedLayout.folders[id] != nil else {
            return
        }
        // Folder timing, for the icon flash on open: when the
        // open began, how many of the first page's icon
        // pictures already stand drawn, and (in the content
        // view) when the view appeared, when every picture
        // stood ready and when it closed. A flash with all
        // pictures ready at the begin is the hand-over, not
        // the drawing.
        let ready = folderPageIconsReady(id)
        LCNavLog("[LCTime] folder openBegin id=%@ items=%d reopen=%@ iconsReady=%d/%d",
                 id, displayedLayout.folders[id]?.items.count ?? 0,
                 openFolderID == id && !isFolderShown ? "yes" : "no",
                 ready.ready, ready.total)
        isFolderLetOut = false
        // No picture of the desktop is taken: the folder blurs it
        // live where it stands (HomeFolderBackdrop), and the
        // opening folder's own tile hides itself while it is open,
        // so no tile or name stands in the blurred desktop behind.
        if openFolderID == id && !isFolderShown {
            withAnimation(HomeDesign.folderZoom) {
                isFolderShown = true
            } completion: { [weak self] in
                self?.folderDidSettle()
            }
            return
        }
        folderPage = 0
        isFolderSettled = false
        openFolderID = id
        // In the zoom's own transaction, as closing and reopening
        // already were: this flip is what hides the status bar, and
        // said plainly it took the bar whole in the tap's frame while
        // the folder was still growing out of its icon. The zoom
        // itself is the view's (`HomeFolderContent.zoomOut`, keyed
        // on its own state), and the tile's hiding carries its own
        // no-animation, so nothing else moves differently for it.
        withAnimation(HomeDesign.folderZoom) {
            isFolderShown = true
        }
    }

    /// Notes that the open folder has finished zooming out of its icon.
    /// Said once per opening: a reappearance reporting it again must
    /// not still a panel already standing. In edit mode the panel's
    /// icons take over from the zoom's level ones, so their wobble
    /// grows from that level instead of arriving at whatever
    /// full-strength tilt the clock holds; the desktop's icons share
    /// the ramp and stand under the folder's blur while it grows.
    func folderDidSettle() {
        guard isFolderShown, !isFolderSettled else {
            return
        }
        isFolderSettled = true
        if let openFolderID {
            let ready = folderPageIconsReady(openFolderID)
            LCNavLog("[LCTime] folder settled id=%@ iconsReady=%d/%d",
                     openFolderID, ready.ready, ready.total)
        }
        if isEditing {
            jiggleRampStart = Date().timeIntervalSinceReferenceDate
        }
    }

    /// Sends the open folder back into its icon. Its name, if being typed,
    /// is kept, or the folder's default name when it was cleared.
    func closeFolder() {
        guard let id = openFolderID, isFolderShown else {
            return
        }
        LCNavLog("[LCTime] folder closeBegin id=%@", id)
        finishRenaming(id)
        isFolderSettled = false
        withAnimation(HomeDesign.folderZoom) {
            isFolderShown = false
        } completion: { [weak self] in
            // A drag that left the folder keeps its view until the drop.
            guard let self, !isFolderShown, drag?.origin.folder != id else {
                return
            }
            openFolderID = nil
            LCNavLog("[LCTime] folder closeDone id=%@", id)
        }
    }

    /// Renames a folder as its name is typed.
    func renameFolder(_ id: String, to name: String) {
        guard layout.folders[id] != nil, layout.folders[id]?.name != name else {
            return
        }
        layout.folders[id]?.name = name
        HomeLayoutStorage.save(layout)
    }

    /// Ends typing a folder's name, giving it the default name if it was left
    /// empty, as iOS does.
    func finishRenaming(_ id: String) {
        isEditingFolderName = false
        let name = layout.folders[id]?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if name.isEmpty, layout.folders[id] != nil {
            renameFolder(id, to: HomeFolder.defaultName)
        }
    }

    /// Opens a folder in edit mode with its name ready to type, as Rename in
    /// the folder icon's long-press menu does, once the menu has closed.
    func renameFolderFromMenu(_ id: String) {
        Task { [weak self] in
            try? await Task.sleep(for: HomeDesign.menuCloseDuration)
            guard let self else {
                return
            }
            beginEditing()
            openFolder(id)
            isEditingFolderName = true
        }
    }

    /// How many of a folder's first page's app icons already
    /// stand drawn (either version), of how many apps the
    /// page holds: the folder timing log's ready count. A
    /// picture not yet drawn shows the placeholder and
    /// crossfades in when drawn (`HomeAppIconImage`), so a
    /// short count at the open is a flash candidate of its
    /// own, apart from the settle hand-over.
    func folderPageIconsReady(_ id: String) -> (ready: Int, total: Int) {
        let items = displayedLayout.folders[id]?.items.prefix(HomeFolder.iconsPerPage) ?? []
        var ready = 0
        var total = 0
        for item in items {
            guard case .app(let key) = item, let app = apps[key] else {
                continue
            }
            total += 1
            if app.homeScreenIcon(isDark: false) != nil {
                ready += 1
            }
        }
        return (ready, total)
    }

    /// Where the open folder's panel and icons go on this screen.
    var folderMetrics: HomeFolderMetrics? {
        metrics.map(HomeFolderMetrics.init)
    }

    /// The center of the icon at a position in the open folder, on screen.
    /// Positions on the folder's other pages sit beside the page showing.
    func folderIconCenter(at index: Int, metrics: HomeMetrics) -> CGPoint {
        let folderMetrics = HomeFolderMetrics(metrics)
        let page = index / HomeFolder.iconsPerPage - (folderPage ?? 0)
        let center = folderMetrics.iconCenter(at: index % HomeFolder.iconsPerPage)
        return CGPoint(x: center.x + Double(page) * folderMetrics.panel.width, y: center.y)
    }
}

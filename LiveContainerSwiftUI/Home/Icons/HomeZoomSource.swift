//
//  HomeZoomSource.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit

/// Marks an icon as the place its screen zooms out of on iOS 18 and later,
/// such as Settings out of the Settings icon. Earlier versions open those
/// screens as sheets, and icons outside the Home Screen's pages and dock have
/// no namespace, so those stay as they are.
struct HomeZoomSource: ViewModifier {
    /// The icon's item ID, which the screen's zoom names as its source.
    let id: String
    /// The namespace the zoom is matched in, or nil when nothing zooms out of
    /// this icon.
    let namespace: Namespace.ID?
    /// The icon's corner radius, which the transition's snapshot clips to, so
    /// the icon doesn't come back square-cornered as it opens. 0 for none.
    var cornerRadius: Double = 0

    func body(content: Content) -> some View {
        // The probe stands behind the icon at its exact
        // frame so the guest cover's UIKit zoom can locate
        // the real icon view on the glass
        // (`LCZoomCoverState.realIconView`); built-in
        // screens keep the SwiftUI matched source below.
        let probed = content.background { IconProbe(id: id) }
        if #available(iOS 18.0, *), let namespace {
            probed.matchedTransitionSource(id: id, in: namespace) { source in
                source.clipShape(.rect(cornerRadius: cornerRadius, style: .continuous))
            }
        } else {
            probed
        }
    }
}

/// A transparent view at the icon's exact frame,
/// registered by item id while it stands in a window.
private struct IconProbe: UIViewRepresentable {
    let id: String
    func makeUIView(context: Context) -> ProbeView { ProbeView(id: id) }
    func updateUIView(_ view: ProbeView, context: Context) { view.id = id }
    final class ProbeView: UIView {
        var id: String {
            didSet { register() }
        }
        init(id: String) {
            self.id = id
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            backgroundColor = .clear
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            register()
        }
        private func register() {
            if window != nil {
                LCZoomCoverState.shared.registerIconProbe(self, id: id)
            } else {
                LCZoomCoverState.shared.unregisterIconProbe(self, id: id)
            }
        }
    }
}

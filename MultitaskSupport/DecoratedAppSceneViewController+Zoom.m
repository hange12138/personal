#import "DecoratedAppSceneViewController+Internal.h"
#import <sys/stat.h>

/// The one timed backstop a zoom presentation keeps: seconds
/// after any real entrance, a presentation still standing
/// means a report went missing whole (the cover's own
/// signals -- appearance and coordinator completion -- are
/// the finish's ordinary doors; no shorter insurance timer
/// stands in front of this one).
static const NSTimeInterval LCZoomPresentationWatchdogDelay = 3.0;

static const void *LCPictureWipeBlockedKey = &LCPictureWipeBlockedKey;
static const void *LCGuestHasStoodKey = &LCGuestHasStoodKey;
static const void *LCGuestMinimizedSignalKey =
    &LCGuestMinimizedSignalKey;

@implementation DecoratedAppSceneViewController (Zoom)

#pragma mark - System zoom open / close (full screen)
//
// One state machine for a full-screen window, the Settings/app-source way: the
// system's zoom presentation is up exactly while the window is full screen and
// on stage, and every way out of that state — green dot, small window, a split
// half, picture in picture, red dot, the app exiting, another app opening —
// takes it down through lc_dismissZoomAnimated:goesHome:completion: first, so
// no snapshot, sensor strip or driver outlives the state that needed it. Small
// and split windows never have one and keep their own paths untouched.
//
// The edge swipes are sensor strips inside this window's container, above the
// guest scene. A gesture on the host window cannot work here: the system routes
// a scene touch straight to the guest process (the drag strip, the tap-outside
// scrim and the guest's windowTouched notification all exist for that reason),
// so a window-level driver over an app never sees a finger. Settings is all host
// views, which is the only reason the same driver works there untouched.

- (BOOL)isZoomPresented {
    return self.zoomSnapshotVC != nil;
}

/// The one settled report every open path ends through (see
/// `lc_onOpenSettled` in the public header): fired once, cleared
/// behind the call where it is still the handler that ran (a
/// handler that stood a successor up inside its own call keeps
/// it), and logged with its reason so a device log names the
/// path that settled a grown card's handoff -- or failed it.
/// Nothing where nobody waits: an ordinary icon open reports to
/// no one and costs a nil check.
- (void)lc_reportOpenSettled:(BOOL)standing reason:(NSString *)reason {
    void (^handler)(BOOL, NSString *) = self.lc_onOpenSettled;
    // Terminal for this open, whoever waits or not: the
    // card-gate flags are consumed here, before the
    // handler runs, so no stale flag stands into the
    // next open and a successor the handler stands up
    // keeps its own.
    self.lc_nextZoomOpenUnanimated = NO;
    self.lc_nextZoomOpenFromCard = NO;
    self.lc_currentZoomFromCard = NO;
    self.lc_openSettledDeferredForDismissal = NO;
    if (!handler) return;
    LCNavLogF(@"[LCNav] open settled signal: standing=%@ reason=%@",
              standing ? @"yes" : @"NO", reason);
    handler(standing, reason);
    if (self.lc_onOpenSettled == handler) {
        self.lc_onOpenSettled = nil;
    }
}

/// The next-open flags, consumed at whichever open door
/// is reached first -- from-rect, animated, pending,
/// sync: a card tap that landed on any of them spends
/// its unanimated/card-gate ask there, never into a
/// later icon open. Returns the unanimated ask; the
/// current flag is set only where a next ask stood, so
/// a door reached second in the same open (from-rect
/// into animated) keeps the first door's answer.
- (BOOL)lc_consumeNextZoomOpenFlags {
    BOOL unanimated = self.lc_nextZoomOpenUnanimated;
    if (unanimated || self.lc_nextZoomOpenFromCard) {
        self.lc_currentZoomFromCard = self.lc_nextZoomOpenFromCard;
    }
    self.lc_nextZoomOpenUnanimated = NO;
    self.lc_nextZoomOpenFromCard = NO;
    return unanimated;
}

/// A card gate's settled report, deferred only until
/// this cover's own dismissal stands attached -- and
/// never past the prewarm's final scan: unattached
/// there, the report goes out as it stands, so the
/// grown still and the touch-live handoff behind it
/// cannot stick on an attach that never comes. The
/// touch-down scan can still attach later; its
/// callback then finds no deferral standing and
/// reports nothing twice. Generation-safe by cover
/// identity: a newer cover owns its own report.
- (void)lc_reportCardGateSettledForCover:(LCZoomSnapshotViewController *)vc
                                 reason:(NSString *)reason {
    if (!self.lc_currentZoomFromCard || !vc || vc.dismissalAttached) {
        [self lc_reportOpenSettled:YES reason:reason];
        return;
    }
    if (self.lc_openSettledDeferredForDismissal) return;
    self.lc_openSettledDeferredForDismissal = YES;
    __weak typeof(self) weakSelf = self;
    __weak LCZoomSnapshotViewController *weakVC = vc;
    vc.onDismissalAttached = ^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf || strongSelf.zoomSnapshotVC != weakVC
            || !strongSelf.lc_openSettledDeferredForDismissal) return;
        [strongSelf lc_reportOpenSettled:YES
                                  reason:@"zoom presentation finished, dismissal attached"];
    };
    LCNavLogF(@"[LCNav] card-gate settled deferred: dismissal not yet attached");
    [self lc_scheduleCoverLandingScanForCover:vc];
}

/// The one landing scan every open arms, a beat after the
/// finish: the pan cache and pinch targets asked for again
/// with no finger anywhere, so the first swipe does not pay
/// cold scans inside the began the system anchors on, and --
/// where a card gate's settled report still waits on the
/// dismissal attaching -- that report sent as it stands, so
/// the handoff cannot stick on an attach that never comes.
/// One scan point for both: a card gate that attaches inside
/// the beat still gets its prewarm here, and an ordinary
/// open's scan finds no deferral standing and reports
/// nothing. Guarded whole by cover identity: a gesture, a
/// dismissal or another cover meanwhile and the scan half
/// does nothing; a deferral still standing reports either
/// way, read off the glass as it stands.
- (void)lc_scheduleCoverLandingScanForCover:(LCZoomSnapshotViewController *)vc {
    __weak typeof(self) weakSelf = self;
    __weak LCZoomSnapshotViewController *weakVC = vc;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        LCZoomSnapshotViewController *cover = weakVC;
        if (!strongSelf || !cover || strongSelf.zoomSnapshotVC != cover) return;
        if (cover.view.window && !strongSelf.zoomPresenting
            && !strongSelf.zoomInteractionInFlight && !strongSelf.view.hidden) {
            [cover prewarmInteraction];
        }
        if (!strongSelf.lc_openSettledDeferredForDismissal) return;
        LCNavLogF(@"[LCNav] card-gate settled reported at landing scan, dismissal unattached");
        [strongSelf lc_reportOpenStandingOrFailed:
            @"zoom presentation finished, dismissal unattached at landing scan"];
    });
}

- (void)lc_reportOpenStandingOrFailed:(NSString *)reason {
    BOOL standing = self.view.window != nil && !self.view.hidden
        && self.view.alpha >= 0.1;
    [self lc_reportOpenSettled:standing reason:reason];
}

- (BOOL)lc_isDead {
    // Asked to terminate (the red dot, SIGTERM still in flight), or a
    // process that once had a pid and is gone — whose exit report can be
    // lost for good when the scene's delegate was cleared on the way out
    // of the window, leaving this window in the dock's list to be
    // "brought back" by every later tap instead of a fresh launch.
    return _isAppTerminationRequested
        || (self.appSceneVC.pid > 0 && !self.appSceneVC.isAppRunning);
}

- (void)setZoomIconRect:(CGRect)zoomIconRect {
    _zoomIconRect = zoomIconRect;
    if (self.pendingZoomOpen) {
        self.pendingZoomOpen = NO;
        [self lc_openFullScreenWithZoomAnimated:YES];
        return;
    }
    // A small window just launched: it comes out of the icon just
    // tapped, quick bar on or off -- the icon tapped is on the Home
    // Screen either way -- instead of fading up in the middle. The
    // rect arrives synchronously right after init (LCUtils), before
    // the plain entrance has shown a frame worth keeping; no icon
    // on screen (a URL, a link), a split half, full screen or
    // Reduce Motion leaves that entrance alone.
    if (!self.entranceAwaitingIconRect) return;
    self.entranceAwaitingIconRect = NO;
    if (self.isMaximized || self.snapSlot != 0 || self.view.hidden
        || UIAccessibilityIsReduceMotionEnabled()) return;
    UIView *hostView = self.view.superview;
    CGRect icon = [self lc_desktopIconRectInHost:hostView];
    if (CGRectIsNull(icon)) return;
    // A first launch has no guest frame to picture yet, so what
    // pours out of the icon is the window it is becoming: a
    // container the window's own size and corners carrying the
    // guest's own launch picture itself where it declared one.
    // Where it declared none, the container flies as the plain
    // opaque systemBackground ground alone -- no centred icon
    // stands in it (the icon the hand just tapped is already
    // the thing pouring out; a second one mid-window read as
    // a ghost before the guest's first frame). On the genie's
    // reverse trip, the same trip a restore takes, so the
    // first open and every later one read as one motion.
    // As at the zoom door: a launch picture that misses
    // every cache renders a runloop into the trip instead
    // of in front of its first frame, and stands in the
    // body when it lands where the trip still flies and
    // the body still stands empty.
    // No entrance cover stands over the guest waiting for
    // a first-frame word that may never come: the pour
    // flies the launch picture or the plain ground, and
    // the landing swaps in the live window whole, guest
    // frame landed or not, with nothing gated on a signal.
    __weak typeof(self) weakGenieSelf = self;
    self.lc_deferLaunchPictureRender = YES;
    self.lc_launchPictureLateBlock = ^(UIView *picture) {
        typeof(self) strongSelf = weakGenieSelf;
        if (!strongSelf || picture.window) return;
        // The flying body, while the trip still flies. A
        // render landing after the trip has landed finds
        // no flyer and stands nowhere: the live window is
        // already the picture. It stands only where the
        // body is still empty.
        UIView *body = strongSelf.dockFlyer.subviews.firstObject;
        if (!body || body.subviews.count) return;
        picture.frame = body.bounds;
        picture.autoresizingMask = UIViewAutoresizingFlexibleWidth
            | UIViewAutoresizingFlexibleHeight;
        picture.alpha = 0;
        [body addSubview:picture];
        [UIView animateWithDuration:0.15 delay:0
                            options:UIViewAnimationOptionCurveEaseOut
                         animations:^{ picture.alpha = 1; }
                         completion:nil];
    };
    UIView *launchPicture = [self lc_launchScreenPicture];
    self.lc_deferLaunchPictureRender = NO;
    self.lc_launchPictureLateBlock = nil;
    if (launchPicture.window) {
        // Standing on the glass already (a zoom cover's
        // picture): not this trip's to steal. The plain
        // ground below answers instead. A picture
        // left in a finished
        // trip's removed container has no window and is
        // this trip's to stand again.
        launchPicture = nil;
    }
    // Said before the entrance's animations come off, so its
    // completion -- whenever it lands -- leaves the window to
    // this trip (see the entrance), and a second tap mid-flight
    // leaves the trip to land (restoreFromDock).
    self.lc_genieRestoring = YES;
    [self.view.layer removeAllAnimations];
    self.view.transform = CGAffineTransformIdentity;
    // Out of sight, not hidden: the guest is launching under the
    // picture, and a hidden scene is one the system may not give
    // a first frame to at all. Shown only where the picture
    // lands -- any earlier, its whole rectangle would stand where
    // the neck has not reached yet.
    self.view.alpha = 0;
    CGRect windowRect = self.view.frame;
    self.lc_genieFlightRect = windowRect;
    // The flying picture is the guest's launch picture, or
    // the plain ground where it declared none -- the capsule
    // is no part of it, so
    // it stands clear through the flight and fades in where
    // the picture lands, instead of popping in whole in the
    // landing frame. Held, not just lowered: a visibility
    // or rotation pass mid-flight would otherwise raise it
    // back over the flying picture.
    [self lc_holdLightsForFlight];
    UIView *picture = [[UIView alloc] initWithFrame:windowRect];
    picture.userInteractionEnabled = NO;
    UIView *body = [[UIView alloc] initWithFrame:picture.bounds];
    // Opaque either way: the launch picture itself, or the
    // plain systemBackground ground where the guest
    // declared no launch picture.
    body.backgroundColor = UIColor.systemBackgroundColor;
    body.opaque = YES;
    body.layer.cornerRadius = self.view.layer.cornerRadius;
    body.clipsToBounds = YES;
    if (launchPicture) {
        launchPicture.frame = body.bounds;
        launchPicture.autoresizingMask = UIViewAutoresizingFlexibleWidth
            | UIViewAutoresizingFlexibleHeight;
        [body addSubview:launchPicture];
    }
    [picture addSubview:body];
    CALayer *windowLayer = self.view.layer;
    picture.layer.shadowColor = windowLayer.shadowColor;
    picture.layer.shadowOpacity = windowLayer.shadowOpacity;
    picture.layer.shadowRadius = windowLayer.shadowRadius;
    picture.layer.shadowOffset = windowLayer.shadowOffset;
    picture.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:picture.bounds cornerRadius:windowLayer.cornerRadius].CGPath;
    [hostView addSubview:picture];
    self.dockFlyer = picture;
    __weak typeof(self) weakSelf = self;
    [self lc_animateGeniePicture:picture
                      windowRect:windowRect
                        iconRect:icon
                         reverse:YES
                       fadeShare:LCGenieIconFadeShare
                      completion:^{
        // Only the current trip's completion runs (the generation
        // guard in lc_animateGeniePicture:).
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            [picture removeFromSuperview];
            return;
        }
        strongSelf.lc_genieRestoring = NO;
        if (strongSelf.dockFlyer == picture) strongSelf.dockFlyer = nil;
        // Gone or hidden meanwhile (the app exited, or was put
        // away under the animation): nothing to show here; the
        // way back sets its own alpha.
        if (!strongSelf.view.superview || strongSelf.view.hidden) {
            [picture removeFromSuperview];
            [strongSelf lc_releaseLightsAfterFlightAnimated:NO];
            [strongSelf lc_reportOpenSettled:NO
                                      reason:@"genie restore landed with no stage"];
            return;
        }
        // The live window stands whole in the same breath
        // the flying picture -- launch picture or plain
        // ground -- leaves, first guest frame landed or
        // not: no cover
        // is adopted over it to wait for a landing word, so
        // nothing opaque can outstay the guest's own frame
        // (the white/black small window with no picture).
        // The genie landing itself is the bounded removal;
        // until that frame arrives the window then shows
        // its own ground.
        [picture removeFromSuperview];
        strongSelf.view.alpha = 1;
        // The landing fade it always had, through the hold's
        // release, so the stash keeps the capsule down
        // instead of this write standing it up.
        [strongSelf lc_releaseLightsAfterFlightAnimated:YES duration:0.18];
        [strongSelf lc_reportOpenStandingOrFailed:@"genie restore landed"];
        [strongSelf refreshSplitDivider];
        [[MultitaskDockManager shared] updateStatusBarFix];
    }];
}

- (void)lc_openFullScreenWithZoomFromRect:(CGRect)rect {
    // The open stands under a foreground hold from this
    // door whole -- adoption, entrance, finish -- so no
    // background diff interrupts the guest's redraw on the
    // way in (the reload flash on reopen). The animated
    // door below takes the next generation; an already-up
    // cover releases this one after its re-adoption.
    [self lc_takeOpenForegroundHold];
    BOOL unanimated = [self lc_consumeNextZoomOpenFlags];
    self.zoomIconRect = rect;
    self.pendingZoomOpen = NO;
    if (self.zoomSnapshotVC) {
        if (self.zoomPresenting
            || self.zoomSnapshotVC.view.window) { // the cover's child: in a window is up
            // Its picture is really up (or on its way up): the live window
            // goes back on top of it.
            [self lc_restoreLiveParts];
            self.view.hidden = NO;
            [self lc_adoptIntoZoomPresentation];
            // The bottom sensor re-synced with the pair's
            // re-layout: the switch may have been flipped in
            // a Settings cover standing over this guest, and
            // the cover's deferral already reads it live --
            // a deferral with no strip under it would hand
            // the first bottom swipe to the guest whole.
            [self lc_syncZoomBottomStrip];
            [self lc_layoutZoomEdgeStrips];
            [self lc_applyLeftEdgeStripVisibility];
            // Already up and settled, the finish is in the past:
            // whoever waits on this open is told here, or never.
            // Still presenting, the finish (or its dismissal, or
            // the watchdog) is the report still to come.
            if (!self.zoomPresenting) {
                // Already up is not attached: a card gate
                // over a standing cover defers exactly as
                // a finish does, prewarm final scan and all.
                if (self.lc_currentZoomFromCard) {
                    [self lc_reportCardGateSettledForCover:self.zoomSnapshotVC
                                                    reason:@"zoom cover already up"];
                } else {
                    [self lc_reportOpenStandingOrFailed:@"zoom cover already up"];
                }
                [self lc_releaseOpenForegroundHoldAfterDelay:0.5];
            }
            // Still presenting: the finish releases the hold.
            return;
        }
        // A picture that is in no window and presented by nobody is a
        // leftover, not a presentation — a dismissal that never reported,
        // a presenter torn down under it. Trusting it here reported
        // success while showing nothing, and the icon took tap after tap.
        // It comes down properly and the app opens afresh below.
        LCZoomSnapshotViewController *dead = self.zoomSnapshotVC;
        self.zoomSnapshotVC = nil;
        [dead dismissZoomAnimated:NO completion:nil]; // clears any stale cover item
        // The dead cover's cleanup clears the card-gate
        // flags with its own presentation; this open's
        // ask, already consumed above, is restored
        // across it so the fresh cover below is still
        // the card gate the tap asked for.
        BOOL fromCard = self.lc_currentZoomFromCard;
        [self lc_cleanupZoomGoesHome:YES];
        self.lc_currentZoomFromCard = fromCard;
    }
    // Already on stage (a dock tap on a window nothing covered): the
    // presentation goes up under it unanimated, never replaying an entrance
    // over a window the user is looking at.
    // Unanimated where a grown card already stands as the full
    // screen over this: zooming out of the desktop icon under it
    // would only be a second entrance to wait out, and the still
    // picture going before it landed is the jump.
    [self lc_openFullScreenWithZoomAnimated:!unanimated && (self.view.hidden || self.view.alpha < 0.1)];
}

/// Whether the left edge goes home, read synchronously from the state the
/// guest publishes (see TweakLoader's guest hooks). Only a confirmed
/// can-go-back answers NO — then the left strip is physically hidden (and
/// declines in its hit test besides), so the guest's own interactive pop
/// gets the touch untouched. Root and unknown both go home: unknown used
/// to hide the strip too, and on device that read as a left edge that
/// simply never reacted in any app whose structure could not be proven,
/// which was most of them. The trade is stated plainly: a self-drawn
/// stack the guest cannot see into (Flutter, a game) goes home from its
/// second level on the left as well as the right, because nothing here
/// can tell its levels apart. A missing uuid or a failed notify call is
/// unknown like any other, never a dead edge.
- (BOOL)lc_guestLeftEdgeShouldGoHome {
    if (!self.dataUUID.length) return YES;
    if (!self.hasGuestNavNotifyToken) {
        // One registration, for dispatch: its token answers
        // notify_get_state synchronously here, and its handler hears the
        // guest post every change (the guest posts after setting the
        // state), which is what physically hides and shows the left
        // strip below. Registering check and dispatch separately would
        // leave two tokens for one name and one of them to lose.
        NSString *name = [NSString stringWithFormat:@"%s%@", LC_GUEST_NAV_STATE_NOTIFICATION_PREFIX, self.dataUUID];
        __weak typeof(self) weakSelf = self;
        int token = 0;
        uint32_t status = notify_register_dispatch(name.UTF8String, &token, dispatch_get_main_queue(), ^(int receivedToken) {
            [weakSelf lc_applyLeftEdgeStripVisibility];
        });
        if (status != NOTIFY_STATUS_OK) return YES;
        self.guestNavNotifyToken = token;
        self.hasGuestNavNotifyToken = YES;
    }
    uint64_t state = LC_GUEST_NAV_STATE_UNKNOWN;
    if (notify_get_state(self.guestNavNotifyToken, &state) != NOTIFY_STATUS_OK) return YES;
    if (!self.hasLastGuestNavState || state != self.lastGuestNavState) {
        self.hasLastGuestNavState = YES;
        self.lastGuestNavState = state;
        LCNavLogF(@"[LCNav] state=%llu (0 unknown, 1 root, 2 can-go-back) uuid=%@", state, self.dataUUID);
    }
    return state != LC_GUEST_NAV_STATE_CAN_GO_BACK;
}

/// The left strip, physically present unless the guest can go back.
///
/// Declining the touch in `pointInside` was not enough on device: the
/// strip is a tinted host view above a remote scene, and once the window
/// stack has routed an edge touch to the host, no hit-test answer hands
/// it on to the guest process — level 2 went home anyway. A hidden view
/// is not in the routing at all, so the guest's own interactive pop gets
/// the edge exactly as if no strip existed. The guest posts its state on
/// every change and the dispatch registration above lands here; the
/// strip's own gate stays as the synchronous second opinion.
///
/// Never under a finger: while a close gesture is in flight the strips
/// stand as they are, and the settle re-applies this.
- (void)lc_applyLeftEdgeStripVisibility {
    if (self.zoomEdgeStrips.count != 2 || self.zoomInteractionInFlight) return;
    // Every guest navigation change asks; the strip only
    // flips where the answer actually changed.
    BOOL stripHidden = ![self lc_guestLeftEdgeShouldGoHome];
    if (self.zoomEdgeStrips.firstObject.hidden != stripHidden) {
        self.zoomEdgeStrips.firstObject.hidden = stripHidden;
    }
}

/// The switcher clone as an image, for a borrower copy: a raw
/// clone carries its bitmap as its layer's contents, wrapped
/// at the scale the pixels stand at over the bounds. Wrapping
/// only -- no encode, no redraw -- so the copy pays a retain.
/// Where neither shape answers (a snapshot whose contents are
/// not a plain CGImage), the picture is rendered into an image
/// instead: that redraw is the expensive path and is paid only
/// where wrapping failed. The render reads the bounds
/// whole, transform aside, at the clone's own @2x cap; the
/// standing picture's alpha/hidden are lent back exactly as
/// found, in the same turn, so nothing on the glass moves.
/// Nil only where even the render comes back empty.
static UIImage *lc_imageFromSwitcherPicture(UIView *picture) {
    if ([picture isKindOfClass:UIImageView.class]) {
        UIImage *image = ((UIImageView *)picture).image;
        if (image) return image;
    }
    id contents = picture.layer.contents;
    if (contents && CFGetTypeID((__bridge CFTypeRef)contents) == CGImageGetTypeID()) {
        CGImageRef image = (__bridge CGImageRef)contents;
        CGFloat boundsWidth = picture.bounds.size.width;
        CGFloat scale = boundsWidth > 0
            ? (CGFloat)CGImageGetWidth(image) / boundsWidth : 1;
        if (!(scale > 0) || !isfinite(scale)) scale = 1;
        return [UIImage imageWithCGImage:image
                                   scale:scale
                             orientation:UIImageOrientationUp];
    }
    CGRect bounds = picture.bounds;
    if (bounds.size.width < 8 || bounds.size.height < 8) return nil;
    UIGraphicsImageRendererFormat *format =
        [UIGraphicsImageRendererFormat preferredFormat];
    format.scale = MIN(2.0, UIScreen.mainScreen.scale);
    format.opaque = YES;
    UIGraphicsImageRenderer *renderer =
        [[UIGraphicsImageRenderer alloc] initWithSize:bounds.size
                                               format:format];
    CGFloat standingAlpha = picture.alpha;
    BOOL standingHidden = picture.hidden;
    picture.alpha = 1;
    picture.hidden = NO;
    UIImage *rendered = [renderer imageWithActions:
        ^(UIGraphicsImageRendererContext *context) {
        CGRect rect = CGRectMake(0, 0, bounds.size.width,
                                 bounds.size.height);
        if (![picture drawViewHierarchyInRect:rect
                           afterScreenUpdates:NO]) {
            [picture.layer renderInContext:context.CGContext];
        }
    }];
    picture.alpha = standingAlpha;
    picture.hidden = standingHidden;
    if (!rendered || rendered.size.width < 1
            || rendered.size.height < 1) {
        LCNavLogF(@"[LCNav] switcher still render fallback failed bounds=%.0fx%.0f",
                  bounds.size.width, bounds.size.height);
        return nil;
    }
    LCNavLogF(@"[LCNav] switcher still render fallback used bounds=%.0fx%.0f",
              bounds.size.width, bounds.size.height);
    return rendered;
}

static BOOL lc_pictureIsUsable(UIView *picture) {
    return picture.bounds.size.width >= 8 && picture.bounds.size.height >= 8;
}

/// Whether a fresh capture is blank in itself -- empty or
/// fully transparent -- judged on the picture alone, never
/// on brightness: a real dark or light interface, the app's
/// own privacy mask included, is a picture and stands. The
/// alpha is read off a 16x16 draw-down of the layer, so the
/// check costs a thumbnail, not a full-frame scan. A layer
/// that will not draw into the probe answers not blank: the
/// capture stands rather than a good frame being refused on
/// the probe's failure.
static BOOL lc_pictureIsBlank(UIView *picture) {
    if (!lc_pictureIsUsable(picture)) return YES;
    id contents = picture.layer.contents;
    if (contents && CFGetTypeID((__bridge CFTypeRef)contents) == CGImageGetTypeID()) {
        CGImageAlphaInfo alpha = CGImageGetAlphaInfo((__bridge CGImageRef)contents);
        if (alpha == kCGImageAlphaNone || alpha == kCGImageAlphaNoneSkipFirst
                || alpha == kCGImageAlphaNoneSkipLast) {
            return NO;
        }
    }
    enum { kProbe = 16 };
    uint8_t pixels[kProbe * kProbe * 4] = {0};
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(
        pixels, kProbe, kProbe, 8, kProbe * 4, space,
        kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (!context) return NO;
    CGContextScaleCTM(context,
                      kProbe / picture.bounds.size.width,
                      kProbe / picture.bounds.size.height);
    [picture.layer renderInContext:context];
    CGContextRelease(context);
    for (size_t i = 3; i < sizeof(pixels); i += 4) {
        if (pixels[i] > 0) return NO;
    }
    return YES;
}

/// The sink waiter's probe (declared at the waiter): the
/// scene pictured by the render server -- a remote layer
/// will not draw into a context of ours, but its snapshot
/// will -- drawn down to 16x16 and read for a plainly
/// dark pixel and a plainly light one, both opaque. No
/// snapshot, no bounds, a probe that will not draw: not
/// real, and the waiter's deadline answers instead.

/// A copy of a standing picture the cover or a card may own:
/// the switcher clone itself stays where the card reads it, so
/// the borrower takes the same image in its own view (shared
/// bitmap, no redraw), or a snapshot of the picture where it
/// carries no image shape to share. Bounds are the whole
/// check: a picture already standing -- the app's own blur
/// cover included -- is handed out as captured.
static UIView *lc_copyOfPicture(UIView *picture) {
    if (!lc_pictureIsUsable(picture)) return nil;
    UIImage *image = lc_imageFromSwitcherPicture(picture);
    if (image) {
        UIImageView *copy = [[UIImageView alloc] initWithFrame:picture.bounds];
        copy.image = image;
        copy.contentMode = UIViewContentModeScaleToFill;
        copy.backgroundColor = picture.backgroundColor;
        copy.opaque = picture.opaque;
        copy.autoresizingMask = UIViewAutoresizingNone;
        return copy;
    }
    UIView *copy = [picture snapshotViewAfterScreenUpdates:NO];
    return lc_pictureIsUsable(copy) ? copy : nil;
}

/// The rendered launch picture, cached across windows: what a
/// guest declared does not change between one window closing
/// and the next opening, so re-instantiating its storyboard,
/// re-resolving its colours and re-rendering at full size on
/// every cold open was pure repeat cost on the open path. The
/// cache holds the rendered result alone -- a scale-1 bitmap
/// and its ground colour, a ground colour alone where the
/// declaration is only a colour, or the absence where the
/// guest declared nothing usable (a declaration that failed
/// to render caches as the absence/fallback it answered, so
/// the failure is not retried on every open either) -- keyed
/// by bundle path, the bundle's and its Info.plist's mtimes
/// (a replaced guest is a new key), size, appearance and
/// idiom. Each ask vends a fresh view over the shared bitmap,
/// so no window steals another's picture out of its hierarchy.
/// Bounded (a handful of scale-1 full-screen bitmaps) and
/// shed whole on a memory warning; the per-window reference
/// below is only the vended copy, dropped as before wherever
/// a real still stands.
static NSCache<NSString *, NSDictionary *> *lc_launchPictureCache(void) {
    static NSCache<NSString *, NSDictionary *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [NSCache new];
        cache.countLimit = 6;
        cache.totalCostLimit = 12 << 20;
        [NSNotificationCenter.defaultCenter
            addObserverForName:UIApplicationDidReceiveMemoryWarningNotification
                        object:nil
                         queue:NSOperationQueue.mainQueue
                    usingBlock:^(NSNotification *note) {
                        [cache removeAllObjects];
                    }];
    });
    return cache;
}

static NSString *lc_launchPictureCacheKey(NSBundle *bundle, CGSize size,
                                          NSInteger style,
                                          UIUserInterfaceIdiom idiom) {
    if (!bundle.bundlePath.length) return nil;
    struct stat bundleStat = {0};
    struct stat plistStat = {0};
    stat(bundle.bundlePath.fileSystemRepresentation, &bundleStat);
    stat([bundle.bundlePath stringByAppendingPathComponent:@"Info.plist"]
             .fileSystemRepresentation, &plistStat);
    return [NSString stringWithFormat:@"%@|%lld.%ld|%lld.%ld|%.0fx%.0f|%ld|%ld",
            bundle.bundlePath,
            (long long)bundleStat.st_mtimespec.tv_sec,
            bundleStat.st_mtimespec.tv_nsec,
            (long long)plistStat.st_mtimespec.tv_sec,
            plistStat.st_mtimespec.tv_nsec,
            size.width, size.height, (long)style, (long)idiom];
}

/// A fresh view standing the cached entry at `size`, or nil
/// where the entry is the cached absence.
static UIView *lc_vendLaunchPicture(NSDictionary *entry, CGSize size) {
    UIImage *image = entry[@"image"];
    UIColor *ground = entry[@"ground"];
    UIView *picture;
    if ([image isKindOfClass:UIImage.class]) {
        UIImageView *imageView = [[UIImageView alloc]
            initWithFrame:CGRectMake(0, 0, size.width, size.height)];
        imageView.image = image;
        imageView.contentMode = UIViewContentModeScaleToFill;
        imageView.backgroundColor = ground;
        imageView.opaque = YES;
        picture = imageView;
    } else if ([ground isKindOfClass:UIColor.class]) {
        picture = [[UIView alloc]
            initWithFrame:CGRectMake(0, 0, size.width, size.height)];
        picture.backgroundColor = ground;
        picture.opaque = YES;
    } else {
        return nil;
    }
    picture.autoresizingMask = UIViewAutoresizingFlexibleWidth
        | UIViewAutoresizingFlexibleHeight;
    picture.userInteractionEnabled = NO;
    picture.clipsToBounds = YES;
    return picture;
}

/// The launch picture is a stand-in for a still that does not
/// exist yet, never a second standing tier beside one: wherever
/// a real still arrives (a fresh capture) or the
/// cached pictures are shed, the window's own reference goes.
/// A cover already showing it holds its copy in its hierarchy,
/// so dropping the cache never blanks the glass.
static void lc_dropLaunchScreenPicture(DecoratedAppSceneViewController *window) {
    window.lc_launchScreenPictureView = nil;
    window.lc_launchScreenPictureSize = CGSizeZero;
    window.lc_launchScreenPictureStyle = UIUserInterfaceStyleUnspecified;
    window.lc_launchScreenPictureAbsent = NO;
}

/// The default definition of a plural launch key
/// (`UILaunchScreens` / `UILaunchStoryboards`): a dictionary
/// holding an array of definitions, each named by its
/// identifier, and a default identifier naming the one a
/// plain launch -- no URL scheme to associate -- stands.
/// That default definition alone is resolved here; the
/// per-scheme variants are not this container's to choose
/// between. A default that is itself a dictionary is taken
/// whole, and a lone definition with no default named is
/// the guest's only declaration, taken as its default.
/// Nil where the plural key declares nothing usable.
static NSDictionary *lc_launchDefaultDefinition(
        NSDictionary *info, NSString *idiomSuffix,
        NSString *pluralKey, NSString *definitionsKey,
        NSString *defaultKey, NSString *identifierKey) {
    id plural = idiomSuffix
        ? info[[pluralKey stringByAppendingString:idiomSuffix]] : nil;
    if (![plural isKindOfClass:NSDictionary.class]) {
        plural = info[pluralKey];
    }
    if (![plural isKindOfClass:NSDictionary.class]) return nil;
    id fallback = ((NSDictionary *)plural)[defaultKey];
    if ([fallback isKindOfClass:NSDictionary.class]) {
        return fallback;
    }
    id definitions = ((NSDictionary *)plural)[definitionsKey];
    if (![definitions isKindOfClass:NSArray.class]) return nil;
    NSDictionary *lone = nil;
    NSUInteger usable = 0;
    for (id entry in definitions) {
        if (![entry isKindOfClass:NSDictionary.class]) continue;
        usable++;
        lone = entry;
        id identifier = ((NSDictionary *)entry)[identifierKey];
        if ([fallback isKindOfClass:NSString.class]
            && [identifier isKindOfClass:NSString.class]
            && [identifier isEqualToString:fallback]) {
            return entry;
        }
    }
    return usable == 1 && ![fallback isKindOfClass:NSString.class]
        ? lone : nil;
}

/// The guest's bundle, found by the same door the guest itself
/// is launched through (`findBundleWithBundleId:`), so a
/// same-named private and shared copy resolve to the one that
/// runs and no root order is guessed here.
- (NSBundle *)lc_guestBundle {
    NSString *relative = self.appSceneVC.bundleId;
    if (!relative.length || [relative containsString:@"/"]
        || [relative isEqualToString:@"."] || [relative isEqualToString:@".."]) {
        return nil;
    }
    bool isSharedApp = false;
    return [LCSharedUtils findBundleWithBundleId:relative
                                  isSharedAppOut:&isSharedApp];
}

/// The guest's own launch screen, as iOS shows it while the
/// guest's first frame is coming, resolved in iOS's own
/// order: a launch storyboard first (where one is declared
/// the system ignores the dictionary whole), then the
/// `UILaunchScreen` dictionary, then a legacy launch image.
/// The plural keys (`UILaunchStoryboards` /
/// `UILaunchScreens`) answer through their default
/// definition where no singular key stands. Only what the
/// guest itself declared stands here -- no icon, no added
/// launch screen of ours: a guest with no launch declaration
/// at all answers nil, and the cover's own opaque
/// systemBackground ground (not a launch picture) is what
/// stands until a real frame or still exists.
///
/// The dictionary's semantics are the system's: its mere
/// presence is a launch screen, an empty one included. The
/// ground is the declared colour, or `systemBackground`
/// where none is declared (or the named colour will not
/// resolve), resolved against this appearance either way,
/// and the declared image stands centred over it. A
/// storyboard's ground is its root view's background, or
/// black where the root declares none (a clear root is
/// none), as the system renders it; a legacy image stands
/// over systemBackground. A storyboard
/// or legacy render that samples near-wholly transparent
/// pictured nothing -- a custom class the host cannot
/// stand, a resource that would not load -- and is a
/// failure, not a picture: the chain falls through, and
/// whatever then answers (a fallback picture, or the
/// absence) is what stands, cached across windows as the
/// rendered result (see lc_launchPictureCache) so neither
/// the render nor the failure is paid again on the next
/// open; a replaced bundle is a new cache key and is
/// resolved afresh. Every guest-supplied name and value is
/// type-checked, and the storyboard is instantiated under
/// @try. The vended copy is kept on the window only until
/// a real still stands in its place (a fresh capture) or
/// the cached pictures are shed.
- (UIView * _Nullable)lc_launchScreenPicture {
    CGSize size = self.appSceneVC.view.bounds.size;
    if (size.width < 8 || size.height < 8) size = self.view.bounds.size;
    if (size.width < 8 || size.height < 8) size = self.view.window.bounds.size;
    if (size.width < 8 || size.height < 8) size = UIScreen.mainScreen.bounds.size;
    UITraitCollection *trait = self.view.traitCollection;
    if (trait.userInterfaceStyle == UIUserInterfaceStyleUnspecified) {
        trait = UITraitCollection.currentTraitCollection;
    }
    NSInteger style = trait.userInterfaceStyle;
    if (CGSizeEqualToSize(self.lc_launchScreenPictureSize, size)
        && self.lc_launchScreenPictureStyle == style) {
        if (lc_pictureIsUsable(self.lc_launchScreenPictureView)) {
            return self.lc_launchScreenPictureView;
        }
        if (self.lc_launchScreenPictureAbsent) return nil;
    }

    NSBundle *bundle = [self lc_guestBundle];
    UIView *picture = nil;
    NSString *source = nil;
    // A declared storyboard or legacy image that rendered
    // near-wholly transparent: the chain falls through, and
    // the answer is cached as it stands (see the header).
    BOOL renderFailed = NO;
    // What the cross-window cache keeps of this resolution:
    // the rendered bitmap and/or its ground, set beside
    // `picture` at each door below. A picture with neither
    // (a render that would not produce a bitmap at all) is
    // vended for this call and not cached.
    UIImage *cacheImage = nil;
    UIColor *cacheGround = nil;
    // The device-suffixed keys are the ones iOS itself reads
    // for this idiom; the bare key answers only where the
    // guest declared no suffixed one.
    UIUserInterfaceIdiom idiom = trait.userInterfaceIdiom;
    if (idiom == UIUserInterfaceIdiomUnspecified) {
        idiom = UIDevice.currentDevice.userInterfaceIdiom;
    }
    NSString *idiomSuffix = idiom == UIUserInterfaceIdiomPad ? @"~ipad"
        : idiom == UIUserInterfaceIdiomPhone ? @"~iphone" : nil;

    // The cross-window cache first: a hit is a fresh view over
    // the shared bitmap (or the cached absence) with no
    // storyboard, no colour or image resolution and no log
    // line on the open path. A missing bundle is not cached:
    // installing the guest must answer on the next open.
    NSString *cacheKey = lc_launchPictureCacheKey(bundle, size, style, idiom);
    NSDictionary *cached = cacheKey
        ? [lc_launchPictureCache() objectForKey:cacheKey] : nil;
    if (cached) {
        UIView *vended = lc_vendLaunchPicture(cached, size);
        self.lc_launchScreenPictureSize = size;
        self.lc_launchScreenPictureStyle = style;
        self.lc_launchScreenPictureView = vended;
        self.lc_launchScreenPictureAbsent = vended == nil;
        return vended;
    }
    if (bundle && self.lc_deferLaunchPictureRender
        && self.lc_launchPictureLateBlock) {
        // An entrance asked and the render missed every
        // cache: resolving the guest's storyboard or launch
        // image here, on the main thread, stood in front of
        // the zoom's first frame. The entrance grows on the
        // systemBackground ground now and the picture renders a
        // runloop later, handed to the door that asked to
        // stand where that entrance still wants it. The
        // render itself is unchanged and caches as it
        // always did, so the next open is a hit.
        void (^lateBlock)(UIView *) = self.lc_launchPictureLateBlock;
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) strongSelf = weakSelf;
            if (!strongSelf) return;
            UIView *picture = [strongSelf lc_launchScreenPicture];
            if (picture) lateBlock(picture);
        });
        return nil;
    }
    NSDictionary *info = bundle.infoDictionary;

    // The storyboard first, singular then the plural key's
    // default definition: where a storyboard is declared,
    // iOS stands it and ignores the dictionary whole.
    if (bundle) {
        id storyboardName = idiomSuffix
            ? info[[@"UILaunchStoryboardName" stringByAppendingString:idiomSuffix]]
            : nil;
        if (![storyboardName isKindOfClass:NSString.class]
            || ![storyboardName length]) {
            storyboardName = info[@"UILaunchStoryboardName"];
        }
        if (![storyboardName isKindOfClass:NSString.class]
            || ![storyboardName length]) {
            NSDictionary *definition = lc_launchDefaultDefinition(
                info, idiomSuffix, @"UILaunchStoryboards",
                @"UILaunchStoryboardDefinitions",
                @"UIDefaultLaunchStoryboard",
                @"UILaunchStoryboardIdentifier");
            id named = definition[@"UILaunchStoryboardName"];
            if ([named isKindOfClass:NSString.class] && [named length]) {
                storyboardName = named;
            }
        }
        if ([storyboardName isKindOfClass:NSString.class] && [storyboardName length]
            && ![storyboardName containsString:@"/"]
            && ![storyboardName containsString:@".."]
            && [bundle pathForResource:storyboardName ofType:@"storyboardc"]) {
            @try {
                UIStoryboard *storyboard =
                    [UIStoryboard storyboardWithName:storyboardName bundle:bundle];
                UIViewController *launchVC =
                    [storyboard instantiateInitialViewController];
                [launchVC loadViewIfNeeded];
                UIView *launchView = launchVC.view;
                if (launchView) {
                    launchView.frame = CGRectMake(0, 0, size.width, size.height);
                    if (style == UIUserInterfaceStyleLight
                        || style == UIUserInterfaceStyleDark) {
                        launchView.overrideUserInterfaceStyle =
                            (UIUserInterfaceStyle)style;
                    }
                    // Off-window, the launch view has no safe
                    // area of its own: hand it the host
                    // window's, as iOS lays the real launch
                    // screen out inside that window, before
                    // any layout reads it.
                    UIWindow *hostWindow = self.view.window
                        ?: self.appSceneVC.view.window;
                    if (!hostWindow) {
                        for (UIScene *scene in
                             UIApplication.sharedApplication.connectedScenes) {
                            if ([scene isKindOfClass:UIWindowScene.class]
                                && ((UIWindowScene *)scene).keyWindow) {
                                hostWindow = ((UIWindowScene *)scene).keyWindow;
                                break;
                            }
                        }
                    }
                    launchVC.additionalSafeAreaInsets =
                        hostWindow ? hostWindow.safeAreaInsets : UIEdgeInsetsZero;
                    [launchView layoutIfNeeded];
                    // The root's own background, resolved
                    // against this appearance; no background,
                    // or a clear one, is black -- the ground
                    // the render's transparent parts stand on,
                    // never the desktop through a clear frame.
                    UIColor *rootColor = launchView.backgroundColor;
                    if (rootColor
                        && CGColorGetAlpha(rootColor.CGColor) < 0.99) {
                        rootColor = nil;
                    }
                    UIColor *groundColor = rootColor
                        ? [rootColor resolvedColorWithTraitCollection:trait]
                        : UIColor.blackColor;
                    UIGraphicsImageRendererFormat *format =
                        [UIGraphicsImageRendererFormat preferredFormat];
                    // Scale 1: the picture stands only until the
                    // guest's first frame, and a scale-2/3 render
                    // of a full screen was the open path's
                    // single biggest bitmap for that moment.
                    format.scale = 1.0;
                    format.opaque = NO;
                    UIGraphicsImageRenderer *renderer =
                        [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
                    __block BOOL drew = NO;
                    UIImage *rendered = [renderer imageWithActions:
                        ^(UIGraphicsImageRendererContext *context) {
                            drew = [launchView drawViewHierarchyInRect:
                                CGRectMake(0, 0, size.width, size.height)
                                             afterScreenUpdates:YES];
                        }];
                    if (drew && rendered.size.width >= 8
                        && rendered.size.height >= 8) {
                        UIImageView *imageView =
                            [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, size.width, size.height)];
                        imageView.image = rendered;
                        imageView.contentMode = UIViewContentModeScaleToFill;
                        imageView.backgroundColor = groundColor;
                        imageView.opaque = YES;
                        picture = imageView;
                        cacheImage = rendered;
                        cacheGround = groundColor;
                        source = @"launch storyboard";
                    } else {
                        renderFailed = YES;
                        LCNavLogF(@"[LCNav] cover launch storyboard render failed uuid=%@ name=%@ drew=%@",
                                  self.dataUUID, storyboardName,
                                  drew ? @"yes" : @"no");
                    }
                } else {
                    renderFailed = YES;
                }
            } @catch (NSException *exception) {
                renderFailed = YES;
                LCNavLogF(@"[LCNav] cover launch storyboard refused uuid=%@ name=%@ exception=%@",
                          self.dataUUID, storyboardName, exception.name);
            }
        } else if ([storyboardName isKindOfClass:NSString.class]
                   && [storyboardName length]) {
            // Declared, but no resource this host can stand:
            // a failure like a transparent render, not an
            // absence to cache over the declaration.
            renderFailed = YES;
            LCNavLogF(@"[LCNav] cover launch storyboard missing uuid=%@ name=%@",
                      self.dataUUID, storyboardName);
        }
    }

    // The dictionary, singular then the plural key's default
    // definition (whose launch keys stand flat in the
    // definition or nested under its own `UILaunchScreen`).
    if (!picture && bundle) {
        id launchScreen = idiomSuffix
            ? info[[@"UILaunchScreen" stringByAppendingString:idiomSuffix]] : nil;
        if (![launchScreen isKindOfClass:NSDictionary.class]) {
            launchScreen = info[@"UILaunchScreen"];
        }
        if (![launchScreen isKindOfClass:NSDictionary.class]) {
            NSDictionary *definition = lc_launchDefaultDefinition(
                info, idiomSuffix, @"UILaunchScreens",
                @"UILaunchScreenDefinitions",
                @"UIDefaultLaunchScreen",
                @"UILaunchScreenIdentifier");
            id nested = definition[@"UILaunchScreen"];
            launchScreen = [nested isKindOfClass:NSDictionary.class]
                ? nested : definition;
        }
        if ([launchScreen isKindOfClass:NSDictionary.class]) {
            NSDictionary *launch = launchScreen;
            UIColor *declaredColor = nil;
            id colorName = launch[@"UIColorName"];
            if ([colorName isKindOfClass:NSString.class] && [colorName length]) {
                declaredColor = [UIColor colorNamed:colorName
                                           inBundle:bundle
                     compatibleWithTraitCollection:trait];
            }
            // The dictionary standing at all is the launch
            // screen, empty included: the declared colour,
            // else the system background, either resolved
            // against this appearance -- never clear, which
            // was the transparent frame.
            UIColor *groundColor = [(declaredColor
                ?: UIColor.systemBackgroundColor)
                resolvedColorWithTraitCollection:trait];
            UIView *ground = [[UIView alloc] initWithFrame:CGRectMake(0, 0, size.width, size.height)];
            ground.backgroundColor = groundColor;
            ground.opaque = YES;
            ground.clipsToBounds = YES;
            id imageName = launch[@"UIImageName"];
            UIImage *image = nil;
            if ([imageName isKindOfClass:NSString.class] && [imageName length]) {
                image = [UIImage imageNamed:imageName
                                   inBundle:bundle
             compatibleWithTraitCollection:trait];
            }
            if (image) {
                UIImageView *imageView = [[UIImageView alloc] initWithImage:image];
                imageView.contentMode = UIViewContentModeCenter;
                imageView.clipsToBounds = YES;
                imageView.translatesAutoresizingMaskIntoConstraints = NO;
                [ground addSubview:imageView];
                id respectsSafeArea = launch[@"UIImageRespectsSafeAreaInsets"];
                BOOL safeArea = [respectsSafeArea respondsToSelector:@selector(boolValue)]
                    && [respectsSafeArea boolValue];
                UILayoutGuide *guide = safeArea ? ground.safeAreaLayoutGuide : nil;
                [NSLayoutConstraint activateConstraints:@[
                    [imageView.centerXAnchor constraintEqualToAnchor:
                        guide ? guide.centerXAnchor : ground.centerXAnchor],
                    [imageView.centerYAnchor constraintEqualToAnchor:
                        guide ? guide.centerYAnchor : ground.centerYAnchor],
                    [imageView.widthAnchor constraintLessThanOrEqualToAnchor:
                        guide ? guide.widthAnchor : ground.widthAnchor],
                    [imageView.heightAnchor constraintLessThanOrEqualToAnchor:
                        guide ? guide.heightAnchor : ground.heightAnchor],
                ]];
            }
            if (image) {
                // Rendered once at scale 1 and cached as a
                // bitmap, as the storyboard is: the live
                // constraint-held view could not be shared
                // between windows, and re-resolving the
                // colour and image on every open was the
                // repeat cost. The ground is opaque in the
                // render, exactly as it stood.
                [ground layoutIfNeeded];
                UIGraphicsImageRendererFormat *format =
                    [UIGraphicsImageRendererFormat preferredFormat];
                format.scale = 1.0;
                format.opaque = YES;
                UIGraphicsImageRenderer *renderer =
                    [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
                UIImage *rendered = [renderer imageWithActions:
                    ^(UIGraphicsImageRendererContext *context) {
                        [ground drawViewHierarchyInRect:
                            CGRectMake(0, 0, size.width, size.height)
                                 afterScreenUpdates:YES];
                    }];
                if (rendered) {
                    cacheImage = rendered;
                    cacheGround = groundColor;
                    picture = lc_vendLaunchPicture(
                        @{@"image": rendered, @"ground": groundColor}, size);
                } else {
                    picture = ground;
                }
            } else {
                // A colour alone: no bitmap at all, the cached
                // ground vends as a plain opaque view.
                cacheGround = groundColor;
                picture = ground;
            }
            source = declaredColor ? @"UILaunchScreen colour"
                : image ? @"UILaunchScreen" : @"UILaunchScreen empty";
        }
    }

    if (!picture && bundle) {
        id launchImages = info[@"UILaunchImages"];
        if ([launchImages isKindOfClass:NSArray.class]) {
            BOOL landscape = size.width > size.height;
            UIImage *best = nil;
            CGFloat bestDistance = CGFLOAT_MAX;
            for (id entry in launchImages) {
                if (![entry isKindOfClass:NSDictionary.class]) continue;
                NSDictionary *entryDict = entry;
                id name = entryDict[@"UILaunchImageName"];
                if (![name isKindOfClass:NSString.class] || ![name length]) continue;
                id orientation = entryDict[@"UILaunchImageOrientation"];
                if ([orientation isKindOfClass:NSString.class]) {
                    BOOL entryLandscape =
                        [orientation localizedCaseInsensitiveContainsString:@"Landscape"];
                    BOOL entryPortrait =
                        [orientation localizedCaseInsensitiveContainsString:@"Portrait"];
                    if ((landscape && entryPortrait && !entryLandscape)
                        || (!landscape && entryLandscape && !entryPortrait)) {
                        continue;
                    }
                }
                CGSize imageSize = CGSizeZero;
                id sizeValue = entryDict[@"UILaunchImageSize"];
                if ([sizeValue isKindOfClass:NSString.class]) {
                    imageSize = CGSizeFromString(sizeValue);
                }
                UIImage *image = [UIImage imageNamed:name
                                            inBundle:bundle
                      compatibleWithTraitCollection:trait];
                if (!image) continue;
                CGFloat distance = imageSize.width >= 8 && imageSize.height >= 8
                    ? fabs(imageSize.width - size.width)
                        + fabs(imageSize.height - size.height)
                    : CGFLOAT_MAX - 1;
                if (distance < bestDistance) {
                    bestDistance = distance;
                    best = image;
                }
            }
            if (best) {
                if (best.size.width >= 8 && best.size.height >= 8) {
                    // Downscaled to the window at scale 1 once,
                    // over systemBackground: the asset's own
                    // full-resolution bitmap is neither retained
                    // in the cache nor scaled by the compositor
                    // on every open.
                    UIGraphicsImageRendererFormat *format =
                        [UIGraphicsImageRendererFormat preferredFormat];
                    format.scale = 1.0;
                    format.opaque = YES;
                    UIGraphicsImageRenderer *renderer =
                        [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
                    UIImage *rendered = [renderer imageWithActions:
                        ^(UIGraphicsImageRendererContext *context) {
                            [UIColor.systemBackgroundColor setFill];
                            UIRectFill(CGRectMake(0, 0, size.width, size.height));
                            [best drawInRect:CGRectMake(0, 0, size.width, size.height)];
                        }];
                    cacheImage = rendered ?: best;
                    cacheGround = UIColor.systemBackgroundColor;
                    picture = lc_vendLaunchPicture(
                        @{@"image": cacheImage, @"ground": cacheGround}, size);
                    source = @"launch image";
                } else {
                    renderFailed = YES;
                    LCNavLogF(@"[LCNav] cover launch image render failed uuid=%@",
                              self.dataUUID);
                }
            }
        }
    }

    // The answer stands cached across windows, failure
    // included: a declaration that would not render caches
    // as whatever answered behind it, the absence where
    // nothing did, so the next open pays neither the render
    // nor the retry. Only a picture with no bitmap or ground
    // to keep, and a missing bundle (installing the guest
    // must answer next open), stay uncached.
    BOOL cacheable = cacheKey && (!picture || cacheImage || cacheGround);
    if (cacheable) {
        NSMutableDictionary *entry = [NSMutableDictionary new];
        if (cacheImage) entry[@"image"] = cacheImage;
        if (cacheGround) entry[@"ground"] = cacheGround;
        NSUInteger cost = cacheImage
            ? (NSUInteger)(size.width * size.height * 4) : 0;
        [lc_launchPictureCache() setObject:entry forKey:cacheKey cost:cost];
    }
    self.lc_launchScreenPictureSize = size;
    self.lc_launchScreenPictureStyle = style;
    if (!picture) {
        // No launch declaration of the guest's own: none
        // stands, and none is synthesised.
        self.lc_launchScreenPictureView = nil;
        self.lc_launchScreenPictureAbsent = YES;
        LCNavLogF(@"[LCNav] cover launch picture uuid=%@ source=none bundle=%@ cached=%@ reason=%@",
                  self.dataUUID, bundle ? @"found" : @"missing",
                  cacheable ? @"yes" : @"no",
                  renderFailed ? @"render-failed" : @"no-declaration");
        return nil;
    }
    picture.autoresizingMask = UIViewAutoresizingFlexibleWidth
        | UIViewAutoresizingFlexibleHeight;
    picture.userInteractionEnabled = NO;
    self.lc_launchScreenPictureView = picture;
    self.lc_launchScreenPictureAbsent = NO;
    LCNavLogF(@"[LCNav] cover launch picture uuid=%@ source=%@ bundle=%@ cached=%@%@",
              self.dataUUID, source, bundle ? @"found" : @"missing",
              cacheable ? @"yes" : @"no",
              renderFailed ? @" reason=render-failed-fallback" : @"");
    return picture;
}

/// The background mode (Settings > Appearance, the
/// `LCCardPicture` key `HomeAppSwitcherCard` reads): live
/// unless the user picked still. Live: leaving posts the
/// minimized word (video pauses, audio and the process
/// run on) and captures no still for the transition --
/// cards and reopen read the live guest, and the guest is
/// told nothing under the finger. Still: the #267 road
/// whole, and no minimized word ever -- the still captured
/// at the gesture's grab, the guest paused deactivated
/// under the finger (background where no real deactivation
/// value was ever observed), the leaving decision
/// upgrading that pause to the background hold with the
/// scene controller parked out of the shell, a spring-back
/// lifting the pause and pinning foreground, a reopen
/// clearing the hold and unparking with no pin. Maximized
/// windows only, either mode. Read at each door, so
/// switching modes takes effect at the next grab or
/// leaving; a word or a pause the other mode left standing
/// is cleared at the first door of the new one, before
/// that door's own hold or word lands.
static BOOL lc_wantsLivePictureMode(void) {
    return ![@"still" isEqualToString:
        [[NSUserDefaults standardUserDefaults]
            stringForKey:@"LCCardPicture"]];
}

/// The third background mode, off: no multitask cards
/// (the switcher's own funnel refuses them) and no
/// video pause -- no minimized word, no deactivated or
/// background hold, no still captured for a leaving.
/// Opening, closing home and the small window run
/// exactly as live mode's, minus the pause. Read at
/// each door, so switching back restores both at once;
/// a word or pause an earlier mode left standing is
/// cleared at the first off leaving, so nothing stays
/// paused by a mode no longer chosen.
static BOOL lc_backgroundModeOff(void) {
    return [@"off" isEqualToString:
        [[NSUserDefaults standardUserDefaults]
            stringForKey:@"LCCardPicture"]];
}

/// Whether this guest has stood on stage and left by a
/// minimize commit: the live-mode reopen's proof the
/// guest is alive behind the shell, where no still was
/// captured to prove it and the cached tiers would
/// answer the launch screen as if cold. A fresh window
/// (cold launch) has never committed, so its launch
/// picture stands whole.
- (BOOL)lc_guestHasStood {
    return [objc_getAssociatedObject(self, LCGuestHasStoodKey)
        boolValue];
}

/// Whether a data wipe has retired this window's pictures:
/// set by `lc_wipeCachedPictures`, standing for the
/// window's life. The guest process in it still holds the
/// wiped state in memory, so no capture of it is cached
/// again -- a transient close picture
/// may still be taken for the animation alone. A fresh
/// window after relaunch starts unblocked.
- (BOOL)lc_pictureWipeBlocked {
    return [objc_getAssociatedObject(self, LCPictureWipeBlockedKey)
        boolValue];
}

- (void)lc_setPictureWipeBlocked {
    objc_setAssociatedObject(self, LCPictureWipeBlockedKey, @YES,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

/// The cover picture when no fresh capture can be taken -- a
/// hidden scene (reopening, cold): the last zoom still, then
/// a copy of the switcher picture (the standing picture
/// itself stays for the card), then the guest's own launch
/// screen. Bounds are the whole check on a standing tier:
/// the frame captured at the slow slide into the cards
/// answers as captured. Nil where no tier answers and the
/// guest declared no launch picture of its own: no picture
/// stands, never a synthesised ground.
- (UIView * _Nullable)lc_cachedCoverPicture {
    if ([self lc_pictureWipeBlocked]) {
        // Wiped: no cached tier answers --
        // the guest's own launch picture stands, as cold,
        // and where it has none, no picture stands.
        UIView *launch = [self lc_launchScreenPicture];
        self.lc_lastCoverPictureWasLaunchScreen = launch != nil;
        return launch;
    }
    if (lc_pictureIsUsable(self.lastZoomSnapshotView)) {
        self.lc_lastCoverPictureWasLaunchScreen = NO;
        return self.lastZoomSnapshotView;
    }
    UIView *copy = lc_copyOfPicture(self.lc_switcherPictureView);
    if (copy) {
        self.lastZoomSnapshotView = copy;
        self.lc_lastCoverPictureWasLaunchScreen = NO;
        return copy;
    }
    UIView *launch = [self lc_launchScreenPicture];
    self.lc_lastCoverPictureWasLaunchScreen = launch != nil;
    return launch;
}

/// Whether the scene can be pictured at all this instant:
/// in a window, with no ancestor hidden or faded out. The
/// old guard read the window's and scene's own flags alone,
/// so a capture taken under a quarantined cover or a hidden
/// host -- the second commit behind the cards -- pictured
/// black and wrote it over the standing picture. An
/// off-window or covered scene answers no here,
/// and the standing tiers answer instead, whole.
static BOOL lc_sceneCanBePictured(UIView *scene) {
    if (!scene || !scene.window
        || scene.bounds.size.width < 8
        || scene.bounds.size.height < 8) {
        return NO;
    }
    for (UIView *view = scene; view; view = view.superview) {
        if (view.hidden || view.alpha < 0.1) return NO;
    }
    return YES;
}

/// A copy of the standing still for a borrower to own: the
/// switcher clone first (it is never lent whole), then the
/// zoom picture. Nil where no tier stands.
- (UIView * _Nullable)lc_standingPictureCopy {
    if ([self lc_pictureWipeBlocked]) return nil;
    UIView *copy = lc_copyOfPicture(self.lc_switcherPictureView);
    if (copy) return copy;
    return lc_copyOfPicture(self.lastZoomSnapshotView);
}

/// A picture of the guest scene as it is this instant. In
/// still mode it is taken at the gesture's grab, before
/// the deactivated pause lands under the finger, so what
/// the cards and the reopen read is the screen as the
/// finger found it; a leaving no grab preceded (a code
/// dismissal, a mode switched mid-gesture) captures at
/// its commit instead, before the background hold and
/// before hiding. Never during the follow itself. One
/// still per leaving, read by both card doors afterwards.
/// The scene view alone, which is
/// full-bleed in every state: no traffic lights, no sensor
/// strips, no scrim can be in it by construction, and
/// nothing has to be hidden to take it. A
/// hidden, covered or off-window scene keeps the standing
/// picture whole rather than replacing it with a blank.
/// The frame stands in memory as captured -- no sampling,
/// no downscale, no encode, no disk: a card reads a copy
/// of it, a reopen copies it for the cover, and it dies
/// with the container, as the cards themselves do.
- (UIView * _Nullable)lc_captureZoomSnapshot {
    UIView *scene = self.appSceneVC.view;
    if (!lc_sceneCanBePictured(scene)) {
        // Hidden, covered or off-window (a cold maximized
        // window before its cover adopts it, a second commit
        // under the cards): no guest frame can be pictured,
        // so the cached tiers answer -- the launch picture
        // on a cold open, never a snapshot of the opaque
        // ground or of a quarantined cover's black.
        return [self lc_cachedCoverPicture];
    }
    UIView *snapshot = [scene snapshotViewAfterScreenUpdates:NO];
    if (lc_pictureIsBlank(snapshot)) {
        // Blank in itself (empty or fully transparent): the
        // standing picture stays whole rather than a blank
        // frame replacing the last good one.
        return [self lc_cachedCoverPicture];
    }
    self.lc_lastCoverPictureWasLaunchScreen = NO;
    if ([self lc_pictureWipeBlocked]) {
        // Transient only, for the animation in hand: a wiped
        // state's frame is never cached.
        return snapshot;
    }
    // A fresh still stands; the launch picture's cache goes
    // with it (a cover showing it holds its own copy).
    lc_dropLaunchScreenPicture(self);
    self.lc_switcherPictureView = snapshot;
    self.lastZoomSnapshotView = nil;
    return snapshot;
}

/// The capsule over the entrance picture for the whole
/// opening, resident as in a small window: inside the
/// live window it was covered by that picture until the
/// finish sank it, shown only at the landing. Moves
/// whole, frame/alpha/hidden untouched (the live window
/// fills the cover, so coordinates agree; landscape
/// suppression and the flight hold keep their say). The
/// finish returns it as the picture sinks, cleanup on
/// every other way out -- never stranded in a cover.
- (void)lc_raiseLightsOverEntrancePicture:(LCZoomSnapshotViewController *)cover {
    if (!cover || !self.lightsView
            || self.lightsView.superview == cover.view) return;
    [cover.view addSubview:self.lightsView];
    LCNavLogF(@"[LCTime] lightsOverEntrance alpha=%.2f hidden=%@ frame=%@",
              self.lightsView.alpha,
              self.lightsView.hidden ? @"yes" : @"no",
              NSStringFromCGRect(self.lightsView.frame));
}

/// The capsule back in its window, frontmost as the
/// restore's order checks expect, frame untouched. A
/// no-op where it already stands there.
- (void)lc_returnLightsToWindow {
    if (!self.lightsView || self.lightsView.superview == self.view) return;
    [self.view addSubview:self.lightsView];
    LCNavLogF(@"[LCTime] lightsReturned alpha=%.2f hidden=%@",
              self.lightsView.alpha,
              self.lightsView.hidden ? @"yes" : @"no");
}

/// The entrance picture sinks at the zoom finish.
- (void)lc_sinkCoverPictureAtZoomFinish:(LCZoomSnapshotViewController *)cover {
    LCNavLogF(@"[LCTime] sinkPicture call coverStanding=%@ interaction=%@ hidden=%@ snapshotHidden=%@ groundUnderLive=%@", self.zoomSnapshotVC == cover && cover ? @"yes" : @"no", self.zoomInteractionInFlight ? @"yes" : @"no", self.view.hidden ? @"yes" : @"no", cover && cover.isSnapshotHidden ? @"yes" : @"no", cover && cover.snapshotIsGroundUnderLive ? @"yes" : @"no");
    if (!cover || self.zoomSnapshotVC != cover
            || self.zoomInteractionInFlight || self.view.hidden
            || cover.isSnapshotHidden
            || cover.snapshotIsGroundUnderLive) {
        return;
    }
    [cover hideSnapshotAfterLiveRestore];
    LCNavLogF(@"[LCTime] sinkPicture done lightsAlpha=%.2f lightsHidden=%@ lightsFrame=%@", self.lightsView.alpha, self.lightsView.hidden ? @"yes" : @"no", NSStringFromCGRect(self.lightsView.frame));
}

/// The app switcher's picture of this window: what comes
/// back is the caller's own copy of a standing picture --
/// the switcher picture, then the cached zoom picture --
/// never the standing picture itself,
/// so no borrower geometry is ever written back onto it and
/// no view is ever lent into two hierarchies. Nothing is
/// captured here, whatever stands: both card doors read
/// the same standing picture, or the plain ground.
/// Bounds are the whole check on a standing
/// tier. Nil is a perfectly good answer -- a window never
/// pictured -- and the card stands its plain ground, no
/// icon in the middle.
- (UIView *)lc_takeSwitcherPicture {
    if ([self lc_pictureWipeBlocked]) return nil;
    // Standing only: every card answers with the picture
    // it has, or none.
    UIView *own = lc_copyOfPicture(self.lc_switcherPictureView);
    if (own) return own;
    UIView *cached = lc_copyOfPicture(self.lastZoomSnapshotView);
    if (cached) return cached;
    return nil;
}

/// The memory-warning shed (see the header): both cached
/// stills go, because the card's fallback walks the
/// switcher picture, then the zoom picture -- dropping
/// only the first would leave the next card consuming
/// the full-resolution picture instead, and the
/// footprint standing.
/// The stills are refused while the cover is up (its still is
/// the zoom picture itself) or the window stands visible, so
/// the shed can never blank what the user is looking at; the
/// caller keeps the most recent guests and asks the rest. The
/// launch picture's cache is the one exception: it is only a
/// stand-in, and a cover showing it holds its own copy in its
/// hierarchy, so the window's reference goes even then.
- (BOOL)lc_dropCachedPictures {
    BOOL visible = self.view.window && !self.view.hidden && self.view.alpha >= 0.1;
    BOOL hasLaunch = self.lc_launchScreenPictureView != nil;
    BOOL hasCached = self.lc_switcherPictureView || self.lastZoomSnapshotView
        || hasLaunch;
    if (self.zoomSnapshotVC || visible) {
        if (hasLaunch) {
            lc_dropLaunchScreenPicture(self);
            LCNavLogF(@"[LCNav] dropped launch picture cache uuid=%@ cover=%@ visible=%@",
                      self.dataUUID, self.zoomSnapshotVC ? @"yes" : @"no",
                      visible ? @"yes" : @"no");
        }
        BOOL hasRefused = self.lc_switcherPictureView
            || self.lastZoomSnapshotView;
        if (hasRefused) {
            LCNavLogF(@"[LCNav] drop cached pictures refused uuid=%@ cover=%@ visible=%@",
                      self.dataUUID, self.zoomSnapshotVC ? @"yes" : @"no",
                      visible ? @"yes" : @"no");
        }
        return hasLaunch;
    }
    if (!hasCached) return NO;
    self.lc_switcherPictureView = nil;
    self.lastZoomSnapshotView = nil;
    lc_dropLaunchScreenPicture(self);
    LCNavLogF(@"[LCNav] dropped cached pictures uuid=%@", self.dataUUID);
    return YES;
}

/// The data wipe (see the header): unconditional where the
/// shed above refuses. Both pictures go -- the switcher
/// picture and the zoom picture -- the cover's
/// standing picture is replaced whole (the guest's own
/// launch picture where it shows and the guest has one, no
/// picture at all where it stands hidden under the live
/// window or the guest declared none, so no later door can
/// reinstall the wiped frame), and the window is blocked
/// from caching the wiped state again.
- (void)lc_wipeCachedPictures {
    [self lc_setPictureWipeBlocked];
    LCZoomSnapshotViewController *cover = self.zoomSnapshotVC;
    // A picture standing as ground under the live window is
    // not showing: replacing it with the launch picture
    // would install that picture over the live guest.
    BOOL coverPictureHidden = cover.isSnapshotHidden
        || cover.snapshotIsGroundUnderLive;
    [self.lc_switcherPictureView removeFromSuperview];
    [self.lastZoomSnapshotView removeFromSuperview];
    self.lc_switcherPictureView = nil;
    self.lastZoomSnapshotView = nil;
    if (cover) {
        UIView *replacement = coverPictureHidden
            ? nil : [self lc_launchScreenPicture];
        [cover updateSnapshot:replacement
               isLaunchScreen:replacement != nil];
        self.lc_lastCoverPictureWasLaunchScreen = replacement != nil;
    }
    lc_dropLaunchScreenPicture(self);
    LCNavLogF(@"[LCNav] wiped cached pictures uuid=%@ cover=%@ visible=%@",
              self.dataUUID, cover ? @"yes" : @"no",
              self.view.window && !self.view.hidden ? @"yes" : @"no");
}

/// Puts the two sensors where they belong: inside this container, above the
/// scene, below the traffic lights and the resize handle, 16 points of each
/// edge for the whole height. The guest keeps everything between them, and the
/// left one never claims a touch the guest is confirmed able to go back from.
- (void)lc_installZoomEdgeStrips {
    // The current cover's strips, by identity, every
    // time: a count of two said nothing about whose
    // strips stood -- the previous cover's pair, left in
    // the container by a teardown that never ran, answered
    // this cover's install whole and its edges claimed
    // touches for a mirror that no longer stood. Asked of
    // the standing cover and replaced where they differ;
    // the same pair standing is simply re-laid out.
    NSArray<UIView *> *strips = [self.zoomSnapshotVC edgeSensorViews];
    if (strips.count != 2) return;
    if (self.zoomEdgeStrips.count == 2
        && self.zoomEdgeStrips.firstObject == strips.firstObject
        && self.zoomEdgeStrips.lastObject == strips.lastObject) {
        [self lc_syncZoomBottomStrip];
        [self lc_layoutZoomEdgeStrips];
        [self lc_applyLeftEdgeStripVisibility];
        return;
    }
    for (UIView *strip in self.zoomEdgeStrips) {
        [strip removeFromSuperview];
    }
    for (UIView *strip in strips) {
        [self.view addSubview:strip];
    }
    self.zoomEdgeStrips = strips;
    if ([self.view isKindOfClass:LCWindowView.class]) {
        ((LCWindowView *)self.view).leftStrip = strips.firstObject;
        ((LCWindowView *)self.view).rightStrip = strips.lastObject;
    }
    [self lc_syncZoomBottomStrip];
    [self lc_layoutZoomEdgeStrips];
    if (self.tapOutsideScrim) [self.view bringSubviewToFront:self.tapOutsideScrim];
    if (self.lightsView) [self.view bringSubviewToFront:self.lightsView];
    if (self.resizeHandle) [self.view bringSubviewToFront:self.resizeHandle];
    // Also what registers the navigation dispatch handler, so changes
    // are heard from the presentation's first moment, not from the first
    // edge touch. Only a confirmed can-go-back starts with no left strip.
    [self lc_applyLeftEdgeStripVisibility];
}

/// The experimental bottom sensor, synced with the pair's install
/// and asked of the standing cover by identity the
/// same way: the cover made it only where the switch is
/// on, so nil here is the whole instruction -- no strip
/// placed, none left standing from an earlier cover, the
/// window exactly as it always was. This runs only from
/// the pair's install, which only a maximized guest's
/// cover ever asks for, so the bottom door stands exactly
/// while a maximized guest does.
- (void)lc_syncZoomBottomStrip {
    UIView *bottom = [self.zoomSnapshotVC bottomEdgeSensorView];
    if (bottom != self.zoomBottomStrip) {
        [self.zoomBottomStrip removeFromSuperview];
        self.zoomBottomStrip = bottom;
        // Above the scene, below the chrome, as the pair
        // stands: added whole on top it would cover the
        // resize handle's corner (hit-testing routes that
        // corner to the handle first either way, but the
        // standing order is the pair's and stays it).
        if (bottom) {
            if (self.appSceneVC.view.superview == self.view) {
                [self.view insertSubview:bottom
                            aboveSubview:self.appSceneVC.view];
            } else {
                [self.view addSubview:bottom];
            }
        }
    }
    if ([self.view isKindOfClass:LCWindowView.class]) {
        ((LCWindowView *)self.view).bottomStrip = bottom;
    }
}

- (void)lc_layoutZoomEdgeStrips {
    CGFloat width = self.view.bounds.size.width;
    CGFloat height = self.view.bounds.size.height;
    // The bottom sensor along the bottom rim, whole width:
    // the corners are the pair's by hit-test order, so the
    // frame may stand under them whole. Laid out whether
    // or not the pair stands, so a rotation never leaves
    // it at the old size; nil where the switch is off.
    if (self.zoomBottomStrip) {
        // The taller of the rim minimum and the bottom
        // safe-area inset: a thumb starting on the home
        // indicator centres inside the safe area, and a
        // 24pt strip alone missed it.
        CGFloat bottomHeight = MAX(LCZoomBottomStripHeight,
                                   self.view.safeAreaInsets.bottom);
        CGRect bottomFrame = CGRectMake(0, MAX(0, height - bottomHeight),
                                        width, bottomHeight);
        if (!CGRectEqualToRect(self.zoomBottomStrip.frame, bottomFrame)) {
            self.zoomBottomStrip.frame = bottomFrame;
        }
    }
    if (self.zoomEdgeStrips.count != 2) return;
    // Every layout pass asks; only a changed window size
    // moves the strips.
    CGRect leftFrame = CGRectMake(0, 0, LCZoomEdgeStripWidth, height);
    if (!CGRectEqualToRect(self.zoomEdgeStrips.firstObject.frame, leftFrame)) {
        self.zoomEdgeStrips.firstObject.frame = leftFrame;
    }
    CGRect rightFrame = CGRectMake(MAX(0, width - LCZoomEdgeStripWidth), 0, LCZoomEdgeStripWidth, height);
    if (!CGRectEqualToRect(self.zoomEdgeStrips.lastObject.frame, rightFrame)) {
        self.zoomEdgeStrips.lastObject.frame = rightFrame;
    }
}

- (void)lc_removeZoomEdgeStrips {
    for (UIView *strip in self.zoomEdgeStrips) {
        [strip removeFromSuperview];
    }
    self.zoomEdgeStrips = nil;
    [self.zoomBottomStrip removeFromSuperview];
    self.zoomBottomStrip = nil;
    if ([self.view isKindOfClass:LCWindowView.class]) {
        ((LCWindowView *)self.view).leftStrip = nil;
        ((LCWindowView *)self.view).rightStrip = nil;
        ((LCWindowView *)self.view).bottomStrip = nil;
    }
}

/// Live mode's word, and still mode's clearing of a word
/// a live leaving left standing: the guest told, in so
/// many words, where a maximized
/// window stands (see utils.h): minimized (true background
/// -- the process keeps running, nothing is suspended or
/// frozen, video alone stops in the guest and audio and the
/// session are never touched), or foreground again (the
/// paused video resumes). No resign or become-active word
/// is sent: those are the system's alone. The state of a
/// Darwin notification named for the container, the
/// guestNavState pattern in the other direction, so a guest
/// that missed the post can still read the word standing.
/// Only transitions post. Only a maximized window ever
/// posts minimized: a small, split or picture-in-picture
/// window keeps playing wherever it goes, and the doors
/// check `isMaximized` themselves. Standing is recorded
/// only once the word really went out, so a failed
/// registration is never remembered as a transition the
/// guest was told.
- (void)lc_signalGuestMinimized:(BOOL)minimized {
    if (minimized && !self.isMaximized) return;
    if (!self.dataUUID.length) return;
    uint64_t word = minimized
        ? LC_GUEST_MINIMIZED_STATE_MINIMIZED
        : LC_GUEST_MINIMIZED_STATE_FOREGROUND;
    NSNumber *standing =
        objc_getAssociatedObject(self, LCGuestMinimizedSignalKey);
    if (standing && standing.unsignedLongLongValue == word) return;
    NSString *name = [NSString stringWithFormat:@"%s%@",
        LC_GUEST_MINIMIZED_STATE_NOTIFICATION_PREFIX, self.dataUUID];
    int token = self.guestMinimizedNotifyToken;
    if (!self.hasGuestMinimizedNotifyToken) {
        if (notify_register_check(name.UTF8String, &token) != NOTIFY_STATUS_OK) return;
        self.guestMinimizedNotifyToken = token;
        self.hasGuestMinimizedNotifyToken = YES;
    }
    notify_set_state(token, word);
    notify_post(name.UTF8String);
    objc_setAssociatedObject(self, LCGuestMinimizedSignalKey,
                             @(word),
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

/// The guest's published playing state, read standing (see the
/// header): one check registration cached on the window, the
/// signal's own pattern in the other direction, and no dispatch
/// handler -- the cap asks at enforcement time, so there is no
/// change to hear. The publish is the guest's, and only as
/// complete as its AVPlayer-based hooks: playback no hooked
/// player carries publishes nothing, so NO here is no published
/// playback, never proof the guest is silent. Unknown -- no
/// container, a registration or read that fails -- is NO the same
/// way, and a failed registration is retried at the next ask.
- (uint64_t)lc_guestAudioPlayingState {
    if (!self.dataUUID.length) return 0;
    int token = self.guestAudioNotifyToken;
    if (!self.hasGuestAudioNotifyToken) {
        NSString *name = [NSString stringWithFormat:@"%s%@",
            LC_GUEST_AUDIO_PLAYING_NOTIFICATION_PREFIX, self.dataUUID];
        if (notify_register_check(name.UTF8String, &token) != NOTIFY_STATUS_OK) return 0;
        self.guestAudioNotifyToken = token;
        self.hasGuestAudioNotifyToken = YES;
    }
    uint64_t state = 0;
    if (notify_get_state(token, &state) != NOTIFY_STATUS_OK) return 0;
    return state;
}

- (BOOL)lc_guestAudioPlaying {
    // State 1 alone is audio actually turning.
    return [self lc_guestAudioPlayingState] == 1;
}

- (BOOL)lc_guestAudioResumable {
    // State 2: no audio turning, but a video player stands
    // paused by a minimize with its resume owed. The cap
    // takes such a guest last, never before a silent one.
    return [self lc_guestAudioPlayingState] == 2;
}

/// The live window's own parts back on: controls, corners, strips,
/// and -- still mode's parked scene aside -- the scene controller
/// back in the shell, unhidden. In live mode the scene controller
/// never leaves this window and its view is never hidden on its
/// own: minimizing hides the shell whole, as official
/// LiveContainer hides a minimized window, so the remote layer
/// keeps standing in the hierarchy and reopening is an unhide,
/// not a re-attach that has to composite from nothing. In still
/// mode a decided leaving parks the scene controller out whole
/// (lc_parkSceneVC), and every return that means the live scene
/// showing -- an entrance landed, a spring-back, a cover found
/// still up on a reopen -- puts it back here or at the reopen
/// door, whichever the path reaches first; both are idempotent.
/// `keepingParked` is cleanup going home alone: the shell is
/// staged hidden and empty, and unparking there would hand the
/// hosting controller an appearance to answer over a guest the
/// background hold just put down. The
/// window's hidden state is the caller's to decide. The
/// entrance picture is not sunk here: the zoom finish sinks
/// it directly (`lc_sinkCoverPictureAtZoomFinish:`), because the live
/// window's own opaque ground would cover it whole and show
/// black or white for exactly the frames the picture exists for.
- (void)lc_restoreLiveParts {
    [self lc_restoreLivePartsKeepingSceneParked:NO];
}

- (void)lc_restoreLivePartsKeepingSceneParked:(BOOL)keepingParked {
    if (!keepingParked) {
        // The live scene is what shows now: a scene somehow
        // still parked -- a reopen landing inside a
        // teardown's last beat, a spring-back after the
        // cards' commit -- goes back into the shell rather
        // than showing it empty, and unhidden with it. No-op
        // whenever the scene stands in place, live mode's
        // every return included.
        [self lc_unparkSceneVC];
        self.appSceneVC.view.hidden = NO;
    }
    // The strips' faint tint back with the live window (clear while the
    // system scaled the cover). Every return passes here — spring-back,
    // entrance, cleanup — and a nil controller simply has no strips.
    [self.zoomSnapshotVC setEdgeSensorTintVisible:YES];
    // No ground is written here: the window's and the
    // scene view's backgrounds stand opaque
    // systemBackground for their whole lives
    // (setupDecoratedView), and the cover's stands opaque
    // through its entrance and clear from its settled
    // landing (the cover's viewDidLoad /
    // notePresentationSettled), the official ground a
    // guest's first frame lands on. It is
    // not a launch picture -- the guest's own, where it
    // declared one, stands over it; where it declared none,
    // this ground alone shows until its frame arrives, and
    // no flip lands a few frames after a restore either.
    // The corners and border stand as the state says, on
    // every return: cleanup home leaves the hidden window
    // at the display radius for its next entrance picture,
    // and a reopen that never passed a state change used
    // to stand full screen with that radius still on, its
    // corners cut out of the picture. Full
    // screen at rest is square (see updateWindowCornerMask).
    [self updateWindowCornerMask];
    [self updateLightsVisibility];
    if (self.zoomEdgeStrips.count == 2) {
        // The sensors above the scene and under the lights,
        // re-asserted only where the order actually stands
        // wrong. A spring-back never moved them -- the swap
        // hid the scene and the controls, not the strips --
        // and re-inserting both strips and re-fronting the
        // scrim, lights and handle in the unhide's own
        // transaction reparented four layers in the frame
        // the remote scene composites back over the still:
        // a flash with no hierarchy change to show for it.
        // updateLightsVisibility above may itself have
        // re-ordered; the check reads the order as it
        // stands after it.
        NSArray<UIView *> *subviews = self.view.subviews;
        NSInteger sceneIndex =
            [subviews indexOfObject:self.appSceneVC.view];
        NSInteger lightsIndex = self.lightsView
            ? [subviews indexOfObject:self.lightsView] : NSNotFound;
        BOOL stripsPlaced = sceneIndex != NSNotFound;
        // The bottom sensor stands or falls with the pair:
        // checked and re-placed in the same breath, so a
        // restore can never leave it under the scene while
        // the pair stands above it. Nil where the switch is
        // off, and the list is then the pair alone, exactly
        // as it always was.
        NSArray<UIView *> *sensors = self.zoomBottomStrip
            ? [self.zoomEdgeStrips arrayByAddingObject:self.zoomBottomStrip]
            : self.zoomEdgeStrips;
        for (UIView *strip in sensors) {
            NSInteger stripIndex = [subviews indexOfObject:strip];
            if (stripIndex == NSNotFound || stripIndex < sceneIndex
                || (lightsIndex != NSNotFound
                    && stripIndex > lightsIndex)) {
                stripsPlaced = NO;
            }
        }
        if (!stripsPlaced) {
            for (UIView *strip in sensors) {
                [self.view insertSubview:strip aboveSubview:self.appSceneVC.view];
            }
            if (self.tapOutsideScrim) [self.view bringSubviewToFront:self.tapOutsideScrim];
            if (self.lightsView) [self.view bringSubviewToFront:self.lightsView];
            if (self.resizeHandle) [self.view bringSubviewToFront:self.resizeHandle];
        }
        [self lc_layoutZoomEdgeStrips];
    }
}

/// Another window whose zoom presentation is up, if any. Only one can be: a
/// second would present from the first's picture and the two would tear each
/// other's host placement down.
- (DecoratedAppSceneViewController *)lc_otherZoomPresentedWindow {
    DecoratedAppSceneViewController *other = LCZoomPresentedWindow;
    return (other && other != self && other.zoomSnapshotVC) ? other : nil;
}

/// Whether live mode's minimized word stands over this
/// window, read off the same standing record the signal
/// door dedupes by. Still mode's entries ask it so a word
/// a live leaving posted -- the mode switched while the
/// window stood home, or mid-gesture -- is cleared before
/// still mode's own hold lands, never left standing over
/// a guest the hold already paused.
- (BOOL)lc_guestMinimizedWordStanding {
    NSNumber *standing =
        objc_getAssociatedObject(self, LCGuestMinimizedSignalKey);
    return standing
        && standing.unsignedLongLongValue
            == LC_GUEST_MINIMIZED_STATE_MINIMIZED;
}

/// The scene controller out of this window whole, the shell
/// left standing on the stage (the #267 park). A window
/// re-staged hidden is still a view-controller appearance,
/// so the hosting controller answers it with an activating
/// settings update whose after-the-block half no hold can
/// govern: the guest is told foreground for one turn, a
/// beat of video at home or as a card settles. With the
/// scene controller parked out, the shell's trip back to
/// the stage, the cover's spring-back under the cards and
/// its teardown are appearances of an empty window, and
/// the hosting controller is asked nothing at all. The
/// FBScene, its presenter and the background hold stand
/// exactly as they were -- nothing is invalidated, no
/// process touched -- and the shell keeps the window's
/// place, frame and identity, so every scan that finds
/// windows by the host's subviews (the cards above all)
/// finds this one still. Pictures are safe by the old
/// guards: the scene view is hidden here and the shell
/// hidden on every parked path, so a snapshot asked for
/// answers the cache, never a blank. Idempotent: parked
/// already is a no-op, which cleanup relies on (parked at
/// the cards, cleanup parks again on its way home). Cost:
/// one containment removal on a leaving, one put back on
/// the way back; nothing resident, and a parked scene
/// joins no layout or appearance pass at all. The
/// quarantine hides the cover and its siblings by view;
/// the parked scene is in neither hierarchy, so the two
/// never fight over a hidden flag.
- (void)lc_parkSceneVC {
    AppSceneViewController *sceneVC = self.appSceneVC;
    if (!sceneVC) return;
    if (!sceneVC.parentViewController && !sceneVC.view.superview) return;
    // Hidden first, whatever the caller left: no snapshot
    // guard may ever read a parked scene as showing.
    sceneVC.view.hidden = YES;
    if (sceneVC.parentViewController) [sceneVC willMoveToParentViewController:nil];
    // Taking the view out takes its constraints to the shell
    // with it; the stored vertical pair is dropped below so
    // the way back builds a live one instead of trusting
    // deactivated objects.
    [sceneVC.view removeFromSuperview];
    if (sceneVC.parentViewController) [sceneVC removeFromParentViewController];
    self.activatedVerticalConstraints = nil;
    // viewDidMoveToWindow:nil cleared the delegate on the way
    // out. Put it back in so many words: a guest that exits
    // or is killed while parked -- the red dot's close, a
    // card swiped up, a crash at home -- must still report
    // its exit to this window, or the corpse stays on the
    // stage and every later tap brings it back instead of
    // launching. (The delegate is strong, so this is a cycle
    // while parked; appSceneVCAppDidExit: breaks it for a
    // window that dies parked, and unparking returns to the
    // ordinary in-window state.)
    sceneVC.delegate = self;
}

/// The scene controller back into the shell, in setup's own
/// order and shape: child first, its view under everything
/// (index 0, below strip, lights and handle), didMove, then
/// the same four pins setupDecoratedView and
/// updateVerticalConstraintsAnimated: build -- built directly
/// here rather than through that method, whose maximised
/// branch also writes scene settings and refreshes the
/// lights, neither of which a window still hidden on its way
/// back should be poked with; the frame sync below and the
/// reopen's own placement tell the guest its size. The
/// debounce is skipped once, so the layout this forces syncs
/// the frame in this turn instead of 50ms into an entrance.
/// Idempotent, and a stray parent is formally detached first
/// rather than added over, which is the crash itself. The
/// scene view's hidden state is the caller's: every door
/// that unparks for a showing window unhides in the same
/// breath, and a door unparking under a foreground hold
/// taken for the way back does the same, so no parked
/// hidden flag outlives the park.
- (void)lc_unparkSceneVC {
    AppSceneViewController *sceneVC = self.appSceneVC;
    if (!sceneVC) return;
    if (sceneVC.parentViewController == self && sceneVC.view.superview == self.view) return;
    if (sceneVC.parentViewController && sceneVC.parentViewController != self) {
        [sceneVC willMoveToParentViewController:nil];
        [sceneVC.view removeFromSuperview];
        [sceneVC removeFromParentViewController];
        self.activatedVerticalConstraints = nil;
    }
    if (sceneVC.view.superview && sceneVC.view.superview != self.view) {
        [sceneVC.view removeFromSuperview];
        self.activatedVerticalConstraints = nil;
    }
    sceneVC.shouldSkipDebounceOnce = YES;
    if (sceneVC.parentViewController != self) [self addChildViewController:sceneVC];
    if (sceneVC.view.superview != self.view) [self.view insertSubview:sceneVC.view atIndex:0];
    [sceneVC didMoveToParentViewController:self];
    sceneVC.view.translatesAutoresizingMaskIntoConstraints = NO;
    if (!self.activatedVerticalConstraints) {
        self.activatedVerticalConstraints = @[
            [sceneVC.view.topAnchor constraintEqualToAnchor:self.view.topAnchor],
            [sceneVC.view.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor]
        ];
        [NSLayoutConstraint activateConstraints:self.activatedVerticalConstraints];
        [NSLayoutConstraint activateConstraints:@[
            [sceneVC.view.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
            [sceneVC.view.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor]
        ]];
    }
    sceneVC.delegate = self;
    [self.view layoutIfNeeded];
}

/// Still mode's grab: the guest pauses now, the way iOS
/// deactivates an app under the home gesture -- foreground
/// but inactive, so video and games pause on resigning
/// active and resume on becoming active, which a full
/// backgrounding does not promise. Only where no real
/// deactivation value was ever observed (the take answers
/// 0) does the background hold stand in. The still was
/// captured before this, in lc_beginZoomInteraction, so
/// what the cards read is the screen as the finger found
/// it. A minimized word standing from a live leaving is
/// cleared first, and the commit it belonged to with it:
/// still mode never posts that word, and the leaving this
/// grab may become commits afresh under the hold. The
/// pause also supersedes the opening's foreground hold,
/// released here by its generation so its timer finds
/// nothing to lift under the finger; a newer foreground
/// hold standing instead is superseded by the pause take
/// itself, and its release timer likewise finds its
/// generation gone.
- (void)lc_pauseGuestForZoomInteraction {
    if (!self.isMaximized) return;
    if (self.lc_pauseHoldGeneration || self.lc_pauseHoldIsBackground
            || self.lc_backgroundHoldStanding) return;
    FBScene *scene = self.appSceneVC.presenter.scene;
    if (!scene) return;
    if ([self lc_guestMinimizedWordStanding]) {
        self.lc_commitStanding = NO;
        [self lc_signalGuestMinimized:NO];
    }
    if (self.lc_openHoldGeneration) {
        LCSceneReleaseForegroundHold(scene, self.lc_openHoldGeneration);
        self.lc_openHoldGeneration = 0;
    }
    self.lc_pauseHoldGeneration = LCSceneHoldDeactivated(scene);
    if (!self.lc_pauseHoldGeneration) {
        LCSceneHoldBackground(scene);
        self.lc_pauseHoldIsBackground = YES;
    }
}

/// The gesture sprang back, the cards refused, or the
/// window stands visible in a smaller form after all: the
/// pause -- or a decided leaving's background hold, where
/// the leaving was taken back whole -- comes off, the
/// scene controller stands back in the shell unhidden,
/// and the guest is pinned foreground in so many words.
/// The pin is the standing foreground hold taken and
/// released half a second on, the open's own shape: the
/// take pushes foreground with no deactivation reasons
/// and answers any background diff the spring-back's
/// reappearance queues inside its own update, where a
/// merely unhidden scene might earn no diff of its own
/// and stay paused. Only where a hold of ours really
/// lifted: a generation a newer hold superseded, or a
/// background hold already cleared elsewhere, pins
/// nothing and lifts nothing of the newer hold's -- the
/// flags a foreground take clears are the guard, and the
/// generation check in the release is the second one.
/// Nothing standing (live mode's every spring-back) is a
/// no-op whole, pin included.
- (void)lc_resumeGuestAfterZoomInteraction {
    BOOL pauseBackground = self.lc_pauseHoldIsBackground;
    BOOL background = self.lc_backgroundHoldStanding;
    NSUInteger generation = self.lc_pauseHoldGeneration;
    if (!generation && !pauseBackground && !background) return;
    self.lc_pauseHoldGeneration = 0;
    self.lc_pauseHoldIsBackground = NO;
    self.lc_backgroundHoldStanding = NO;
    self.lc_stillParkDeferred = NO;
    FBScene *scene = self.appSceneVC.presenter.scene;
    BOOL lifted = NO;
    if (pauseBackground || background) {
        lifted = LCSceneClearHold(scene);
    } else if (generation) {
        lifted = LCSceneReleaseForegroundHold(scene, generation);
    }
    [self lc_unparkSceneVC];
    self.appSceneVC.view.hidden = NO;
    if (!lifted) return;
    NSUInteger pin = [self lc_takeStandingForegroundHold];
    [self lc_releaseStandingForegroundHold:pin afterDelay:0.5];
}

/// Still mode's decided leaving: the pause becomes the
/// background hold now, in the decision's own breath,
/// before any spring-back under the cards or shrink to
/// the icon can reactivate the guest. Under the finger
/// the pause is foreground-with-deactivation-reasons,
/// and activations are swallowed only under a background
/// hold -- so a cancelled dismissal's spring-back under
/// the cards would let the hosting controller activate
/// the scene in so many words, a beat of video as the
/// card settles, and only a later teardown hold would
/// pause it again. Under the background hold that same
/// activation is suppressed whole and repaid on reopen.
/// No minimized word is posted, ever, in this mode; a
/// word standing from a live leaving is cleared before
/// the hold lands. The opening's foreground hold is
/// released by generation for the same reason the pause
/// releases it: left standing, it would force the
/// background straight back to foreground on the next
/// update through the door.
///
/// `parkNow` is the cards and the cross-page close,
/// whose visuals no longer read the live layer (the
/// card's still, the flyer, the cover quarantined or
/// hidden in the same turn): the scene controller parks
/// in the same breath, so the spring-back and teardown
/// under the cards are appearances of an empty shell.
/// A leaving whose shrink still scales the live layer --
/// the release home, an animated dismissal -- defers
/// the park to cleanup instead; parking there would
/// shrink an empty shell. Idempotent over a second
/// decision door: the hold is taken once, the park
/// landed wherever the later door asks for it now.
- (void)lc_holdGuestBackgroundForSwitcherParkNow:(BOOL)parkNow {
    if (!self.isMaximized) return;
    if ([self lc_guestMinimizedWordStanding]) {
        [self lc_signalGuestMinimized:NO];
    }
    FBScene *scene = self.appSceneVC.presenter.scene;
    if (self.lc_openHoldGeneration) {
        LCSceneReleaseForegroundHold(scene, self.lc_openHoldGeneration);
        self.lc_openHoldGeneration = 0;
    }
    self.lc_pauseHoldGeneration = 0;
    self.lc_pauseHoldIsBackground = NO;
    if (!self.lc_backgroundHoldStanding) {
        LCSceneHoldBackground(scene);
        self.lc_backgroundHoldStanding = YES;
    }
    if (parkNow) {
        self.lc_stillParkDeferred = NO;
        [self lc_parkSceneVC];
    } else if (self.zoomSnapshotVC) {
        // A cover still scaling the live layer: cleanup
        // parks when the shrink lands. No cover (a
        // coverless code leaving, cleanup itself) parks
        // here, where nothing scales the scene any more.
        self.lc_stillParkDeferred = YES;
    } else {
        self.lc_stillParkDeferred = NO;
        [self lc_parkSceneVC];
    }
}

/// Coming back under still mode's hold, or a parked scene
/// whatever mode stands now: the hold cleared first, so
/// the appearance unparking earns is answered by nobody
/// forcing it back to background; the scene controller
/// back into the shell, hold or no hold (a window parked
/// under a hold since superseded by the open's foreground
/// take must not reopen as an empty shell); the scene
/// unhidden. No foreground pin: unparking and unhiding
/// earn the hosting controller's own activation, and the
/// clear above already repaid any activation the
/// background hold swallowed. Where the open door's
/// foreground take already superseded the hold -- it
/// clears these flags and unparks there, before this
/// door -- this finds nothing standing and the take's
/// hold is left whole: clearing by flag, never by
/// reaching for whatever hold stands now, is what keeps
/// a reopen from lifting the very hold its entrance
/// stands under.
- (void)lc_clearSceneHoldForReopen {
    if (self.lc_pauseHoldGeneration || self.lc_pauseHoldIsBackground
            || self.lc_backgroundHoldStanding) {
        NSUInteger generation = self.lc_pauseHoldGeneration;
        BOOL background = self.lc_pauseHoldIsBackground
            || self.lc_backgroundHoldStanding;
        self.lc_pauseHoldGeneration = 0;
        self.lc_pauseHoldIsBackground = NO;
        self.lc_backgroundHoldStanding = NO;
        // ClearHold lifts only the background tier; a lone
        // deactivated pause lifts by its generation.
        if (background) {
            LCSceneClearHold(self.appSceneVC.presenter.scene);
        } else if (generation) {
            LCSceneReleaseForegroundHold(
                self.appSceneVC.presenter.scene, generation);
        }
    }
    self.lc_stillParkDeferred = NO;
    [self lc_unparkSceneVC];
    self.appSceneVC.view.hidden = NO;
}

/// Coming back: the word cleared whole, and the video the
/// minimize paused resumes in the guest. In live mode the
/// process never stopped and its scene controller never
/// left this window, so there is no wake, no re-attach and
/// no foreground write between the tap and the live app --
/// the caller unhides the shell or adopts it into the zoom
/// cover, exactly as official LiveContainer unhides a
/// minimized window. In still mode the background hold a
/// leaving left comes off here and the parked scene
/// controller goes back into the shell unhidden, with no
/// foreground pin (lc_clearSceneHoldForReopen); where the
/// open door's foreground take already superseded that
/// hold and unparked, this finds nothing to clear and
/// leaves the take's hold standing whole. Either mode's
/// leavings are undone here whatever mode stands now, so
/// a switch while home strands neither word nor hold.
/// Every door back on stage passes here before its
/// entrance (the zoom door icon, dock, card, banner, URL
/// and live-swap opens all reach; restoreFromDock; the
/// split return), so the clear is sent here and nowhere
/// else on a reopen. A new reopen door must pass here; it
/// must not send its own clear. The commit state clears
/// with it: the next leaving commits afresh.
- (void)lc_clearGuestMinimizedForReopen {
    // Never under a cover up or on its way: no minimize stands
    // over a window whose cover is up, and a second open landing
    // mid-entrance must not clear a word a close gesture just
    // committed under the finger.
    if (self.zoomSnapshotVC || self.zoomPresenting) return;
    self.lc_commitStanding = NO;
    [self lc_signalGuestMinimized:NO];
    [self lc_clearSceneHoldForReopen];
    // Opening shows the controls expanded, maximized and
    // small alike, at this one reopen door every entrance
    // passes; a touch elsewhere shrinks them to the dots.
    [self setLightsExpanded:YES animated:NO];
}

/// The maximized commit, whole, at the moment the hand or
/// the code decides this window is going away, by mode.
///
/// Live: where `captureStill` -- a swipe release decided
/// home or cards, or the slow slide's hold into the cards
/// -- nothing is captured all the same, the minimized word
/// is posted, which pauses video in the guest and nothing
/// else, and the use is noted for the background cap.
/// That is the whole minimize: the process keeps running,
/// audio keeps playing, no scene state is written. A
/// still-mode pause standing from a grab before a mode
/// switch is lifted first, pinned foreground, so the word
/// alone stands over the leaving as live mode promises.
///
/// Still: no word ever. The still was captured at the
/// grab, before the deactivated pause; a commit no grab
/// preceded captures here where `captureStill` asks, at
/// the decision and never during the follow, while the
/// scene still stands in its window drawing. The pause
/// then upgrades to the background hold in this same
/// breath (lc_holdGuestBackgroundForSwitcherParkNow:),
/// parking at once where no shrink still scales the live
/// layer and at cleanup where one does; the cards and
/// cross-page doors park in their own breath right after
/// this returns. A word standing from a live leaving is
/// cleared before the hold lands, and a commit that word
/// belonged to does not dedupe this one away.
///
/// Entering the cards only reads the standing picture;
/// both doors read the same one. One capture and one
/// decision per leaving, deduped below where two doors
/// meet. Hiding the shell is the caller's: a shrink
/// animation still needs the live window, the cards hide
/// it under themselves. Maximized only, said at the door
/// itself: a small, split or picture-in-picture window
/// keeps its live picture and keeps playing wherever it
/// goes, and no caller may minimize one by reaching this
/// by mistake.
- (UIView * _Nullable)lc_commitGuestMinimizedCaptureStill:(BOOL)captureStill {
    // Live mode: the word alone, no still taken for the
    // transition. A standing still from an earlier still-
    // mode leaving is left standing whole -- it is the
    // tombstone/portal-failure fallback, never refreshed
    // here. Shield and genie flyers keep reading it as
    // before; this version does not touch them.
    BOOL liveMode = lc_wantsLivePictureMode();
    if (liveMode) captureStill = NO;
    LCNavLogF(@"[LCTime] commitMinimized mode=%@ captureStill=%@ liveMode=%@ maximized=%@ alreadyStanding=%@", lc_backgroundModeOff() ? @"off" : (liveMode ? @"live" : @"still"), captureStill ? @"yes" : @"no", liveMode ? @"yes" : @"no", self.isMaximized ? @"yes" : @"no", self.lc_commitStanding ? @"yes" : @"no");
    if (lc_backgroundModeOff()) {
        // Off: the leaving decides nothing. No still, no
        // word, no hold -- video keeps playing behind
        // the desktop. A word or pause an earlier mode
        // left standing is taken back whole here, and
        // the commit state with it, so a later mode
        // switch starts clean. The guest has stood, so
        // a reopen never reads as a cold launch.
        if (self.isMaximized) {
            objc_setAssociatedObject(self, LCGuestHasStoodKey, @YES,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        self.lc_commitStanding = NO;
        [self lc_signalGuestMinimized:NO];
        [self lc_resumeGuestAfterZoomInteraction];
        return nil;
    }
    if (!self.isMaximized) return nil;
    objc_setAssociatedObject(self, LCGuestHasStoodKey, @YES,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (liveMode) {
        if (self.lc_commitStanding) return nil;
        self.lc_commitStanding = YES;
        // A pause a still-mode grab took before the mode
        // switched mid-gesture: lifted and pinned before
        // the word lands, so no deactivation stands over
        // a live leaving. A decided still leaving's
        // background hold is not this door's to lift --
        // its commit stands above and deduped already.
        if (self.lc_pauseHoldGeneration
                || self.lc_pauseHoldIsBackground) {
            [self lc_resumeGuestAfterZoomInteraction];
        }
        [self lc_signalGuestMinimized:YES];
        if (self.dataUUID.length > 0) {
            [HomeAppSwitcherGuestUse noteGuestUsedWithUUID:self.dataUUID];
        }
        return nil;
    }
    // Still mode. A commit already standing dedupes only
    // where this mode's own decision landed whole -- the
    // background hold standing. A live leaving's commit
    // (word standing, no hold) with the mode switched
    // since is not this leaving's decision: it falls
    // through, the word cleared inside the upgrade before
    // the hold lands, and the use noted only where no
    // commit had noted it yet.
    BOOL alreadyNoted = self.lc_commitStanding;
    if (alreadyNoted && self.lc_backgroundHoldStanding) {
        // Already decided for this leaving: the standing
        // picture answers a capture ask, a copy where the
        // clone is the tier, so no borrower geometry lands
        // on it; a no-still ask answers nothing.
        if (!captureStill) return nil;
        UIView *standing = [self lc_standingPictureCopy];
        return standing ?: self.lastZoomSnapshotView;
    }
    self.lc_commitStanding = YES;
    // The grab captured before the pause, so a pause
    // standing means the still already stands; capturing
    // again would picture the paused frame at best and a
    // quarantined cover's black at worst, and the guards
    // would only hand the standing tier back. No pause --
    // a code leaving, a mode switched mid-gesture -- and
    // the decision captures here, before the hold.
    BOOL pauseStanding = self.lc_pauseHoldGeneration
        || self.lc_pauseHoldIsBackground;
    UIView *picture = nil;
    if (captureStill && !pauseStanding) {
        picture = [self lc_captureZoomSnapshot];
    } else if (captureStill) {
        picture = [self lc_standingPictureCopy]
            ?: self.lastZoomSnapshotView;
    }
    [self lc_holdGuestBackgroundForSwitcherParkNow:NO];
    if (!alreadyNoted && self.dataUUID.length > 0) {
        [HomeAppSwitcherGuestUse noteGuestUsedWithUUID:self.dataUUID];
    }
    return picture;
}

/// The leaving taken back: the system sprang the cover back
/// after the release had already committed, the cards
/// refused, a code close was refused, or the window stands
/// visible in a smaller form after all. The word is cleared
/// -- video resumed over the live window that never left
/// the glass -- the still mode's pause or background hold
/// is lifted with the scene back in the shell and pinned
/// foreground, and the commit state goes with both, so the
/// next leaving commits afresh. A spring-back with nothing
/// standing finds every clear already there: the signal
/// door dedupes the word and the resume no-ops whole.
- (void)lc_clearGuestMinimizedForStaying {
    self.lc_commitStanding = NO;
    [self lc_signalGuestMinimized:NO];
    [self lc_resumeGuestAfterZoomInteraction];
}

/// The cards are up and this window is going home under
/// them, by the slow slide: the commit lands NOW, in the
/// release's own breath, before the driver hands the system
/// its cancelled, so the spring-back and the teardown
/// under the cards run over a decided window. Live mode:
/// the word stands, the scene controller stays in the
/// shell and the shell is hidden by the teardown, as
/// official LiveContainer minimizes, so the card's portal
/// and the reopen both read a layer that never left the
/// hierarchy. Still mode: the background hold upgraded
/// and the scene controller parked in this same breath,
/// before the quarantine hides the cover -- the card
/// stands over its still copy, and the spring-back under
/// the cards is an appearance of an empty shell, which
/// is the whole point of the park. A spring-back never
/// reaches here; cards refused is an ordinary release,
/// and a refusal after this commit takes the leaving
/// back whole through lc_clearGuestMinimizedForStaying.
- (void)lc_minimizeGuestForSwitcher {
    if (!self.isMaximized) return;
    // The hold decided cards: in still mode the still was
    // captured at the grab and the pause upgrades now; a
    // commit no grab preceded captures at this decision.
    [self lc_commitGuestMinimizedCaptureStill:YES];
    if (!lc_wantsLivePictureMode()) {
        [self lc_holdGuestBackgroundForSwitcherParkNow:YES];
    }
}

/// A cross-page close: the same commit, then still
/// mode's park in the same breath, for the same hold
/// before the cover hides -- the shrinking picture is a
/// standing copy the caller already holds (captured at
/// the grab, in still mode), or there is none and the
/// close is the system's.
- (void)lc_minimizeGuestHome {
    if (!self.isMaximized) return;
    [self lc_commitGuestMinimizedCaptureStill:YES];
    if (!lc_wantsLivePictureMode()) {
        [self lc_holdGuestBackgroundForSwitcherParkNow:YES];
    }
}

/// Presents a snapshot of this window through the system's zoom transition. The
/// system does all of the animating — the curve, the spring, the interactive
/// dismissal — out of and back into the icon, exactly as it does for the
/// Settings and app-source pages. Unanimated is the same presentation put up
/// under a window already full screen (the green dot, a promoted split partner,
/// a cancelled split picker), so those get the edge swipes too instead of a
/// full screen with no way home but the dots.
- (void)lc_openFullScreenWithZoomAnimated:(BOOL)animated {
    // Under a foreground hold from the entry, whichever
    // way this open ends -- zoom, plain or refused -- and
    // released 0.5s after the finish or the plain showing:
    // the guest redraws across the entrance, and a
    // background diff landing in that redraw is the flash
    // on reopen. The from-rect door's generation is
    // superseded by this one; a maximize landing's live
    // swap likewise supersedes its flight hold, extending
    // the cover over the adoption and finish.
    [self lc_takeOpenForegroundHold];
    // Every open door consumes the card tap's ask: a
    // bring that reached this door without the from-rect
    // one still spends its unanimated/card-gate flags
    // here, on this open, never a later one.
    if ([self lc_consumeNextZoomOpenFlags]) animated = NO;
    // Opening is coming back, whichever way it ends below — zoom,
    // plain, or refused: the minimized word a trip home left is
    // cleared first and the video it paused resumes, and still
    // mode's background hold and park come off with it -- the
    // foreground take above already superseded that hold and
    // unparked where it stood, so the clear below finds only
    // the word. Only with no
    // cover up or on its way: a second open landing mid-entrance
    // must not clear a word a close gesture just committed.
    if (!self.zoomSnapshotVC && !self.zoomPresenting) [self lc_clearGuestMinimizedForReopen];
    if (!self.isMaximized || self.zoomSnapshotVC || self.zoomPresenting) {
        if (!self.zoomSnapshotVC && !self.zoomPresenting) {
            [self updateLightsVisibility];
            self.view.hidden = NO;
            self.view.alpha = 1;
        }
        // No presentation will finish behind this return, so the
        // settled report is this return's own -- unless one is
        // still presenting, whose finish/dismissal/watchdog
        // reports instead. A settled cover standing here finished
        // in the past, exactly as in the from-rect door above.
        if (!self.zoomPresenting) {
            if (self.zoomSnapshotVC && self.lc_currentZoomFromCard) {
                [self lc_reportCardGateSettledForCover:self.zoomSnapshotVC
                                                reason:@"zoom cover already up (animated door)"];
            } else {
                [self lc_reportOpenStandingOrFailed:
                    self.zoomSnapshotVC ? @"zoom cover already up (animated door)"
                                        : @"not maximized, shown plain"];
            }
            [self lc_releaseOpenForegroundHoldAfterDelay:0.5];
        }
        // Still presenting: the finish releases the hold.
        return;
    }
    if (@available(iOS 18.0, *)) {
    } else {
        [self updateLightsVisibility];
        self.view.hidden = NO;
        self.view.alpha = 1;
        [self lc_reportOpenStandingOrFailed:@"pre-iOS 18, shown plain"];
        [self lc_releaseOpenForegroundHoldAfterDelay:0.5];
        return;
    }
    // The bottom swipe experiment's switch, read by its
    // defaults key (`LCBottomSwipeHome` in Swift), off
    // until turned on. It alone decides the two plain
    // doors below: with the experiment off, a Reduce
    // Motion or source-less maximized open shows plain
    // exactly as it always has, no cover rising over a
    // standing window; on, the cover rises unanimated
    // because it carries the bottom sensor and the
    // system-gesture deferral the swipe needs.
    BOOL bottomSwipeHome = [[NSUserDefaults standardUserDefaults]
        boolForKey:@"LCBottomSwipeHomeEnabled"];
    if (UIAccessibilityIsReduceMotionEnabled()) {
        if (!bottomSwipeHome) {
            // No zoom to drive and no picture to shrink: the window simply shows,
            // as it did before any of this, and the dots take it home.
            [self updateLightsVisibility];
            self.view.hidden = NO;
            self.view.alpha = 1;
            [self lc_reportOpenStandingOrFailed:@"Reduce Motion, shown plain"];
            [self lc_releaseOpenForegroundHoldAfterDelay:0.5];
            return;
        }
        animated = NO;
    }
    DecoratedAppSceneViewController *other = [self lc_otherZoomPresentedWindow];
    if (other) {
        // That app goes home without an animation, then this one opens on a
        // clean stage rather than from inside its picture.
        self.zoomPresenting = YES;
        __weak typeof(self) weakSelf = self;
        [other lc_dismissZoomAnimated:NO goesHome:YES completion:^{
            typeof(self) strongSelf = weakSelf;
            if (!strongSelf) return;
            strongSelf.zoomPresenting = NO;
            [strongSelf lc_openFullScreenWithZoomAnimated:animated];
        }];
        return;
    }
    UIWindow *window = self.view.window;
    // The real desktop icon, by item id, noted at tap time. No icon on
    // screen (search, a link, the dock's quick switch) or a cover already
    // up: the window simply shows, as before any of this, rather than a
    // zoom from nowhere or two covers tearing each other down -- unless
    // the bottom swipe experiment is on, where the cover still rises
    // unanimated with no zoom source named, carrying the bottom sensor
    // and deferral that swipe rides.
    NSString *sourceID = [[LCZoomCoverState shared] sourceIDForBundleId:self.appSceneVC.bundleId];
    if (!window || (!sourceID.length && !bottomSwipeHome)
            || [LCZoomCoverState shared].isCoverUp) {
        [self updateLightsVisibility];
        self.view.hidden = NO;
        self.view.alpha = 1;
        // Shown plain, and no finish is coming: standing read off
        // the glass (no window at all is the one failure here --
        // the stage was ready when this open was asked for, so a
        // window still out of every window is not coming back by
        // being asked again).
        [self lc_reportOpenStandingOrFailed:
            !window ? @"no window to stand in"
                    : (!sourceID.length ? @"no zoom source icon, shown plain"
                                        : @"another cover up, shown plain")];
        [self lc_releaseOpenForegroundHoldAfterDelay:0.5];
        return;
    }
    if (!sourceID.length) {
        // The experiment on and no source icon to zoom
        // from: unanimated cover, a live swap where the
        // window already stands on the glass, the standing
        // picture where it does not. The presentation
        // names no zoom source.
        animated = NO;
        sourceID = @"";
    }
    self.zoomWindowSize = window.bounds.size;

    // The zoom cover's picture and ground take over from
    // here; no entrance cover stands inside the window to
    // come down first or to be left over the guest when
    // the zoom picture sinks.

    BOOL liveSwap = !animated && !self.view.hidden;
    // What the system scales on an entrance: the last picture
    // taken when reopening from home, and the guest's own
    // launch screen on a cold launch, as iOS shows it -- and
    // where the guest has none of those, no picture at all:
    // the cover's opaque systemBackground ground stands, the
    // official ground, never a synthesised launch picture
    // and never a clear frame the desktop shows through.
    // A live swap is no entrance: the window already stands
    // full screen on the glass (the maximize landing, a
    // promoted partner), square at rest, and only the cover
    // is coming up under it for the edge swipes. It captures
    // nothing -- the capture's gate sample, snapshot and
    // clone sample were three remote reads on the landing
    // breath, and what they bought was a still (or, refused,
    // an old still or the plain ground) standing over the
    // live window for the runloops before adoption moved it
    // inside: the flash on maximizing again after a spell
    // small, a frame of picture that was not the live scene.
    // The cover carries no picture and its opaque
    // systemBackground ground (see
    // LCZoomSnapshotViewController); the live window is
    // adopted into it the moment it reaches a window, at the
    // same full-screen frame, over that ground. The cached tiers are
    // left exactly as they were: captures land at a
    // leaving's commit, never at an entrance.
    // A launch picture that misses every cache renders a
    // runloop into the entrance instead of in front of its
    // first frame (see lc_launchScreenPicture): the zoom
    // grows on the systemBackground ground and the picture stands on
    // the cover when it lands, where the entrance is still
    // growing and no still has taken its place.
    __block BOOL liveEntrance = NO;
    if (!liveSwap) {
        __weak typeof(self) weakEntranceSelf = self;
        self.lc_deferLaunchPictureRender = YES;
        self.lc_launchPictureLateBlock = ^(UIView *picture) {
            typeof(self) strongSelf = weakEntranceSelf;
            LCZoomSnapshotViewController *cover = strongSelf.zoomSnapshotVC;
            if (liveEntrance || !strongSelf || !strongSelf.zoomPresenting
                || strongSelf.zoomInteractionInFlight
                || !cover || cover.entranceWasLiveSwap
                || !cover.isSnapshotHidden) return;
            strongSelf.lc_lastCoverPictureWasLaunchScreen = YES;
            [cover updateSnapshot:picture isLaunchScreen:YES];
        };
    }
    UIView *snapshot = liveSwap ? nil : [self lc_cachedCoverPicture];
    // Live mode, guest alive (it has stood and left by a
    // commit; a cold window has not, and its launch
    // screen stands whole): no entrance still -- a
    // portal mirror of the guest stands as the cover's
    // picture over the live window adopted at
    // cover-in-window, the two surfaces the one picture
    // at two depths. No picture at all left the cover's
    // opaque system ground as the only surface under a
    // live window reparenting into the cover and
    // unhiding from alpha nought in that same breath:
    // a frame the remote layer had not composited in
    // its new home showed the ground whole inside the
    // growing cover. Either surface answering covers
    // the other's first frame; the finish sinks the
    // mirror exactly as it sinks a still. Where the
    // mirror cannot be stood the live window alone
    // answers, as before. The cached tier stands only
    // where the guest cannot be read live: cold, wiped,
    // or no scene at a usable size.
    if (!liveSwap && lc_wantsLivePictureMode()
        && [self lc_guestHasStood]
        && ![self lc_pictureWipeBlocked]
        && self.appSceneVC.view.bounds.size.width >= 8
        && self.appSceneVC.view.bounds.size.height >= 8) {
        liveEntrance = YES;
        UIView *content = self.appSceneVC.contentView;
        snapshot = content
            ? [HomeAppSwitcherCard makeLivePictureWithSource:content]
            : nil;
        LCNavLogF(@"[LCTime] zoomLiveEntrance portal=%@ contentInWindow=%@ viewAlpha=%.2f",
                  snapshot ? @"yes" : @"refused",
                  content.window ? @"yes" : @"no",
                  self.view.alpha);
    }
    self.lc_deferLaunchPictureRender = NO;
    self.lc_launchPictureLateBlock = nil;

    LCZoomSnapshotViewController *vc = [[LCZoomSnapshotViewController alloc]
        initWithSnapshotView:snapshot
              isLaunchScreen:(liveSwap || liveEntrance) ? NO
                                      : self.lc_lastCoverPictureWasLaunchScreen
                    liveSwap:liveSwap];
    __weak typeof(self) weakSelf = self;
    __weak LCZoomSnapshotViewController *weakVC = vc;
    vc.leftEdgeShouldClaim = ^BOOL { return [weakSelf lc_guestLeftEdgeShouldGoHome]; };
    // A close gesture plainly started across: the controls and
    // siblings step aside, but the live scene stays exactly
    // where it is for the system to scale. Live mode tells
    // the guest nothing -- under the finger it keeps playing;
    // still mode captures the still and pauses it deactivated
    // in that same breath.
    vc.onInteractionBegan = ^{ [weakSelf lc_beginZoomInteraction]; };
    vc.onInteractionCancelled = ^{ [weakSelf lc_resumeLiveAfterZoomCancel]; };
    // The release committed to leaving home: the decision
    // lands in that breath -- live mode's word posted, still
    // mode's pause upgraded to the background hold, its park
    // deferred past the shrink -- while the shrink still has
    // the live window to scale. Hiding the shell and parking
    // wait for cleanup.
    vc.onInteractionCommitted = ^{
        [weakSelf lc_commitGuestMinimizedCaptureStill:YES];
    };
    // The cover reached a window: adopt the live window into
    // it now, unhidden over the opaque ground and under the
    // entrance picture, so the guest renders while the zoom
    // grows instead of its first frame queueing behind the
    // landing. Only this cover, still standing.
    vc.onCoverInWindow = ^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf || strongSelf.zoomSnapshotVC != weakVC) return;
        LCNavLogF(@"[LCNav] timing coverInWindow liveSwap=%@ hostInWindow=%@",
                  weakVC.entranceWasLiveSwap ? @"yes" : @"no",
                  [MultitaskDockManager shared].windowHostingView.window
                      ? @"yes" : @"no");
        LCNavLogF(@"[LCTime] coverInWindow adoptBegin viewAlpha=%.2f hidden=%@ lightsAlpha=%.2f lightsHidden=%@", strongSelf.view.alpha, strongSelf.view.hidden ? @"yes" : @"no", strongSelf.lightsView.alpha, strongSelf.lightsView.hidden ? @"yes" : @"no");
        [strongSelf lc_adoptIntoZoomPresentation];
        LCNavLogF(@"[LCTime] coverInWindow adoptEnd parentIsCover=%@ viewInWindow=%@", strongSelf.parentViewController == weakVC ? @"yes" : @"no", strongSelf.view.window ? @"yes" : @"no");
        strongSelf.view.hidden = NO;
        strongSelf.view.alpha = 1;
        [weakVC keepLiveWindowUnderSnapshot:strongSelf.view];
        // The capsule over the picture from this first
        // frame of the entrance, resident as in a small
        // window; the finish returns it as the picture
        // sinks.
        [strongSelf lc_raiseLightsOverEntrancePicture:weakVC];
    };
    // No still-did-hide report to answer: the finish sinks
    // the picture directly, and its leaving then changes
    // nothing visible.
    vc.onDismissed = ^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf || strongSelf.zoomSnapshotVC != weakVC) return;
        strongSelf.zoomSnapshotVC = nil;
        [strongSelf lc_cleanupZoomGoesHome:YES];
        // The hand took this presentation home before (or instead
        // of) its finish: an open still waiting on it has ended
        // without the window standing, and is told so here --
        // the deferred-finish-under-a-gesture path lands exactly
        // here when the gesture dismisses rather than springs
        // back.
        [strongSelf lc_reportOpenSettled:NO
                                  reason:@"zoom cover dismissed by hand"];
    };

    vc.onPresented = ^{ [weakSelf lc_finishZoomPresentation:weakVC]; };
    self.zoomSnapshotVC = vc;
    LCZoomPresentedWindow = self;
    self.zoomPresenting = YES;
    if (!self.zoomCountedInManager) {
        self.zoomCountedInManager = YES;
        [MultitaskDockManager shared].zoomPresentationCount++;
    }
    [self lc_installZoomEdgeStrips];
    // The strips' tint clear for the entrance: the live window
    // stands unhidden inside the cover from cover-in-window
    // on, and a tinted band scaling with the picture is no
    // part of the app. The finish restores it with the live
    // parts; a spring-back restores it in its own path.
    [vc setEdgeSensorTintVisible:NO];
    // A window already full screen and showing (the green dot, a promoted
    // partner, a cancelled split picker) is not opening — only its cover
    // is. Hiding it, adopting it into a controller not yet in any window
    // and waiting for SwiftUI to put that cover up took the guest out of
    // the window across runloops with its view hidden, and UIKit answered
    // with a background diff: the screen flashed and a playing video
    // paused. So the live window stays exactly where and as it is;
    // the opaque cover goes up over it unanimated and adopts it
    // the moment it reaches a window (onCoverInWindow above),
    // at the same full-screen frame. Siblings stay too: a full-screen
    // cover takes the stage out of the window anyway, a close gesture
    // hides them itself, and the finish has nothing to restore. The
    // strips are already in, as they must be — the mirror knows a guest
    // cover by them from viewWillAppear on, and its gate is shut until
    // the cover settles.
    // A live swap's finish waits for the cover's own presented
    // report (appearance or coordinator completion), like every
    // other entrance: the adoption already landed when the
    // cover reached a window, and the finish -- picture sinking,
    // settled report -- still waits for the cover's own word.
    // A report that went missing whole is the one watchdog's
    // to answer, below.
    LCNavLogF(@"[LCNav] zoom open animated=%@ liveSwap=%@", animated ? @"yes" : @"no", liveSwap ? @"yes" : @"no");
    if (!liveSwap) {
        [self lc_hideSiblingsForZoom];
        // Alpha 0, never hidden: the scene controller and its
        // hosting view stay in the hierarchy the whole time, as
        // official LiveContainer's window does, so the remote
        // layer never leaves the window and never has to
        // re-composite from nothing on reopen. The opaque cover
        // is what shows; onCoverInWindow restores alpha inside
        // it, under the growing picture, and the guest renders
        // while the zoom grows.
        // No adoption before that moment: adopting into a
        // cover already in a window is the containment shape
        // the finish always used, only earlier. The write
        // itself, in this same breath before the cover is
        // asked to rise: without it the window -- capsule
        // expanded at its maximized place -- stood whole
        // on the stage for the frames before the cover
        // covered it, the traffic-lights flash on a
        // maximized open. Every way out restores alpha 1:
        // onCoverInWindow under the picture, the finish,
        // the cancel's resume, and cleanup on dismissal,
        // refusal and the watchdog alike; hidden is never
        // written here, so no path can strand it invisible
        // behind a hidden flag this door set.
        self.view.alpha = 0;
    }
    // The open's standing hold, taken at the door, stands
    // over this present, the adoption and the finish; the
    // finish releases it (cleanup on a trip home sooner).
    LCNavLogF(@"[LCTime] coverPresent request animated=%@ liveSwap=%@ viewAlpha=%.2f lightsAlpha=%.2f lightsHidden=%@ lightsFrame=%@", animated ? @"yes" : @"no", liveSwap ? @"yes" : @"no", self.view.alpha, self.lightsView.alpha, self.lightsView.hidden ? @"yes" : @"no", NSStringFromCGRect(self.lightsView.frame));
    if (![[LCZoomCoverState shared] presentController:vc sourceID:sourceID
                                             animated:animated
                                             cardGate:self.lc_currentZoomFromCard]) {
        // The cover refused (another landed first): tear this down and
        // simply show the window, never strand it adopted and hidden.
        self.zoomSnapshotVC = nil;
        [self lc_cleanupZoomGoesHome:NO];
        // Cleanup stood the window back on the stage plain; that
        // standing (or its absence) is the settled report.
        [self lc_reportOpenStandingOrFailed:@"zoom cover refused, shown plain"];
        [self lc_releaseOpenForegroundHoldAfterDelay:0.5];
        LCNavLogF(@"[LCTime] coverPresent refused");
        return;
    }
    LCNavLogF(@"[LCTime] coverPresent accepted");
    // A presentation whose completion never lands must not wedge this
    // window: `zoomPresenting` stuck on refuses every later open, which
    // on device is an icon that takes tap after tap and does nothing.
    // Seconds after any real entrance, still presenting means either the
    // picture never reached a window — tear it down and simply show the
    // window, as every other unsound presentation here does — or it is
    // up and only the completion went missing, so finish the open.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(LCZoomPresentationWatchdogDelay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        LCZoomSnapshotViewController *presented = weakVC;
        if (!strongSelf || !presented || strongSelf.zoomSnapshotVC != presented || !strongSelf.zoomPresenting) return;
        if (presented.view.window) {
            [strongSelf lc_finishZoomPresentation:presented];
            return;
        }
        strongSelf.zoomSnapshotVC = nil;
        [presented dismissZoomAnimated:NO completion:^{
            [strongSelf lc_cleanupZoomGoesHome:NO];
            // The presentation never landed and the window stands
            // plain instead: the watchdog is this open's last
            // signal, and it reports like every other ending.
            [strongSelf lc_reportOpenStandingOrFailed:
                @"zoom presentation watchdog, shown plain"];
            [strongSelf lc_releaseOpenForegroundHoldAfterDelay:0.5];
        }];
    });
}

/// The entrance is over (or its completion went missing and the timeout
/// above found the picture up): the live window stands under the
/// picture, which sinks once the guest's real frame arrives.
/// Idempotent by the callers' `zoomPresenting` checks and by
/// clearing it first here.
- (void)lc_finishZoomPresentation:(LCZoomSnapshotViewController *)vc {
    LCNavLogF(@"[LCTime] zoomFinish call presenting=%@ interaction=%@ coverStanding=%@ viewAlpha=%.2f lightsAlpha=%.2f lightsHidden=%@", self.zoomPresenting ? @"yes" : @"no", self.zoomInteractionInFlight ? @"yes" : @"no", self.zoomSnapshotVC == vc && vc ? @"yes" : @"no", self.view.alpha, self.lightsView.alpha, self.lightsView.hidden ? @"yes" : @"no");
    // Once only: a real completion landing after the timeout already
    // finished the open must not restore the live scene over a close
    // gesture the user has since begun.
    if (!self.zoomPresenting) return;
    if (self.zoomInteractionInFlight) {
        // The entrance landed under a swipe that interrupted it (or
        // a timeout found it up mid-gesture): showing the live scene
        // now would put a remote layer into the system's dismissal
        // and restore the window under the finger. The spring-back
        // runs this finish; a dismissal cleans up instead.
        self.zoomFinishPending = YES;
        LCNavLogF(@"[LCTime] zoomFinish deferredInteraction");
        return;
    }
    if (self.zoomSnapshotVC && self.zoomSnapshotVC != vc) {
        // A stale cover's report (a watchdog/onPresented
        // of a presentation already superseded): the cover standing
        // now is still presenting, and clearing `zoomPresenting`
        // here would make its own finish an early return above --
        // the settled signal lost whole, the exact hole a deadline
        // retry used to paper over. Touch nothing; the standing
        // cover's finish, dismissal or watchdog reports.
        LCNavLogF(@"[LCNav] zoom finish from a stale cover ignored; standing cover still presenting");
        return;
    }
    self.zoomPresenting = NO;
    if (self.zoomSnapshotVC != vc || !vc) {
        // The presentation is gone under its own finish (dismissed
        // between the report and here): siblings back, and the
        // settled report read off the glass as it stands.
        [self lc_restoreSiblingsAfterZoom];
        self.view.alpha = 1;
        [self lc_reportOpenStandingOrFailed:@"zoom presentation gone at its finish"];
        [self lc_releaseOpenForegroundHoldAfterDelay:0.5];
        return;
    }
    // The adoption, already landed when the cover reached a
    // window; this call is the idempotent safety for a cover
    // whose probe never fired. It lands before
    // the settled report below: that report's pan scan used to run
    // while the window was still on the stage, cache whatever part
    // of the system's dismissal existed then, and stand for every
    // later scan — the dismissal the adoption provoked was never
    // suppressed, and a left swipe had two drivers.
    LCNavLogF(@"[LCNav] timing finish liveSwap=%@ hostInWindow=%@",
              vc.entranceWasLiveSwap ? @"yes" : @"no",
              [MultitaskDockManager shared].windowHostingView.window
                  ? @"yes" : @"no");
    [self lc_adoptIntoZoomPresentation];
    [self lc_restoreSiblingsAfterZoom];
    // The capsule was built with the window and stood under
    // the cover's picture through the entrance, glass already
    // composited; the landing only sinks the picture.
    [self lc_restoreLiveParts];
    self.view.hidden = NO;
    self.view.alpha = 1;
    // The entrance picture sinks at the finish: the
    // picture stood the whole entrance while the guest
    // rendered under it, and no host-side probe can judge
    // the guest frame -- copying the remote scene in the
    // host reads black (the card black-picture root), so
    // the old probe answered notReal every frame and the
    // sink always waited out its 0.5s deadline, standing
    // a frozen picture over a live app (the stop-then-
    // start on every open and swap landing).
    [self lc_sinkCoverPictureAtZoomFinish:vc];
    // The picture sunk, the capsule returns into the
    // window it rode over the entrance from -- same
    // frame, same alpha, no showing step at the landing.
    [self lc_returnLightsToWindow];
    // Standing full screen and live again: a guest still wanting
    // landscape (a player left open across a trip home) gets its
    // host turn re-issued -- the cleanup on the way home undid
    // the last one, and no fresh diff names the ask again.
    [self lc_reapplyGuestOrientationIfNeeded];
    // No strip layout here: `lc_restoreLiveParts` above
    // already laid them out at this size.
    [self lc_applyLeftEdgeStripVisibility];
    // The entrance is over by whichever report landed here, so the edge
    // driver comes off its transition gate even when viewDidAppear was
    // the report that went missing — now that the hierarchy the scan
    // reads is the finished one.
    [vc notePresentationSettled];
    [self refreshSplitDivider];
    [[MultitaskDockManager shared] updateStatusBarFix];
    // Whoever waited on this finish -- the switcher's grown
    // card above all -- is told now the live window stands.
    // A card gate is told only once this cover's own
    // dismissal interaction stands attached to its driver:
    // settled before that handed the hand a live app whose
    // first edge swipe had no dismissal of its own to
    // drive, and the scan then found whatever dismissal
    // the previous presentation left. The attach itself
    // says so (`onDismissalAttached`); a touch-down scan
    // that lands it says so too. No clock stands here.
    [self lc_reportCardGateSettledForCover:vc
                                    reason:@"zoom presentation finished"];
    // The one landing scan, armed here for every open that
    // did not already arm it at the card gate above.
    if (!self.lc_openSettledDeferredForDismissal) {
        [self lc_scheduleCoverLandingScanForCover:vc];
    }
    // The entrance landed whole under the hold; it lifts
    // half a second past the finish, over the sink and
    // whatever diff the landing queued behind it.
    [self lc_releaseOpenForegroundHoldAfterDelay:0.5];
}

- (void)lc_hideSiblingsForZoom {
    if (self.zoomHiddenSiblings) return;
    NSMutableArray<UIView *> *hidden = [NSMutableArray array];
    for (UIView *sibling in [MultitaskDockManager shared].windowHostingView.subviews) {
        if (sibling != self.view && !sibling.hidden) {
            sibling.hidden = YES;
            [hidden addObject:sibling];
        }
    }
    self.zoomHiddenSiblings = hidden;
}

- (void)lc_restoreSiblingsAfterZoom {
    for (UIView *sibling in self.zoomHiddenSiblings) {
        // Still in the host only: a window closed meanwhile stays gone.
        if (sibling.superview) sibling.hidden = NO;
    }
    self.zoomHiddenSiblings = nil;
}

/// A close gesture has the finger (armed on intent, before the
/// system's began, so nothing here lands in the event the system
/// anchors its dismissal on -- the first-swipe jump): the controls
/// and siblings step aside. Live mode tells the guest nothing --
/// video and audio keep playing under the finger, and only a
/// commit's minimized word stops the video. Still mode, a
/// maximized window only, captures the one still first and
/// then pauses the guest deactivated under it (background
/// where no real deactivation value was ever observed), the
/// #267 grab whole; a spring-back lifts the pause and pins
/// foreground, a decision upgrades it to the background hold.
/// Either mode the live scene is never hidden and no still is
/// swapped in over it: the system scales the cover with the
/// remote layer standing in it, paused frame and all, exactly
/// as it scales Settings' own views -- the captured still is
/// for the cards and the reopen, not for the follow. The
/// entrance picture, if it still stands over the live window
/// inside its first frames, hides here where nothing can see
/// it go, so no stale frame shows through a transparent
/// region of the guest while it scales. The strips stay in
/// the container carrying the touch -- hiding one would
/// cancel it -- but their tint goes clear, so no band scales
/// along with the cover.
- (void)lc_beginZoomInteraction {
    BOOL liveMode = lc_wantsLivePictureMode();
    LCNavLogF(@"[LCTime] zoomInteraction began mode=%@ presenting=%@ lightsAlpha=%.2f lightsHidden=%@", liveMode ? @"live" : @"still", self.zoomPresenting ? @"yes" : @"no", self.lightsView.alpha, self.lightsView.hidden ? @"yes" : @"no");
    if (!self.zoomSnapshotVC) return;
    self.zoomInteractionInFlight = YES;
    if (!liveMode && self.isMaximized
            && !self.lc_pauseHoldGeneration
            && !self.lc_pauseHoldIsBackground
            && !self.lc_backgroundHoldStanding) {
        // The picture first, the pause under it: captured
        // while the scene still stands in its window
        // drawing, before any hold can freeze a later
        // frame over the one the finger found. A second
        // grab over a pause already standing captures
        // nothing -- the still of this leaving stands.
        [self lc_captureZoomSnapshot];
        [self lc_pauseGuestForZoomInteraction];
    }
    // Not mid-entrance: there the picture is the screen being
    // scaled and the live window renders under it.
    if (!self.zoomPresenting) {
        [self.zoomSnapshotVC setSnapshotHidden:YES];
    }
    [self.zoomSnapshotVC setEdgeSensorTintVisible:NO];
    [self lc_hideSiblingsForZoom];
    // The lights are not hidden here: they stand inside
    // this window inside the cover, so the system's
    // scaling carries them with the picture whole --
    // hiding them at intent was the lights vanishing
    // the moment a swipe started and reappearing at
    // the spring-back's restore. Their standing state
    // is whatever the entrance left: resident over the
    // entrance picture mid-entrance (raised there at
    // cover-in-window), shown whole after it,
    // landscape-suppressed where that rule stands.
    // Nothing here touches their interaction either:
    // an entrance edge touch is claimed by place on
    // the window, lights under the finger or not, and
    // a settled strip touch never routes through them.
    self.topStripView.hidden = YES;
    self.tapOutsideScrim.hidden = YES;
}

- (void)lc_resumeLiveAfterZoomCancel {
    LCNavLogF(@"[LCTime] zoomInteraction cancelled mode=%@ presenting=%@ finishPending=%@", lc_wantsLivePictureMode() ? @"live" : @"still", self.zoomPresenting ? @"yes" : @"no", self.zoomFinishPending ? @"yes" : @"no");
    self.zoomInteractionInFlight = NO;
    if (!self.zoomSnapshotVC) {
        // No cover stands: the window stays as it stands,
        // and an entrance alpha 0 no cover restored comes
        // back whole here rather than stranding it.
        self.view.alpha = 1;
        [self lc_clearGuestMinimizedForStaying];
        return;
    }
    if (self.zoomFinishPending) {
        // The entrance landed under this gesture; its deferred
        // finish is the whole restore — live window, settled report,
        // prewarm — in the order an uninterrupted opening runs it.
        self.zoomFinishPending = NO;
        [self lc_clearGuestMinimizedForStaying];
        [self lc_finishZoomPresentation:self.zoomSnapshotVC];
        return;
    }
    if (self.zoomPresenting) {
        // Sprung back while the entrance is still growing: the
        // picture stays over the live window rendering under it,
        // exactly as the opening had them. The finish sinks the
        // picture when the entrance lands. The strips' tint
        // stays clear for that finish to inherit.
        [self lc_clearGuestMinimizedForStaying];
        return;
    }
    [self lc_restoreSiblingsAfterZoom];
    [self lc_restoreLiveParts];
    self.view.hidden = NO;
    self.view.alpha = 1;
    [self lc_adoptIntoZoomPresentation];
    // Whatever the guest published under the finger applies now.
    [self lc_applyLeftEdgeStripVisibility];
    // No status-bar fix re-ask here: the front app and
    // its maximised state never changed under the finger,
    // so the claim standing from the entrance is already
    // the right one. Re-asking read the front window off
    // siblings this same restore had just unhidden, and
    // a flip there landed a bar change on top of the
    // system's own status-bar restore at the landing --
    // the claim in the log right after the rebound. The
    // entrance finish and the cleanup home still ask,
    // where the front app really does change.
    // Ordinarily nothing was ever sent, and this does
    // nothing. A release that committed and then sprang back
    // anyway takes its minimize back here, video resumed
    // over the live window that never left the glass.
    [self lc_clearGuestMinimizedForStaying];
}

/// The smallest foreground hold over a reparent breath
/// (adoption into the cover, the down-swap's return to
/// the stage): the guest scene is told foreground, no
/// deactivation reasons, before the window leaves its
/// parent and again the moment it lands in the new one,
/// and our own scene updates stand ignored between the
/// two. The breath itself -- view out of one hierarchy,
/// into another, a hosting controller watching appearance
/// -- is what earned the guest a background diff and the
/// flash that came with it: resign, a white or black
/// frame, become active again, all for a window that
/// never left the glass. The hold writes through the
/// scene directly, the same door
/// `setBackgroundNotificationEnabled:` writes its
/// foreground through, because the wrapper above it
/// never reaches the scene on the hosting path. Returns
/// the ignore flag as it stood, for the release to
/// restore whole (picture in picture's standing ignore
/// is not this hold's to clear). Synchronous breath,
/// synchronous release: nothing is left standing.
/// The standing hold's mounts: taken before a move that
/// earns the guest a background diff (the
/// down-swap cleanup, a maximize/restore/snap flight),
/// released by generation a beat after it lands, so the
/// hosting controller's answering diff -- whenever in
/// that beat it lands -- is forced back inside its own
/// update. A newer mount supersedes: its generation is
/// the standing one and a stale release answers nothing.
- (NSUInteger)lc_takeStandingForegroundHold {
    // Still mode's pause or background hold standing under
    // this take is superseded whole, in this breath: the
    // flags clear so no later door -- a reopen's clear, a
    // spring-back's resume -- lifts this newer foreground
    // hold by mistake, the commit it belonged to goes with
    // it, and the parked scene stands back in the shell
    // unhidden before the take pushes foreground, so the
    // appearance unparking earns lands under the old hold
    // and the foreground write follows it in the same
    // turn. Every caller taking this hold is placing the
    // window on the glass or keeping it there -- an open,
    // a dock restore, a snap into a half, a down-swap
    // staying -- so superseding is the way back, never a
    // wake of a window staying home. The quarantine is
    // untouched: it hides cover and siblings by view, and
    // the scene unparks inside the shell, wherever the
    // shell stands.
    BOOL supersededStillHold = self.lc_pauseHoldGeneration
        || self.lc_pauseHoldIsBackground
        || self.lc_backgroundHoldStanding;
    if (supersededStillHold) {
        self.lc_pauseHoldGeneration = 0;
        self.lc_pauseHoldIsBackground = NO;
        self.lc_backgroundHoldStanding = NO;
        self.lc_stillParkDeferred = NO;
        self.lc_commitStanding = NO;
        [self lc_unparkSceneVC];
        self.appSceneVC.view.hidden = NO;
    }
    NSUInteger generation = LCSceneHoldForeground(self.appSceneVC.presenter.scene);
    LCNavLogF(@"[LCTime] hold take mode=%@ generation=%lu supersededStillHold=%@", lc_wantsLivePictureMode() ? @"live" : @"still", (unsigned long)generation, supersededStillHold ? @"yes" : @"no");
    return generation;
}

/// The open's own mount: one generation stored on the
/// window, taken at the open door, released after the
/// finish. A second open door over the first (from-rect
/// into animated, a maximize landing's live swap over its
/// own flight hold) takes the next generation and the
/// stored word follows it, so the release that lands is
/// always the standing one's.
- (void)lc_takeOpenForegroundHold {
    self.lc_openHoldGeneration = [self lc_takeStandingForegroundHold];
}

- (void)lc_releaseOpenForegroundHoldAfterDelay:(NSTimeInterval)delay {
    NSUInteger generation = self.lc_openHoldGeneration;
    self.lc_openHoldGeneration = 0;
    [self lc_releaseStandingForegroundHold:generation afterDelay:delay];
}

- (void)lc_releaseStandingForegroundHold:(NSUInteger)generation
                              afterDelay:(NSTimeInterval)delay {
    LCNavLogF(@"[LCTime] hold releaseScheduled generation=%lu delay=%.2f", (unsigned long)generation, delay);
    if (!generation) return;
    FBScene *scene = self.appSceneVC.presenter.scene;
    if (!scene) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                 (int64_t)(delay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        LCNavLogF(@"[LCTime] hold releaseNow generation=%lu", (unsigned long)generation);
        LCSceneReleaseForegroundHold(scene, generation);
    });
}

- (BOOL)lc_beginSceneForegroundHold {
    LCNavLogF(@"[LCTime] syncHold begin");
    BOOL wasIgnoring = self.appSceneVC.shouldIgnoreSceneUpdates;
    self.appSceneVC.shouldIgnoreSceneUpdates = YES;
    [self lc_writeSceneForeground];
    return wasIgnoring;
}

- (void)lc_endSceneForegroundHold:(BOOL)wasIgnoring {
    LCNavLogF(@"[LCTime] syncHold end");
    // Re-asserted after the landing, so a background diff
    // the breath queued is overwritten by the foreground
    // the window actually stands in, in the same turn.
    [self lc_writeSceneForeground];
    self.appSceneVC.shouldIgnoreSceneUpdates = wasIgnoring;
}

- (void)lc_writeSceneForeground {
    // The #14 pin, kept as a reassert of the standing
    // hold: the hold's doors already force every update,
    // and this asks whether the scene as committed agrees
    // after the move, writing it back in the same turn if
    // the hosting controller flipped it after its block.
    LCSceneReassertForegroundHold(self.appSceneVC.presenter.scene);
}

/// The live window has to sit above the snapshot the system is presenting,
/// and the only legal place above a presented controller's picture is inside
/// that controller. Moving the whole window host into the UIWindow instead —
/// the first version — crashed on device the moment a maximized app opened:
/// every window in the host is a child of the SwiftUI root controller, and a
/// child controller's view may not live outside its parent's hierarchy
/// ("should have parent view controller:(null) but actual parent is
/// UIHostingController"). So this one window changes parents properly —
/// willMove, view out, removeFromParent, addChild, view in, didMove — and
/// changes back in lc_returnToStageFromZoom when the presentation comes down,
/// whichever way it comes down. The guest's remote layer is never touched;
/// only its container's parent changes. Idempotent: the open completion and
/// a cancelled gesture call it again just to re-front the window.
- (void)lc_adoptIntoZoomPresentation {
    LCZoomSnapshotViewController *vc = self.zoomSnapshotVC;
    LCNavLogF(@"[LCTime] adoption call cover=%@ parent=%@ presenting=%@", vc ? @"yes" : @"no", NSStringFromClass(self.parentViewController.class), self.zoomPresenting ? @"yes" : @"no");
    if (!vc) return;
    if (self.parentViewController == vc) {
        // Already this cover's child; its view back inside it too if
        // anything took the view out on its own (an exit path removes
        // the view and leaves the containment standing).
        if (self.view.superview != vc.view) {
            BOOL hold = [self lc_beginSceneForegroundHold];
            [self.view removeFromSuperview];
            if (!CGRectIsEmpty(vc.view.bounds)) self.view.frame = vc.view.bounds;
            [vc.view addSubview:self.view];
            [self lc_endSceneForegroundHold:hold];
            if (self.zoomPresenting) {
                [vc keepLiveWindowUnderSnapshot:self.view];
                [self lc_raiseLightsOverEntrancePicture:vc];
            }
        } else if (self.zoomPresenting) {
            // Entrance still growing: the live window renders
            // under the picture, never over it; the capsule
            // stands over the picture whole.
            [vc keepLiveWindowUnderSnapshot:self.view];
            [self lc_raiseLightsOverEntrancePicture:vc];
        } else if (vc.view.subviews.lastObject == self.view) {
            // Already standing exactly where adoption puts
            // it -- every spring-back lands here. Re-fronting
            // it anyway reordered the layer tree in the
            // landing transaction for no change of place.
            self.appSceneVC.delegate = self;
            return;
        } else {
            [vc.view bringSubviewToFront:self.view];
        }
        self.appSceneVC.delegate = self;
        return;
    }
    // Only a real stage is remembered as the stage. A window reopened
    // while its last cover's teardown was still in flight is adopted
    // straight out of that old snapshot controller, and recording
    // *it* here is the red-dot crash: the return below then made the
    // window the old snapshot's child again and put its view in the
    // SwiftUI root's host -- "child view controller should have
    // parent view controller:<UIHostingController> but actual parent
    // is:<LCZoomSnapshotViewController>". Out of a cover, whatever
    // stage was remembered before it stands.
    UIViewController *parent = self.parentViewController;
    if (parent && ![parent isKindOfClass:LCZoomSnapshotViewController.class]) {
        self.zoomStageParent = parent;
    }
    // The reparent breath under the foreground hold: the
    // guest is told nothing about a move that never took
    // it off the glass.
    BOOL hold = [self lc_beginSceneForegroundHold];
    [self lc_detachFromParentViewController];
    if (self.parentViewController) {
        [self lc_endSceneForegroundHold:hold];
        return; // never addChild over a standing parent
    }
    [vc addChildViewController:self];
    if (!CGRectIsEmpty(vc.view.bounds)) self.view.frame = vc.view.bounds;
    self.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [vc.view addSubview:self.view];
    if (self.zoomPresenting) {
        // Entrance: under the picture, over the opaque ground,
        // rendering while the zoom grows. The finish sinks
        // the picture directly. The capsule over it whole.
        [vc keepLiveWindowUnderSnapshot:self.view];
        [self lc_raiseLightsOverEntrancePicture:vc];
    }
    [self didMoveToParentViewController:vc];
    // Released only after didMove: appearance callbacks
    // inside it are part of the breath the hold covers.
    [self lc_endSceneForegroundHold:hold];
    // Leaving a window for an instant clears the scene delegate (its way out
    // of a retain cycle when a window really closes); this window never left
    // the stage, so it goes straight back.
    self.appSceneVC.delegate = self;
    LCNavLogF(@"[LCNav] timing adoption coverInWindow=%@ hostInWindow=%@",
              vc.view.window ? @"yes" : @"no",
              [MultitaskDockManager shared].windowHostingView.window
                  ? @"yes" : @"no");
}

/// Out of whatever parent stands, in containment's one legal order --
/// willMove to nil, the view out, removeFromParent -- and nothing is
/// added anywhere until this has run. Idempotent: no parent only takes
/// the view out, and a second call does nothing at all.
- (void)lc_detachFromParentViewController {
    if (self.parentViewController) {
        [self willMoveToParentViewController:nil];
        [self.view removeFromSuperview];
        [self removeFromParentViewController];
    } else {
        [self.view removeFromSuperview];
    }
}

/// The nearest controller above a view -- the only parent UIKit accepts
/// for a child whose view lands in that view.
- (UIViewController *)lc_viewControllerOwningView:(UIView *)view {
    for (UIResponder *responder = view.nextResponder; responder; responder = responder.nextResponder) {
        if ([responder isKindOfClass:UIViewController.class]) return (UIViewController *)responder;
    }
    return nil;
}

/// Who a window standing in the host must be the child of: the host's
/// own owner read off the hierarchy as it is now (the SwiftUI root,
/// in or out of the window -- a full-screen cover takes the root's
/// view out of the window, not the host out of the root), and only
/// with the host owned by nobody the stage remembered at adoption.
/// A zoom snapshot controller is never the answer, remembered or
/// read: that answer is what crashed.
- (UIViewController *)lc_stageViewControllerForHost:(UIView *)host {
    UIViewController *owner = [self lc_viewControllerOwningView:host];
    if (owner && owner != self && ![owner isKindOfClass:LCZoomSnapshotViewController.class]) {
        return owner;
    }
    UIViewController *saved = self.zoomStageParent;
    if (saved && saved != self && ![saved isKindOfClass:LCZoomSnapshotViewController.class]) {
        return saved;
    }
    return nil;
}

/// The presentation is gone: this window goes back to the Home Screen
/// controller and the window host, by the same containment steps. A window
/// whose app exited while presented had its view taken off the stage already
/// (appSceneVCAppDidExit:) — it is only detached from the snapshot, never
/// put back on a stage it left.
///
/// Every state a teardown can actually find, not just the tidy one,
/// and idempotent over all of them: already the stage's child in the
/// host is a no-op (a cover that never adopted, a second cleanup);
/// a cover's child, a stray view in a cover under some other parent,
/// a view in the host under the wrong parent -- each is formally
/// detached whole first (lc_detachFromParentViewController) and only
/// then made the stage's child and put in the host, the stage being
/// the host's own owner rather than a remembered name that can be a
/// snapshot controller (see lc_adoptIntoZoomPresentation for how it
/// once was, and the crash that followed on the red dot).
- (void)lc_returnToStageFromZoom {
    if (LCZoomPresentedWindow == self) LCZoomPresentedWindow = nil;
    UIView *host = [MultitaskDockManager shared].windowHostingView;
    BOOL parentIsCover = [self.parentViewController isKindOfClass:LCZoomSnapshotViewController.class];
    if (!self.view.superview) {
        // The app exited while presented and its view was taken off
        // already: out of the snapshot, never back on a stage it left.
        if (parentIsCover) [self lc_detachFromParentViewController];
        self.zoomStageParent = nil;
        return;
    }
    UIViewController *stage = [self lc_stageViewControllerForHost:host];
    if (!stage) {
        // Nowhere legal to land: a cover's child is detached rather
        // than left to crash a later add, anything else stands as is.
        if (parentIsCover) [self lc_detachFromParentViewController];
        self.zoomStageParent = nil;
        return;
    }
    if (self.parentViewController == stage && self.view.superview == host) {
        self.zoomStageParent = nil;
        return;
    }
    // The down-swap's reparent breath under the foreground
    // hold, as adoption's: staying visible (a small
    // window, a half, picture in picture) the guest never
    // leaves the glass and is told nothing. Going home
    // stands hidden by here and takes no hold -- live
    // mode's minimized word, or still mode's background
    // hold over an empty parked shell, is the truth and
    // no foreground write may fight it.
    BOOL holdStanding = parentIsCover && !self.view.hidden;
    BOOL hold = holdStanding ? [self lc_beginSceneForegroundHold] : NO;
    [self lc_detachFromParentViewController];
    self.zoomStageParent = nil;
    if (self.parentViewController) {
        if (holdStanding) [self lc_endSceneForegroundHold:hold];
        // The detachment did not take; adding a child or its view
        // anywhere from here is the crash itself, so nothing is added.
        LCNavLogF(@"[LCNav] zoom return: window still parented after detach, left detached");
        return;
    }
    // The host must stand inside the stage's hierarchy before
    // a child of the stage is put in it; a host left outside
    // the root is the parent-mismatch shape itself. The host
    // is a plain view, so moving it back is legal, and the
    // delegates a trip out of the window cleared go back on.
    BOOL hostInStage = NO;
    for (UIView *ancestor = host; ancestor; ancestor = ancestor.superview) {
        if (ancestor == stage.view) { hostInStage = YES; break; }
    }
    if (!hostInStage) {
        [stage.view addSubview:host];
        [[MultitaskDockManager shared] lc_restoreSceneDelegates];
    }
    self.view.autoresizingMask = UIViewAutoresizingNone;
    [stage addChildViewController:self];
    if (self.isMaximized && !CGRectIsEmpty(host.bounds)) self.view.frame = host.bounds;
    [host addSubview:self.view];
    [self didMoveToParentViewController:stage];
    self.appSceneVC.delegate = self;
    if (holdStanding) [self lc_endSceneForegroundHold:hold];
}

/// The one way a zoom presentation comes down by code. `goesHome` leaves the
/// stage (yellow dot, another app opening): the commit lands
/// here -- live mode's minimized word posted and nothing
/// captured, still mode's background hold taken with its
/// park deferred past any shrink still scaling the live
/// layer -- and cleanup hides the shell whole and lands
/// the park.
/// Otherwise the caller places the window — a small window, a
/// half, picture in picture — from the completion, with the
/// presentation, strips and source already gone, and no
/// minimize is ever sent: that window never leaves and keeps
/// playing, uncovered, and a still-mode pause a grab took
/// is lifted by cleanup's staying door. No resign word, no
/// ack wait, no queue: a code leaving goes now.
- (void)lc_dismissZoomAnimated:(BOOL)animated goesHome:(BOOL)goesHome completion:(void (^)(void))completion {
    BOOL liveMode = lc_wantsLivePictureMode();
    LCNavLogF(@"[LCTime] coverDismiss call mode=%@ animated=%@ goesHome=%@ cover=%@ lightsAlpha=%.2f lightsHidden=%@", liveMode ? @"live" : @"still", animated ? @"yes" : @"no", goesHome ? @"yes" : @"no", self.zoomSnapshotVC ? @"yes" : @"no", self.lightsView.alpha, self.lightsView.hidden ? @"yes" : @"no");
    LCZoomSnapshotViewController *vc = self.zoomSnapshotVC;
    if (goesHome && !liveMode && animated && vc && self.isMaximized
            && !self.lc_pauseHoldGeneration
            && !self.lc_pauseHoldIsBackground
            && !self.lc_backgroundHoldStanding) {
        // The yellow dot and its kin, still mode, no grab
        // before them: the one still captured now, while
        // the scene stands in its window drawing, before
        // the commit's background hold -- the card and the
        // reopen read it, where a code leaving in live
        // mode captures nothing. The shrink below is still
        // the system's, over the live window itself; the
        // still is not put on the cover in its place.
        [self lc_captureZoomSnapshot];
    }
    // Going home: the commit decides the leaving whole --
    // word or background hold, use noted -- in this breath,
    // before the dismissal can spring anything back.
    if (goesHome) [self lc_commitGuestMinimizedCaptureStill:NO];
    if (!vc) {
        if (goesHome) [self lc_cleanupZoomGoesHome:YES];
        if (completion) completion();
        // No presentation to finish: an open waiting on this
        // window ends here, home or standing plain as the glass
        // reads after the caller's placement above.
        if (goesHome) {
            [self lc_reportOpenSettled:NO reason:@"dismissed home, no zoom cover"];
        } else {
            [self lc_reportOpenStandingOrFailed:@"zoom dismissal, no cover standing"];
        }
        return;
    }
    // Cleared before the dismissal runs, so a state change landing mid-animation
    // sees no presentation to tear down twice, and the picture's own
    // viewDidDisappear cannot report this a second time.
    self.zoomSnapshotVC = nil;
    self.zoomPresenting = NO;
    if (animated) {
        [self lc_hideSiblingsForZoom];
        if (goesHome) {
            // The yellow dot and its kin shrink the live
            // window as it stands, the edge swipe's own
            // shape: entrance picture hidden, controls and
            // strip tint aside, the system scaling the cover
            // with the remote layer in it. Nothing captured,
            // no old still swapped in.
            [vc setSnapshotHidden:YES];
            // No ground write here: it went clear at the
            // settled landing, and mutating the cover
            // inside the system's dismissal paused the
            // shrink at the release (build #29).
            [vc setEdgeSensorTintVisible:NO];
            self.lightsView.hidden = YES;
            self.topStripView.hidden = YES;
            self.tapOutsideScrim.hidden = YES;
        }
    }
    UIWindow *window = vc.view.window ?: self.view.window;
    if (!animated && !goesHome && window) {
        // Full screen to a small window, a half or picture in picture:
        // the app never leaves, so nothing about this may look like
        // leaving. The old path hid the live window, dismissed the
        // cover and only cleaned up in a completion a runloop or more
        // later — the guest out of the window and hidden across that
        // gap, which UIKit answered with a background diff: a flash, a
        // hitch, a playing video paused. Here the swap is one turn:
        // the window is back on the stage, visible, before the cover is
        // even asked to go, and the caller's completion runs exactly
        // once, from exactly one of
        // the two branches below (the cover's own dismissal is handed
        // no completion at all, so its onDismiss and its fallback have
        // nothing to run twice). Cleanup cannot re-enter this: the
        // snapshot controller was cleared above, so anything it calls
        // that asks for a dismissal finds no presentation.
        // The re-parenting breath stands under the smallest
        // foreground hold (lc_returnToStageFromZoom), so the
        // move earns the guest no background diff; the
        // minimized word is cleared by cleanup's staying
        // door, so video keeps playing in the small window.
        // The placement's first frame sync skips the resize
        // debounce, so the guest is told its new size in the
        // turn the frame starts moving.
        // Standing hold before the cleanup reparent,
        // released 0.8s after the caller places the
        // window (placeWindow below, either branch).
        NSUInteger downHoldGeneration =
            [self lc_takeStandingForegroundHold];
        FBScene *downHoldScene = self.appSceneVC.presenter.scene;
        __weak typeof(self) weakDownSelf = self;
        void (^placeWindow)(void) = ^{
            LCNavLogF(@"[LCTime] downSwap placeWindow");
            typeof(self) strongSelf = weakDownSelf;
            if (!strongSelf) {
                // Owner gone: the hold still owes its release.
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                             (int64_t)(0.8 * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{
                    LCSceneReleaseForegroundHold(downHoldScene,
                                                 downHoldGeneration);
                });
                if (completion) completion();
                return;
            }
            strongSelf.appSceneVC.shouldSkipDebounceOnce = YES;
            [strongSelf lc_releaseStandingForegroundHold:downHoldGeneration
                                             afterDelay:0.8];
            if (completion) completion();
            // Placed by the caller above (a small window, a half,
            // picture in picture): standing read off the glass is
            // the settled report for an open this swap superseded.
            [strongSelf lc_reportOpenStandingOrFailed:@"zoom swapped down, window placed"];
        };
        UIView *host = [MultitaskDockManager shared].windowHostingView;
        BOOL hostInWindow = host.window != nil;
        LCNavLogF(@"[LCNav] timing downSwap hostInWindow=%@",
                  hostInWindow ? @"yes" : @"no");
        if (hostInWindow) {
            // The stage never left the window: the live window moves
            // onto it in this turn, the now-empty cover is hidden so
            // SwiftUI taking its time over the removal shows nothing,
            // and the caller places the window at once.
            LCNavLogF(@"[LCTime] downSwap hostInWindow cleanupBegin");
            [self lc_cleanupZoomGoesHome:NO];
            // Cleanup put the live window back on the stage; pin
            // the standing hold over whatever that move queued,
            // before the cover is asked to go -- the shield
            // branch's order, this branch too, so neither swap
            // lets a background diff stand into the placement.
            [self lc_writeSceneForeground];
            LCNavLogF(@"[LCTime] downSwap hostInWindow cleanupEnd dismissBegin");
            vc.view.hidden = YES;
            [vc dismissZoomAnimated:NO completion:nil];
            LCNavLogF(@"[LCTime] downSwap hostInWindow dismissEnd");
            placeWindow();
            return;
        }
        // A full-screen cover took the presenter — stage and all — out
        // of the window, so the stage only returns when SwiftUI takes
        // the cover down. A picture of the window as it stands this
        // instant shields that gap (never the cached still, which
        // may be a leaving's older frame without the capsule as it
        // now stands; pictureOfWindow, not a bare snapshot, so the
        // shield carries the window's own corners and shadow -- a
        // square-cornered shield over the rounded stage was its own
        // flash at the edges). The live window is put back on the
        // stage in this same turn, and the shield comes down the
        // moment the stage is in the window again.
        UIView *shield = self.view.hidden
            ? nil : [self pictureOfWindow];
        LCNavLogF(@"[LCTime] downSwap shieldUp shield=%@ viewHidden=%@", shield ? @"yes" : @"no", self.view.hidden ? @"yes" : @"no");
        if (shield) {
            if (self.view.superview) {
                shield.frame = [self.view.superview convertRect:self.view.frame toView:window];
            }
            shield.userInteractionEnabled = NO;
            [window addSubview:shield];
        }
        LCNavLogF(@"[LCTime] downSwap shieldBranch cleanupBegin");
        [self lc_cleanupZoomGoesHome:NO];
        // Pinned after cleanup, before the dismissal: cleanup's
        // reparent is the move the hosting controller answers, and
        // the dismissal is the next thing that can queue a diff
        // behind it, so the standing hold is reasserted between
        // the two, in this same turn.
        [self lc_writeSceneForeground];
        LCNavLogF(@"[LCTime] downSwap shieldBranch cleanupEnd dismissBegin");
        [vc dismissZoomAnimated:NO completion:nil];
        LCNavLogF(@"[LCTime] downSwap shieldBranch dismissEnd settleBegin");
        [self lc_settleZoomSwapShield:shield host:host deadline:CACurrentMediaTime() + 0.35 completion:placeWindow];
        return;
    }
    // Going home, or a down-swap with no window to swap in.
    // Going home already committed above. An animated home
    // shrink keeps the live window on the glass for the
    // system to scale -- still mode's park deferred with
    // it -- and cleanup hides the shell whole and parks
    // when it lands; every other door hides now. A down-swap
    // clears any minimized word and lifts any still-mode
    // pause in cleanup's staying door.
    self.view.hidden = !(animated && goesHome);
    __weak typeof(self) weakSelf = self;
    LCNavLogF(@"[LCTime] coverDismiss animatedOrNoWindow dismissBegin animated=%@ goesHome=%@", animated ? @"yes" : @"no", goesHome ? @"yes" : @"no");
    [vc dismissZoomAnimated:animated completion:^{
        LCNavLogF(@"[LCTime] coverDismiss completion goesHome=%@", goesHome ? @"yes" : @"no");
        typeof(self) strongSelf = weakSelf;
        if (strongSelf) [strongSelf lc_cleanupZoomGoesHome:goesHome];
        if (completion) completion();
        // The dismissal is the ending an open waiting on this
        // window gets: home is standing NO, a down-swap with no
        // window to swap in reads the glass after cleanup and
        // the caller's placement.
        if (goesHome) {
            [strongSelf lc_reportOpenSettled:NO reason:@"zoom dismissed home"];
        } else {
            [strongSelf lc_reportOpenStandingOrFailed:@"zoom dismissed down, window placed"];
        }
    }];
}

/// The stage coming back under a dismissed full-screen cover, watched a
/// frame at a time: the snapshot shield comes down and the
/// caller's completion runs — once, here or at the deadline, never
/// wedged behind a stage that does not return.
- (void)lc_settleZoomSwapShield:(UIView *)shield host:(UIView *)host deadline:(NSTimeInterval)deadline completion:(void (^)(void))completion {
    if (host.window || CACurrentMediaTime() >= deadline) {
        LCNavLogF(@"[LCTime] downSwap shieldDown hostInWindow=%@ deadlineHit=%@", host.window ? @"yes" : @"no", CACurrentMediaTime() >= deadline ? @"yes" : @"no");
        [shield removeFromSuperview];
        // Landed: pin again now the view is really in the
        // window (the standing hold's reassert).
        [self lc_writeSceneForeground];
        if (completion) completion();
        return;
    }
    __weak typeof(self) weakSelf = self;
    // Asked again next runloop turn, not 16ms later: the stage
    // returns when SwiftUI takes the cover down, and a fixed
    // frame-length sleep after that moment was dead time in
    // front of the shrink animation -- up to a whole frame of
    // the window standing still after everything was ready.
    // Each turn yields the main queue whole, so the dismissal
    // that returns the stage is never starved by the asking,
    // and the common case lands a turn after the stage does.
    // The bound is a deadline, not a turn count: turns can
    // pass faster than frames, and the wait this replaces
    // was 20 x 16ms of wall time.
    dispatch_async(dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            [shield removeFromSuperview];
            if (completion) completion();
            return;
        }
        [strongSelf lc_settleZoomSwapShield:shield host:host deadline:deadline completion:completion];
    });
}

/// Closes through the system: the picture shrinks into the icon, the same
/// transition played backwards, and the app goes home.
- (void)lc_closeFullScreenWithZoomAnimated:(BOOL)animated completion:(void (^)(void))completion {
    [self lc_dismissZoomAnimated:animated goesHome:YES completion:completion];
}

/// The presentation is gone: strips, source and this window's share of the
/// manager's count go with it, the live parts are put back as they were, and
/// the host returns under the Home Screen. Going home also leaves the stage —
/// process, state and the last snapshot kept, so tapping the icon again grows
/// that picture back out.
- (void)lc_cleanupZoomGoesHome:(BOOL)goesHome {
    LCNavLogF(@"[LCTime] zoomCleanup begin mode=%@ goesHome=%@ newerCover=%@ parent=%@ viewHidden=%@ viewAlpha=%.2f", lc_wantsLivePictureMode() ? @"live" : @"still", goesHome ? @"yes" : @"no", self.zoomSnapshotVC ? @"yes" : @"no", NSStringFromClass(self.parentViewController.class), self.view.hidden ? @"yes" : @"no", self.view.alpha);
    // A newer cover owns this window: this teardown is an old
    // dismissal reporting late (its completion block, an onDismiss, a
    // timeout -- every caller clears zoomSnapshotVC before asking, so
    // a cover standing here can only be a later one). Running it would
    // tear the new presentation's window out of its snapshot, minimize a
    // reopened guest and uncount a presentation
    // still up; the new cover's own teardown does all of this, once.
    // The caller's completion still runs where it was handed one.
    if (self.zoomSnapshotVC) {
        LCNavLogF(@"[LCNav] zoom cleanup skipped: a newer cover owns the window");
        return;
    }
    // The capsule rode over the entrance picture in the
    // cover; every way out that never reached the finish
    // (a mid-entrance close, a down-swap, a guest exit)
    // returns it here, before the window is placed
    // anywhere the capsule must stand in it.
    [self lc_returnLightsToWindow];
    // Going home ends the open's hold here, at once: a
    // foreground hold standing over a window that has left
    // would fight the true background it now stands in.
    // Staying, the down-swap's own hold (taken before this
    // cleanup, a newer generation) owns the scene, and the
    // open generation is already superseded -- releasing
    // it would be a no-op, so it is simply dropped.
    if (goesHome) {
        [self lc_releaseOpenForegroundHoldAfterDelay:0];
    } else {
        self.lc_openHoldGeneration = 0;
    }
    // The cover is down, whichever way the window lands (home, a
    // small window, a half, picture in picture): a host turned
    // landscape for this guest turns back now, before the
    // desktop or the small window is read in landscape. A
    // reopen re-issues the guest's standing ask.
    [self lc_restoreHostOrientationIfForced:goesHome ? @"zoom cover down, going home"
                                                      : @"zoom cover down, staying"];
    if (goesHome) {
        // The commit, if no earlier door took it (the
        // release's, the cards', a code dismissal's):
        // live mode's word posted and use noted, nothing
        // captured; still mode's background hold taken in
        // the same breath. A commit an earlier door took
        // dedupes whole here.
        [self lc_commitGuestMinimizedCaptureStill:NO];
        if (!lc_wantsLivePictureMode() && self.isMaximized) {
            // The park lands here where a shrink deferred
            // it, and is a no-op where the cards or the
            // cross-page close parked already: the cover
            // is down, nothing scales the live layer any
            // more, and the shell re-stages empty under
            // the background hold, so the staging below
            // earns the hosting controller no appearance
            // to answer. Hidden before the stage, window
            // and scene alike.
            [self lc_holdGuestBackgroundForSwitcherParkNow:YES];
        }
        // The shell hides whole. Live mode: scene controller
        // and hosting view still inside it, exactly as
        // official LiveContainer minimizes, the remote layer
        // never leaving the hierarchy, so reopening is an
        // unhide and the last frame stands. Still mode: the
        // empty shell alone, the scene parked out under the
        // background hold until a reopen unparks it.
        self.view.hidden = YES;
    }
    // Back on the stage first: everything below (hidden, sent to back, the
    // caller's small window or half) is stage placement, and the snapshot
    // controller this window was a child of is already gone.
    [self lc_returnToStageFromZoom];
    [self lc_restoreSiblingsAfterZoom];
    [self lc_removeZoomEdgeStrips];
    self.zoomPresenting = NO;
    self.zoomInteractionInFlight = NO;
    self.zoomFinishPending = NO;
    self.lc_currentZoomFromCard = NO;
    self.lc_openSettledDeferredForDismissal = NO;
    // The next-open flags are not cleared here: they may
    // already name a successor open asked over this
    // teardown, and that open's own door consumes them.
    // Staying (a small window, a half, picture in picture), no
    // minimize may outlive the cover: a commit a spring-back
    // took back, or one a down-swap superseded, comes off here,
    // and a still-mode pause or park with it -- lifted, scene
    // back in the shell, pinned foreground. Ordinarily nothing
    // stands and this does nothing.
    if (!goesHome) {
        [self lc_clearGuestMinimizedForStaying];
    }
    if (self.zoomCountedInManager) {
        self.zoomCountedInManager = NO;
        MultitaskDockManager *dock = [MultitaskDockManager shared];
        dock.zoomPresentationCount = MAX(0, dock.zoomPresentationCount - 1);
    }
    // Going home keeps a parked scene parked: the shell
    // stands staged and hidden, and restoring the scene
    // into it here would hand the hosting controller the
    // appearance the park exists to deny it. Staying
    // restores whole, scene included.
    [self lc_restoreLivePartsKeepingSceneParked:goesHome];
    self.view.alpha = 1;
    self.view.transform = CGAffineTransformIdentity;
    if (goesHome) {
        self.view.hidden = YES;
        self.view.layer.cornerRadius = self.isMaximized ? LCMaximizedCornerRadius() : LCWindowCornerRadius;
        [self setTapOutsideScrimVisible:NO];
        [self.view.superview sendSubviewToBack:self.view];
    } else {
        // The caller places it from here, on stage and running.
        self.view.hidden = NO;
    }
    // The host back above the desktop, as on every open: the presentation
    // that covered it is gone.
    [[MultitaskDockManager shared] ensureWindowHostingViewOnStage];
    // No last-word write after staging: going home, live
    // mode's guest stands minimized and running, true
    // background, and any diff the re-staging provoked is
    // the system's own; still mode's stands under the
    // background hold over an empty shell, which answers
    // any such diff inside its own update.
    [self refreshSplitDivider];
    [[MultitaskDockManager shared] updateStatusBarFix];
    // No tap-outside scrim to re-sync here: the nc dock never raises one
    // (the window's own scrim is dropped with the window above).
}

/// A window that has just become full screen by some path other than opening —
/// green dot, promoted partner, cancelled split picker, back from picture in
/// picture — gets the presentation (and with it the edge swipes) put up under
/// it, unanimated, once its frame has settled.
- (void)lc_syncZoomPresentationForFullScreen {
    if (!self.isMaximized || self.view.hidden || self.zoomSnapshotVC || self.zoomPresenting) return;
    if ([MultitaskDockManager shared].isQuickBarEnabled) {
        // Quick bar on is the zContainer road: no cover
        // rises over a landed window, so nothing covers
        // the bar and no edge dismissal stands over it.
        // The first desktop open still zooms (its own
        // door); every return after is the bar's.
        LCNavLogF(@"[LCTime] syncZoom skipped quickBar=on uuid=%@", self.dataUUID);
        return;
    }
    // Full screen again by a door that earns no fresh guest
    // diff (maximize landing, back from picture in picture):
    // the guest's standing landscape ask goes out again.
    [self lc_reapplyGuestOrientationIfNeeded];
    [self lc_openFullScreenWithZoomAnimated:NO];
}

@end

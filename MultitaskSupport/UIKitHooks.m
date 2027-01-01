//
//  UIKitHooks.m
//  LiveContainer
//
//  Created by Duy Tran on 25/6/26.
//
//  The foreground-only standing scene hold, restored from the
//  Dec 27 mechanism (e304590): while a hold stands, every scene
//  settings update -- the hosting controller's included, through
//  the named doors and the generic doors found on the class at
//  runtime -- is forced back to foreground, no deactivation
//  reasons, after its own block ran; the door-exit reassert and
//  the watchdog answer whatever lands after. Geometry,
//  orientation and safe area pass through untouched. There is
//  no background or deactivated hold here: minimizing writes no
//  scene state (true background), and a hold is only ever taken
//  over a window standing on the glass, released on a timer by
//  its generation. Every door is verified before it is
//  exchanged: it must exist on this system and its type
//  encoding must be the void-and-objects shape the hook is
//  written for, or it is logged and left alone.
//
@import ObjectiveC;
#import <objc/message.h>
#import <ctype.h>
#import <string.h>
#import "utils.h"
#import "LCSharedUtils.h"
#import "UIKitPrivate+MultitaskSupport.h"

static BOOL LCHasRemoteSheetProviderSelector;

UIEdgeInsets LCUIEdgeInsetsRotateToOrientation(UIEdgeInsets insets, UIInterfaceOrientation orientation) {
    switch(orientation) {
        case UIInterfaceOrientationLandscapeLeft:
            return UIEdgeInsetsMake(insets.left, 0, insets.right, insets.bottom);
        case UIInterfaceOrientationLandscapeRight:
            return UIEdgeInsetsMake(insets.left, insets.bottom, insets.right, 0);
        default:
            return insets;
    }
}

// Fix _UIPrototypingMenuSlider not continually updating its value on iOS 17+
// _UIFluidSliderInteraction is private: no direct class reference (a
// category on it links a class symbol that may not exist on a future iOS,
// and a category override would silently replace whatever _state becomes).
// Installed dynamically from UIKitFixesInit only when the class and an
// integer-returning, argument-less -_state exist; otherwise the slider
// keeps the system's behaviour and nothing crashes.
static NSInteger LC_UIFluidSliderInteraction_state(id self, SEL _cmd) {
    return 2;
}

static void LCInstallFluidSliderInteractionFix(void) {
    Class interactionClass = PrivClass(_UIFluidSliderInteraction);
    if(!interactionClass) return;
    Method state = class_getInstanceMethod(interactionClass, @selector(_state));
    if(!state || method_getNumberOfArguments(state) != 2) return;
    char *returnType = method_copyReturnType(state);
    BOOL returnsInteger = returnType && returnType[0] &&
        strchr("cCsSiIlLqQB", returnType[0]) != NULL;
    free(returnType);
    if(!returnsInteger) return;
    if(method_getImplementation(state) == (IMP)LC_UIFluidSliderInteraction_state) return;
    // An inherited _state is first copied onto this class, so replacing it
    // can never rewrite a superclass other interactions share.
    if(!lc_class_has_own_method(interactionClass, @selector(_state))) {
        if(!class_addMethod(interactionClass, @selector(_state),
                            method_getImplementation(state),
                            method_getTypeEncoding(state))) return;
        state = class_getInstanceMethod(interactionClass, @selector(_state));
        if(!state) return;
    }
    method_setImplementation(state, (IMP)LC_UIFluidSliderInteraction_state);
}

@interface FBScene(hooks)
- (void)hook__performUpdateWithoutActivation:(void (^)(UIMutableApplicationSceneSettings *settings, FBSSceneTransitionContext *context))updateBlock;
- (void)hook_updateSettings:(UIMutableApplicationSceneSettings *)settings withTransitionContext:(id)context completion:(id)completion;
- (void)hook_updateSettingsWithBlock:(void(^)(UIMutableApplicationSceneSettings *settings))block;
- (void)hook_updateSettings:(UIMutableApplicationSceneSettings *)settings withTransitionContext:(id)context;
- (void)hook_updateSettingsWithTransitionBlock:(UIApplicationSceneTransitionContext *(^)(id settings))transitionBlock;
/// The activating update, same block shape as the without-activation
/// one beside it in the class (mutable settings, transition context);
/// the introspection line at init logs this system's own type
/// encoding for it, so a device log can say if that ever stops being
/// true. Declared here, not in the private header: only the hold
/// names these, and every one is swizzled only if it exists.
- (void)performUpdate:(void (^)(UIMutableApplicationSceneSettings *settings, FBSSceneTransitionContext *context))updateBlock;
- (void)hook_performUpdate:(void (^)(UIMutableApplicationSceneSettings *settings, FBSSceneTransitionContext *context))updateBlock;
- (void)hook_configureParameters:(void (^)(FBSMutableSceneParameters *parameters))parametersBlock;
- (void)activate;
- (void)hook_activate;
- (void)activateWithTransitionContext:(id)context;
- (void)hook_activateWithTransitionContext:(id)context;
/// The activation this system really has (device log, iOS 27:
/// activate:(v24@0:8@?16) — there is no bare activate, which is
/// why the old hold logged "has no activate" and guarded nothing).
/// Its block is the same (settings, context) update block the
/// neighbouring performUpdate: takes; the generic door machinery
/// below hooks it by its runtime encoding, and this declaration is
/// only for repaying a suppressed activation with an empty block.
- (void)activate:(void (^)(id settings, id context))updateBlock;
@end


#pragma mark - Per-scene foreground hold

/// See the declaration in UIKitPrivate+MultitaskSupport.h. One
/// of these rides each FBScene as an associated object.
@interface LCSceneHoldState : NSObject
@property(nonatomic) BOOL holdActive;
@property(nonatomic) NSUInteger generation;
@property(nonatomic) NSMutableSet<NSString *> *loggedSilentKeys;
/// The reassert's own push is in flight; its update must not
/// start another (see LCSceneReassertHold).
@property(nonatomic) BOOL reasserting;
/// Hooked doors currently on the stack for this scene; only
/// the door that brings the depth back to zero reasserts.
@property(nonatomic) NSInteger doorDepth;
@end

@implementation LCSceneHoldState
@end

static LCSceneHoldState *LCSceneHoldStateForScene(FBScene *scene, BOOL create) {
    if(!scene) return nil;
    static const char *key = "LCSceneHoldState";
    LCSceneHoldState *state = objc_getAssociatedObject(scene, key);
    if(!state && create) {
        @synchronized(LCSceneHoldState.class) {
            state = objc_getAssociatedObject(scene, key);
            if(!state) {
                state = [LCSceneHoldState new];
                objc_setAssociatedObject(scene, key, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        }
    }
    return state;
}


/// While a hold stands, forces foreground/no-deactivation
/// back into this update after its own block ran. Writes
/// only what differs, so an agreeing update gains no diff.
/// Idempotent: one update can pass several hooked doors.
static void LCSceneApplyHold(FBScene *scene, UIMutableApplicationSceneSettings *settings, NSString *via) {
    if(!scene) return;
    if(![settings respondsToSelector:@selector(setForeground:)]
       || ![settings respondsToSelector:@selector(isForeground)]) {
        static NSMutableSet<NSString *> *logged;
        static dispatch_once_t once;
        dispatch_once(&once, ^{ logged = [NSMutableSet set]; });
        NSString *key = [NSString stringWithFormat:@"%@|%@", NSStringFromClass([settings class]), via];
        @synchronized(logged) {
            if(![logged containsObject:key]) {
                [logged addObject:key];
                LCNavLogF(@"[LCNav] scene hold silent: settings class=%@ via=%@ has no foreground accessors, sceneClass=%@",
                          NSStringFromClass([settings class]), via, NSStringFromClass([scene class]));
            }
        }
        return;
    }
    BOOL hasDeactivation = [settings respondsToSelector:@selector(deactivationReasons)]
        && [settings respondsToSelector:@selector(setDeactivationReasons:)];
    LCSceneHoldState *state = LCSceneHoldStateForScene(scene, YES);
    @synchronized(state) {
        if(!state.holdActive) return;
        BOOL foreground = [settings isForeground];
        NSUInteger deactivation = hasDeactivation ? settings.deactivationReasons : 0;
        if(foreground && deactivation == 0) {
            if(!state.loggedSilentKeys) state.loggedSilentKeys = [NSMutableSet set];
            NSString *key = [NSString stringWithFormat:@"%lu|%@", (unsigned long)state.generation, via];
            if(![state.loggedSilentKeys containsObject:key]) {
                [state.loggedSilentKeys addObject:key];
                LCNavLogF(@"[LCNav] scene hold silent (already agrees) scene=%p sceneClass=%@ via=%@ foreground=%d deactivationReasons=%lu generation=%lu",
                          scene, NSStringFromClass([scene class]), via, foreground,
                          (unsigned long)deactivation, (unsigned long)state.generation);
            }
            return;
        }
        [settings setForeground:YES];
        if(hasDeactivation && deactivation != 0) settings.deactivationReasons = 0;
        LCNavLogF(@"[LCNav] scene hold forced scene=%p via=%@ foreground %d->1 deactivationReasons %lu->0",
              scene, via, foreground, (unsigned long)deactivation);
    }
}

static BOOL LCSceneHasActiveHold(FBScene *scene) {
    LCSceneHoldState *state = LCSceneHoldStateForScene(scene, NO);
    if(!state) return NO;
    @synchronized(state) { return state.holdActive; }
}

static void LCScenePushSettings(FBScene *scene, BOOL foreground, BOOL hasDeactivation, NSUInteger deactivation) {
    if(![scene respondsToSelector:@selector(updateSettingsWithBlock:)]) return;
    // Already standing exactly there: no write at all. Opening a
    // foreground hold over a window that is foreground and active
    // used to send the guest a settings update for nothing, in the
    // same turn as the corner and resize diffs of a green-dot
    // switch — one more layout pass in a guest that was already
    // hitching. A mismatch (the watchdog, a reassert, a trip home)
    // still writes, which is every case that needs the diff.
    id current = [scene settings];
    if([current respondsToSelector:@selector(isForeground)]
       && [current isForeground] == foreground
       && (!hasDeactivation
           || ([current respondsToSelector:@selector(deactivationReasons)]
               && [current deactivationReasons] == deactivation))) {
        return;
    }
    [scene updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
        [settings setForeground:foreground];
        if(hasDeactivation) settings.deactivationReasons = deactivation;
    }];
}

/// The scene as it actually stands once a hooked update has
/// returned, against the hold — and the hold written straight back
/// if they disagree. Applying the hold inside an update only governs
/// what that update carries; an activating update can flip the scene
/// foreground *after* its block has run, inside the same call, which
/// is how a hosting controller reattached under a hold
/// flipped a scene with every hooked door showing the
/// hold applied. The watchdog caught that a fifth of a second later
/// and pushed it back, by which time the guest had been told, in
/// full, that it was in front. This asks in the same turn instead.
/// One push only: the push is itself a hooked update, and the flag
/// is what keeps its return from asking again.
static void LCSceneReassertHold(FBScene *scene, NSString *via) {
    LCSceneHoldState *state = LCSceneHoldStateForScene(scene, NO);
    if(!scene || !state) return;
    BOOL holdForeground, hasDeactivation;
    NSUInteger deactivation;
    @synchronized(state) {
        // Mid-update (an inner door, a completion run inside one):
        // the settings may not be committed yet, and the outermost
        // door reasserts on its way out.
        if(!state.holdActive || state.reasserting || state.doorDepth > 0) return;
        holdForeground = YES;
        hasDeactivation = YES;
        deactivation = 0;
    }
    id settings = [scene settings];
    if(![settings respondsToSelector:@selector(isForeground)]) return;
    BOOL foreground = [settings isForeground];
    NSUInteger currentDeactivation = [settings respondsToSelector:@selector(deactivationReasons)]
        ? [settings deactivationReasons] : 0;
    BOOL deactivationAgrees = !hasDeactivation
        || ![settings respondsToSelector:@selector(deactivationReasons)]
        || currentDeactivation == deactivation;
    if(foreground == holdForeground && deactivationAgrees) return;
    @synchronized(state) {
        // Still the same hold, and nobody else already answering it:
        // updates are not promised to arrive on one queue.
        if(!state.holdActive || state.reasserting) return;
        state.reasserting = YES;
    }
    LCNavLogF(@"[LCNav] scene hold reassert after %@ scene=%p sceneClass=%@ foreground %d->%d deactivationReasons %lu->%lu",
              via, scene, NSStringFromClass([scene class]), foreground, holdForeground,
              (unsigned long)currentDeactivation,
              (unsigned long)(hasDeactivation ? deactivation : currentDeactivation));
    LCScenePushSettings(scene, holdForeground, hasDeactivation, deactivation);
    @synchronized(state) { state.reasserting = NO; }
}

static void LCSceneDoorEnter(FBScene *scene) {
    LCSceneHoldState *state = LCSceneHoldStateForScene(scene, YES);
    if(!state) return;
    @synchronized(state) { state.doorDepth++; }
}

/// Every hooked door leaves through here: the outermost one asks
/// whether the scene as committed agrees with the hold, inner ones
/// (the setter an update block funnels into) do not push into a
/// transaction still in flight.
static void LCSceneDoorExitAndReassert(FBScene *scene, NSString *via) {
    LCSceneHoldState *state = LCSceneHoldStateForScene(scene, NO);
    if(state) {
        @synchronized(state) { if(state.doorDepth > 0) state.doorDepth--; }
    }
    LCSceneReassertHold(scene, via);
}

/// A hold guards the doors we know; a diff that reaches the scene by
/// one we do not — or lands after the hold's own push and is never
/// followed by another update — would stand unanswered, and a video
/// would play on at home (or stay paused in front) with the log
/// showing a hold that did everything right. So the scene as it
/// actually stands is checked a beat, a moment and a second and a
/// half after the hold opens, and a foreground that disagrees is
/// written straight back. Generation-checked at every look: a newer
/// hold, a release or a clear stops this watchdog where it stands.
static void LCSceneScheduleHoldWatchdogCheck(FBScene *scene, NSUInteger generation, NSInteger attempt, NSTimeInterval elapsed) {
    NSTimeInterval intervals[] = {0.2, 0.4, 0.9, 1.5};
    NSTimeInterval delay = attempt < 4 ? intervals[attempt] : 1.0;
    __weak FBScene *weakScene = scene;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        FBScene *scene = weakScene;
        LCSceneHoldState *state = LCSceneHoldStateForScene(scene, NO);
        if(!scene || !state) return;
        NSTimeInterval at = elapsed + delay;
        BOOL holdForeground, hasDeactivation;
        NSUInteger deactivation;
        @synchronized(state) {
            if(!state.holdActive || state.generation != generation) return;
            holdForeground = YES;
            hasDeactivation = YES;
            deactivation = 0;
        }
        id settings = [scene settings];
        if(![settings respondsToSelector:@selector(isForeground)]) {
            LCNavLogF(@"[LCNav] scene hold watchdog +%.1fs: settings class=%@ has no isForeground, sceneClass=%@",
                      at, NSStringFromClass([settings class]), NSStringFromClass([scene class]));
            return;
        }
        BOOL foreground = [settings isForeground];
        NSUInteger currentDeactivation = [settings respondsToSelector:@selector(deactivationReasons)]
            ? [settings deactivationReasons] : 0;
        BOOL deactivationAgrees = !hasDeactivation
            || ![settings respondsToSelector:@selector(deactivationReasons)]
            || currentDeactivation == deactivation;
        BOOL agrees = foreground == holdForeground && deactivationAgrees;
        if(agrees) {
            LCNavLogF(@"[LCNav] scene hold watchdog +%.1fs ok scene=%p foreground=%d deactivationReasons=%lu generation=%lu",
                      at, scene, foreground, (unsigned long)currentDeactivation,
                      (unsigned long)generation);
        } else {
            LCNavLogF(@"[LCNav] scene hold watchdog +%.1fs MISMATCH scene=%p sceneClass=%@ foreground %d->%d deactivationReasons %lu->%lu generation=%lu; writing it back directly",
                      at, scene, NSStringFromClass([scene class]), foreground, holdForeground,
                      (unsigned long)currentDeactivation,
                      (unsigned long)(hasDeactivation ? deactivation : currentDeactivation),
                      (unsigned long)generation);
            LCScenePushSettings(scene, holdForeground, hasDeactivation, deactivation);
        }
        if(attempt < 3 || (!agrees && attempt < 18)) {
            LCSceneScheduleHoldWatchdogCheck(scene, generation, attempt + 1, at);
        } else if(!agrees) {
            LCNavLogF(@"[LCNav] scene hold watchdog giving up after +%.1fs scene=%p generation=%lu: something below FBScene keeps rewriting it",
                      at, scene, (unsigned long)generation);
        }
    });
}

static void LCSceneScheduleHoldWatchdog(FBScene *scene, NSUInteger generation) {
    LCSceneScheduleHoldWatchdogCheck(scene, generation, 0, 0);
}

NSUInteger LCSceneHoldForeground(FBScene *scene) {
    if(!scene) return 0;
    LCSceneHoldState *state = LCSceneHoldStateForScene(scene, YES);
    NSUInteger generation;
    @synchronized(state) {
        state.holdActive = YES;
        state.generation++;
        if(state.generation == 0) state.generation++;
        generation = state.generation;
    }
    LCNavLogF(@"[LCNav] scene foreground hold on scene=%p sceneClass=%@ generation=%lu",
              scene, NSStringFromClass([scene class]), (unsigned long)generation);
    LCScenePushSettings(scene, YES, YES, 0);
    LCSceneScheduleHoldWatchdog(scene, generation);
    return generation;
}

BOOL LCSceneReleaseForegroundHold(FBScene *scene, NSUInteger generation) {
    LCSceneHoldState *state = LCSceneHoldStateForScene(scene, NO);
    if(!state || generation == 0) return NO;
    @synchronized(state) {
        if(!state.holdActive || state.generation != generation) return NO;
        state.holdActive = NO;
    }
    LCNavLogF(@"[LCNav] scene foreground hold released scene=%p generation=%lu", scene, (unsigned long)generation);
    return YES;
}

/// The one-shot pin, kept as a reassert: a caller that just
/// moved the window asks the standing hold to write itself
/// back over whatever the move queued. No hold, no write --
/// the hold's own push already said it.
void LCSceneReassertForegroundHold(FBScene *scene) {
    LCSceneReassertHold(scene, @"pin");
}

void hook_FBScene_performUpdateWithoutActivation(FBScene* self, SEL _cmd, void (^updateBlock)(UIMutableApplicationSceneSettings *, FBSSceneTransitionContext *)) {
    LCSceneDoorEnter(self);
    // We don't wanna mess up system extensions on iOS 26+
    if(LCHasRemoteSheetProviderSelector && self.ui_viewServiceComponent) {
        if(!LCSceneHasActiveHold(self) || !updateBlock) {
            [self hook__performUpdateWithoutActivation:updateBlock];
            LCSceneDoorExitAndReassert(self, @"_performUpdateWithoutActivation");
            return;
        }
        // A held scene is ours whatever else it carries: no safe-area
        // work here, only the hold after the update's own block.
        __weak FBScene *weakScene = self;
        [self hook__performUpdateWithoutActivation:^(UIMutableApplicationSceneSettings *settings, FBSSceneTransitionContext *context) {
            updateBlock(settings, context);
            LCSceneApplyHold(weakScene, settings, @"_performUpdateWithoutActivation");
        }];
        LCSceneDoorExitAndReassert(self, @"_performUpdateWithoutActivation");
        return;
    }

    if(!updateBlock) {
        [self hook__performUpdateWithoutActivation:updateBlock];
        LCSceneDoorExitAndReassert(self, @"_performUpdateWithoutActivation");
        return;
    }
    __weak FBScene *weakScene = self;
    _UISceneHostingController *controller = self.delegate;
    _UISceneHostingView *view = controller.sceneView;
    id wrappedBlock = ^(UIMutableApplicationSceneSettings *settings, FBSSceneTransitionContext *context) {
        updateBlock(settings, context);
        CGAffineTransform transform = view.transform;
        UIEdgeInsets orig = view.superview.safeAreaInsets;
        if(LCHasRemoteSheetProviderSelector && UIInterfaceOrientationIsLandscape(settings.interfaceOrientation)) {
            // apps with glass has an extra top safe area space, so clear it (will it cause inconsistencies?)
            orig.top = 0;
        }
        UIEdgeInsets insets = UIEdgeInsetsMake(orig.top / transform.d, orig.left / transform.a, orig.bottom / transform.d, orig.right / transform.a);
        // Standing values write nothing (kept from the
        // pre-hold door): re-writing them marks the
        // settings changed for a diff that then travels.
        if(@available(iOS 19.0, *)) {
            if(!UIEdgeInsetsEqualToEdgeInsets(settings.safeAreaEdgeInsets, insets)) {
                settings.safeAreaEdgeInsets = insets;
            }
            UIEdgeInsets portrait = LCUIEdgeInsetsRotateToOrientation(insets, settings.interfaceOrientation);
            if(!UIEdgeInsetsEqualToEdgeInsets(settings.safeAreaInsetsPortrait, portrait)) {
                settings.safeAreaInsetsPortrait = portrait;
            }
        } else if(!UIEdgeInsetsEqualToEdgeInsets(settings.safeAreaInsetsPortrait, insets)) {
            settings.safeAreaInsetsPortrait = insets;
        }
        // Last, after the update's own block and the safe area: the
        // hosting controller's background diff for a window changing
        // parents comes through here, and a standing hold answers it
        // inside the same update instead of a one-shot write racing it.
        LCSceneApplyHold(weakScene, settings, @"_performUpdateWithoutActivation");
    };
    [self hook__performUpdateWithoutActivation:wrappedBlock];
    LCSceneDoorExitAndReassert(self, @"_performUpdateWithoutActivation");
}

/// The other two doors into the same scene, hooked for the hold
/// alone: which of the three the hosting controller uses for a given
/// diff is its own business, and a hold that guards only one of them
/// is the one-shot write again with extra steps. Applying the hold
/// is idempotent, so an update that passes through two doors is
/// forced once and then already agrees.
void hook_FBScene_updateSettingsWithBlock(FBScene* self, SEL _cmd, void (^updateBlock)(UIMutableApplicationSceneSettings *)) {
    LCSceneDoorEnter(self);
    if(!updateBlock) {
        [self hook_updateSettingsWithBlock:updateBlock];
        LCSceneDoorExitAndReassert(self, @"updateSettingsWithBlock");
        return;
    }
    __weak FBScene *weakScene = self;
    [self hook_updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
        updateBlock(settings);
        LCSceneApplyHold(weakScene, settings, @"updateSettingsWithBlock");
    }];
    LCSceneDoorExitAndReassert(self, @"updateSettingsWithBlock");
}

void hook_FBScene_updateSettingsWithTransitionContext(FBScene* self, SEL _cmd, UIMutableApplicationSceneSettings *settings, id context, id completion) {
    LCSceneDoorEnter(self);
    // Settings arrive already filled here, so the hold lands before
    // the original ever sees them.
    LCSceneApplyHold(self, settings, @"updateSettings:withTransitionContext:");
    [self hook_updateSettings:settings withTransitionContext:context completion:completion];
    LCSceneDoorExitAndReassert(self, @"updateSettings:withTransitionContext:completion:");
}

/// The two remaining doors, same hold and nothing else. The
/// no-completion update and the transition block (the one our own
/// URL/status-bar actions use, and the hosting controller may too)
/// were unguarded: a foreground diff through either stood until some
/// other update happened to pass a hooked door. Either missing on a
/// given system is logged by the swizzle and simply left unguarded —
/// the watchdog behind every hold is the fallback that needs no
/// private name at all.
void hook_FBScene_updateSettingsWithTransitionContextNoCompletion(FBScene* self, SEL _cmd, UIMutableApplicationSceneSettings *settings, id context) {
    LCSceneDoorEnter(self);
    LCSceneApplyHold(self, settings, @"updateSettings:withTransitionContext: (no completion)");
    [self hook_updateSettings:settings withTransitionContext:context];
    LCSceneDoorExitAndReassert(self, @"updateSettings:withTransitionContext:");
}

void hook_FBScene_updateSettingsWithTransitionBlock(FBScene* self, SEL _cmd, UIApplicationSceneTransitionContext *(^transitionBlock)(id settings)) {
    LCSceneDoorEnter(self);
    if(!transitionBlock) {
        [self hook_updateSettingsWithTransitionBlock:transitionBlock];
        LCSceneDoorExitAndReassert(self, @"updateSettingsWithTransitionBlock");
        return;
    }
    __weak FBScene *weakScene = self;
    [self hook_updateSettingsWithTransitionBlock:^UIApplicationSceneTransitionContext *(id settings) {
        UIApplicationSceneTransitionContext *context = transitionBlock(settings);
        LCSceneApplyHold(weakScene, settings, @"updateSettingsWithTransitionBlock");
        return context;
    }];
    LCSceneDoorExitAndReassert(self, @"updateSettingsWithTransitionBlock");
}

/// The activating doors, which the hold never guarded. Everything
/// above governs updates that leave activation alone; a hosting
/// controller hung back on the host activates its scene a beat
/// later, on its own, and that activation — an activating update,
/// a parameters reconfigure, or activate in so many words — is what
/// flip a held guest out of the foreground, with the watchdog
/// only ever answering after the fact. The update and the
/// reconfigure get the hold inside their own blocks and the
/// reassert on return, like every other door.
void hook_FBScene_performUpdate(FBScene* self, SEL _cmd, void (^updateBlock)(UIMutableApplicationSceneSettings *, FBSSceneTransitionContext *)) {
    LCSceneDoorEnter(self);
    if(!updateBlock) {
        [self hook_performUpdate:updateBlock];
        LCSceneDoorExitAndReassert(self, @"performUpdate");
        return;
    }
    __weak FBScene *weakScene = self;
    [self hook_performUpdate:^(UIMutableApplicationSceneSettings *settings, FBSSceneTransitionContext *context) {
        updateBlock(settings, context);
        LCSceneApplyHold(weakScene, settings, @"performUpdate");
    }];
    // The whole point of this door: whatever the activation half of
    // the call did after the block, asked about in the same turn.
    LCSceneDoorExitAndReassert(self, @"performUpdate");
}

void hook_FBScene_configureParameters(FBScene* self, SEL _cmd, void (^parametersBlock)(FBSMutableSceneParameters *)) {
    LCSceneDoorEnter(self);
    if(!parametersBlock) {
        [self hook_configureParameters:parametersBlock];
        LCSceneDoorExitAndReassert(self, @"configureParameters");
        return;
    }
    __weak FBScene *weakScene = self;
    [self hook_configureParameters:^(FBSMutableSceneParameters *parameters) {
        parametersBlock(parameters);
        // Settings in place: the mutable parameters' own settings
        // object, which ApplyHold leaves exactly as it came if this
        // system shapes it without the foreground accessors. Only
        // under a hold, unlike the update doors: a reconfigure is
        // also how a scene is born, and its initial settings are
        // not ours to force before any hold stands.
        if(LCSceneHasActiveHold(weakScene)) {
            LCSceneApplyHold(weakScene, parameters.settings, @"configureParameters");
        }
    }];
    LCSceneDoorExitAndReassert(self, @"configureParameters");
}

/// Activation under a foreground hold passes untouched; the
/// door-exit reassert answers whatever it flipped.
void hook_FBScene_activate(FBScene* self, SEL _cmd) {
    LCSceneDoorEnter(self);
    [self hook_activate];
    LCSceneDoorExitAndReassert(self, @"activate");
}

void hook_FBScene_activateWithTransitionContext(FBScene* self, SEL _cmd, id context) {
    LCSceneDoorEnter(self);
    [self hook_activateWithTransitionContext:context];
    LCSceneDoorExitAndReassert(self, @"activateWithTransitionContext:");
}

/// What this system's FBScene really offers, one line at init: every
/// method of the class and its superclasses naming an update, an
/// activation, settings or parameters, with its type encoding. The
/// hold has now been beaten twice by a door nobody had listed; the
/// next device log should carry the whole wall instead of leaving
/// the next round to guess private names from a playing video.
static void LCLogSceneMethodInventory(Class sceneClass) {
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NSMutableArray<NSString *> *entries = [NSMutableArray array];
    for(Class cls = sceneClass; cls && cls != NSObject.class; cls = class_getSuperclass(cls)) {
        unsigned int count = 0;
        Method *methods = class_copyMethodList(cls, &count);
        for(unsigned int i = 0; i < count; i++) {
            NSString *name = NSStringFromSelector(method_getName(methods[i]));
            NSString *lower = name.lowercaseString;
            if(![lower containsString:@"update"] && ![lower containsString:@"activate"]
               && ![lower containsString:@"settings"] && ![lower containsString:@"parameter"]) continue;
            if([seen containsObject:name]) continue;
            [seen addObject:name];
            const char *encoding = method_getTypeEncoding(methods[i]);
            [entries addObject:[NSString stringWithFormat:@"%@(%s)", name, encoding ?: "?"]];
        }
        free(methods);
    }
    [entries sortUsingSelector:@selector(compare:)];
    LCNavLogF(@"[LCNav] FBScene methods update/activate/settings/parameter (%lu): %@",
              (unsigned long)entries.count, [entries componentsJoinedByString:@" "]);
}

/// Swizzles only what this system really has, in the shape the
/// hook is written for: a private entry point renamed, dropped,
/// or carrying a different type encoding is logged and left
/// alone, never exchanged against a nil method or called
/// through a signature it does not have. Every door here is
/// void-returning with object/block arguments only -- the count
/// is the door's own -- and the hook takes the original's own
/// type encoding. A hook already in place is never swapped
/// twice.
static void LCSwizzleSceneMethodCore(Class sceneClass, SEL original, SEL hook, IMP implementation, NSUInteger argumentCount, BOOL verifyObjectShape) {
    Method method = class_getInstanceMethod(sceneClass, original);
    if(!method) {
        LCNavLogF(@"[LCNav] FBScene has no %@ on this system; scene hold guards the remaining entry points",
                  NSStringFromSelector(original));
        return;
    }
    if(class_getInstanceMethod(sceneClass, hook)) return;
    const char *encoding = method_getTypeEncoding(method);
    BOOL shapeMatches = !verifyObjectShape;
    if(verifyObjectShape) @try {
        NSMethodSignature *signature = encoding
            ? [NSMethodSignature signatureWithObjCTypes:encoding] : nil;
        if(signature && signature.methodReturnType[0] == 'v'
           && signature.numberOfArguments == argumentCount + 2) {
            shapeMatches = YES;
            for(NSUInteger i = 2; i < signature.numberOfArguments; i++) {
                // Objects and blocks alike encode as @ (a block
                // as @?); anything else is a door this hook was
                // not written for.
                if([signature getArgumentTypeAtIndex:i][0] != '@') {
                    shapeMatches = NO;
                    break;
                }
            }
        }
    } @catch(NSException *exception) {
        shapeMatches = NO;
    }
    if(!shapeMatches) {
        LCNavLogF(@"[LCNav] FBScene %@ encoding %s is not the void-and-%lu-objects shape the scene hold hook is written for; left unguarded",
                  NSStringFromSelector(original), encoding ?: "(null)",
                  (unsigned long)argumentCount);
        return;
    }
    // An inherited entry point is first copied onto this class, so
    // the exchange below can never rewrite a superclass every other
    // scene class shares.
    if(!lc_class_has_own_method(sceneClass, original)) {
        if(!class_addMethod(sceneClass, original,
                            method_getImplementation(method),
                            method_getTypeEncoding(method))) {
            LCNavLogF(@"[LCNav] scene hold hook FAILED to copy %@ onto %@",
                      NSStringFromSelector(original), NSStringFromClass(sceneClass));
            return;
        }
        method = class_getInstanceMethod(sceneClass, original);
        if(!method) return;
    }
    if(!class_addMethod(sceneClass, hook, implementation, method_getTypeEncoding(method))) {
        LCNavLogF(@"[LCNav] scene hold hook FAILED to add %@ on %@",
                  NSStringFromSelector(original), NSStringFromClass(sceneClass));
        return;
    }
    Method hookMethod = class_getInstanceMethod(sceneClass, hook);
    if(!hookMethod) return;
    method_exchangeImplementations(method, hookMethod);
    LCNavLogF(@"[LCNav] scene hold hook installed %@ on %@",
              NSStringFromSelector(original), NSStringFromClass(sceneClass));
}

static void LCSwizzleSceneMethod(Class sceneClass, SEL original, SEL hook, IMP implementation, NSUInteger argumentCount) {
    LCSwizzleSceneMethodCore(sceneClass, original, hook, implementation, argumentCount, YES);
}

void UIKitFixesInit(void) {
    if (@available(iOS 17.0, *)) {
        LCInstallFluidSliderInteractionFix();
        Class FBSceneClass = PrivClass(FBScene);
        if(!FBSceneClass) return;
        LCHasRemoteSheetProviderSelector = [FBSceneClass instancesRespondToSelector:@selector(ui_viewServiceComponent)];
        LCSwizzleSceneMethod(FBSceneClass, @selector(_performUpdateWithoutActivation:),
                             @selector(hook__performUpdateWithoutActivation:),
                             (IMP)hook_FBScene_performUpdateWithoutActivation, 1);
        LCSwizzleSceneMethod(FBSceneClass, @selector(updateSettingsWithBlock:),
                             @selector(hook_updateSettingsWithBlock:),
                             (IMP)hook_FBScene_updateSettingsWithBlock, 1);
        LCSwizzleSceneMethod(FBSceneClass, @selector(updateSettings:withTransitionContext:completion:),
                             @selector(hook_updateSettings:withTransitionContext:completion:),
                             (IMP)hook_FBScene_updateSettingsWithTransitionContext, 3);
        LCSwizzleSceneMethod(FBSceneClass, @selector(updateSettings:withTransitionContext:),
                             @selector(hook_updateSettings:withTransitionContext:),
                             (IMP)hook_FBScene_updateSettingsWithTransitionContextNoCompletion, 2);
        LCSwizzleSceneMethod(FBSceneClass, @selector(updateSettingsWithTransitionBlock:),
                             @selector(hook_updateSettingsWithTransitionBlock:),
                             (IMP)hook_FBScene_updateSettingsWithTransitionBlock, 1);
        // Before the activating doors are swizzled, so the inventory
        // is the system's own list, hook selectors aside.
        LCLogSceneMethodInventory(FBSceneClass);
        LCSwizzleSceneMethod(FBSceneClass, @selector(performUpdate:),
                             @selector(hook_performUpdate:),
                             (IMP)hook_FBScene_performUpdate, 1);
        LCSwizzleSceneMethod(FBSceneClass, @selector(configureParameters:),
                             @selector(hook_configureParameters:),
                             (IMP)hook_FBScene_configureParameters, 1);
        LCSwizzleSceneMethod(FBSceneClass, @selector(activate),
                             @selector(hook_activate),
                             (IMP)hook_FBScene_activate, 0);
        LCSwizzleSceneMethod(FBSceneClass, @selector(activateWithTransitionContext:),
                             @selector(hook_activateWithTransitionContext:),
                             (IMP)hook_FBScene_activateWithTransitionContext, 1);
    }
}

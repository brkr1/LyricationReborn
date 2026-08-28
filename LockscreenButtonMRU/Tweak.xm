// MediaRemoteUI, iOS 16+. The lock-screen "Now Playing" media widget's
// transport controls (MRUNowPlayingTransportControlsView) are only real,
// local views from inside this process - SpringBoard only composites a
// remote scene for them (see LockscreenButton.xm's file header for the
// subtree walk that proved that). Positioning LX against the real
// transportControlsView frame here, instead of a fixed offset guessed on
// the SpringBoard side, means it always lands on the same row as the
// controls whether the widget is in its compact pill or its tap-to-expand
// full-screen state - the two didn't share a transport-row Y offset, which
// is exactly what made the old fixed-offset button drop out of line in the
// expanded state.
//
// This process can't present the lyrics overlay itself:
// LXScrollingLyricsViewControllerPresenter needs a real UIWindow on a
// connected UIWindowScene, which only SpringBoard's UIApplication has here.
// So the tap just signals across the process boundary; LockscreenButton.xm
// (SpringBoard) is the one that actually calls presenter.present.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <notify.h>
#import <Cephei/HBPreferences.h>

#define kLXPresentLyricsDarwinNotification "com.thatmarcel.tweaks.lyrication/presentLyrics"

@interface MRUNowPlayingView : UIView
@property (nonatomic, readonly) UIView *transportControlsView;
- (void) lx_lyricsButtonTappedFromView;
@end

@interface MRUNowPlayingViewController : UIViewController
@property (nonatomic, retain) MRUNowPlayingView *view;
@property (nonatomic) long long context; // 2 == lock screen
@end

static const long long kLXLockScreenContext = 2;

static MRUNowPlayingViewController *lx_mruOwningNowPlayingVC(UIView *view) {
    Class vcClass = objc_getClass("MRUNowPlayingViewController");
    if (!vcClass) {
        return nil;
    }
    UIResponder *responder = view.nextResponder;
    while (responder && ![responder isKindOfClass: vcClass]) {
        responder = responder.nextResponder;
    }
    return (MRUNowPlayingViewController *) responder;
}

static BOOL lx_mruIsLockScreenContext(MRUNowPlayingViewController *vc) {
    if (!vc) {
        return NO;
    }
    if (vc.context != kLXLockScreenContext) {
        return NO;
    }
    Class controlCenterClass = objc_getClass("MRUControlCenterViewController");
    if (controlCenterClass) {
        for (UIViewController *ancestor = vc; ancestor; ancestor = ancestor.parentViewController) {
            if ([ancestor isKindOfClass: controlCenterClass]) {
                return NO;
            }
        }
    }
    return YES;
}

HBPreferences *lx_mruPreferences;
UIButton *lx_mruLyricsButton;

void lx_mruLyricsButtonTapped(void) {
    UISelectionFeedbackGenerator *feedback = [[UISelectionFeedbackGenerator alloc] init];
    [feedback selectionChanged];

    notify_post(kLXPresentLyricsDarwinNotification);
}

void lx_layoutMRULyricsButton(MRUNowPlayingView *playerView) {
    if (!lx_mruLyricsButton) {
        return;
    }

    CGSize fitSize = [lx_mruLyricsButton sizeThatFits: CGSizeMake(100, 100)];
    CGFloat width = fitSize.width > 0 ? fitSize.width : 32;
    CGFloat height = fitSize.height > 0 ? fitSize.height : 32;

    CGFloat leftOffset = 24;
    CGFloat y = playerView.bounds.size.height - height - 15;

    @try {
        if ([playerView respondsToSelector: @selector(transportControlsView)]) {
            UIView *transportControls = playerView.transportControlsView;
            if (transportControls != nil && !CGRectIsEmpty(transportControls.frame)) {
                y = CGRectGetMidY(transportControls.frame) - (height / 2.0);
            }
        }
    } @catch (NSException *e) {
        // Fall back to the bottom-anchored default above.
    }

    lx_mruLyricsButton.frame = CGRectMake(leftOffset, y, width, height);
    [playerView bringSubviewToFront: lx_mruLyricsButton];
}

void lx_ensureMRULyricsButton(MRUNowPlayingView *playerView) {
    MRUNowPlayingViewController *owningVC = lx_mruOwningNowPlayingVC(playerView);

    if (![lx_mruPreferences boolForKey: @"showonlockscreen"] || !lx_mruIsLockScreenContext(owningVC)) {
        if (lx_mruLyricsButton && lx_mruLyricsButton.superview == playerView) {
            [lx_mruLyricsButton removeFromSuperview];
            lx_mruLyricsButton = nil;
        }
        return;
    }

    if (lx_mruLyricsButton && lx_mruLyricsButton.superview == playerView) {
        lx_layoutMRULyricsButton(playerView);
        return;
    }

    @try {
        if (lx_mruLyricsButton && lx_mruLyricsButton.superview) {
            [lx_mruLyricsButton removeFromSuperview];
        }
    } @catch (id ignored) { }

    lx_mruLyricsButton = [[UIButton alloc] init];
    lx_mruLyricsButton.translatesAutoresizingMaskIntoConstraints = YES;
    [lx_mruLyricsButton setTitle: @"LX" forState: UIControlStateNormal];
    [lx_mruLyricsButton setTitleColor: [[UIColor labelColor] colorWithAlphaComponent: 0.5] forState: UIControlStateNormal];
    if (lx_mruLyricsButton.titleLabel) {
        lx_mruLyricsButton.titleLabel.font = [UIFont systemFontOfSize: 24.0 weight: UIFontWeightBold];
    }

    [lx_mruLyricsButton addTarget: playerView action: @selector(lx_lyricsButtonTappedFromView) forControlEvents: UIControlEventTouchUpInside];

    [playerView addSubview: lx_mruLyricsButton];
    lx_layoutMRULyricsButton(playerView);
}

%hook MRUNowPlayingView

- (void) layoutSubviews {
    %orig;
    if (@available(iOS 16, *)) {
        lx_ensureMRULyricsButton((MRUNowPlayingView *) self);
    }
}

%new
- (void) lx_lyricsButtonTappedFromView {
    lx_mruLyricsButtonTapped();
}

%end

%ctor {
    if (@available(iOS 16, *)) {
        lx_mruPreferences = [[HBPreferences alloc] initWithIdentifier: @"com.thatmarcel.tweaks.lyrication.hbprefs"];
        // Must match LockscreenButton.xm's registerDefaults: this is a
        // separate HBPreferences instance in a separate process, so it has
        // no idea "showonlockscreen" defaults to true unless told here too -
        // without this, an untouched switch reads as unset/false and the
        // button never gets created.
        [lx_mruPreferences registerDefaults: @{
            @"showonlockscreen": @true
        }];
    }
}

# iOS UI.Notification integration

This patch starts from tag `14_0_0_GA` (`269fc733a813ea4ef0b27a36b34a63e8a5107aa0`).
The feature's provisional API `since` is 14.1.0; maintainers should adjust it to
its eventual release. It does not change the SDK's minimum iOS version.

## Design and compatibility

The native `TiUINotificationProxy` is created by the existing dynamic SDK factory.
It requires no external module, no application-managed overlay, no SwiftUI, and
no notification permission. `show()` resolves the proxy's owning Titanium scene;
optional `window` selects a host explicitly. Closed/background hosts do not show.
The host owns a transparent hit-through overlay and the registry holds weak keys
and values. Window detach, scene disconnect, and background entry remove owned
presentations and cancel their timers. Insets and layout follow the host bounds;
bottom notifications avoid a bottom-docked software keyboard. Rotation follows
the host's bounds and current safe area; capsules center in the safe-area width,
including asymmetric insets. On iOS 17+, keyboard-guide safe-area fallback is
disabled and the current host safe area is applied explicitly, preventing a
portrait bottom inset from masquerading as a visible keyboard in landscape. A constrained bottom
container follows UIKit's keyboard layout guide, including when the first toast
is created after the keyboard is already visible. Keyboard dismissal restores the
bottom safe-area position. Top notifications stay at the top safe area. Floating
or undocked iPad keyboards do not move the bottom stack. `bottomOffset` controls
the normal bottom-safe-area gap. Optional `keyboardOffset` replaces it while a
docked keyboard overlaps the host; omitting/clearing it falls back to
`bottomOffset`, preserving existing callers. Both update live, clamp negative
values to zero, and do not restart the presentation. Top placement ignores them.

The visual renderer is adapted from DesignByMind's TiToasts 0.5.0. Keep its
65-point capsule, 310-point default width, two compressed rear layers, semantic
colors, colored gradient, glass material, decelerating scale entrance and optional
bounce. The circular action starts revealing at 48 points, settles at 72, and
keeps a 12-point gap from the capsule. Full left swipes dismiss. iOS 26+ uses
UIGlassEffect; older supported systems use ultra-thin material blur. Newer APIs
have compile/runtime availability guards. Reduced Motion bypasses movement,
scaling and transition blur; VoiceOver has a Dismiss action and announcement.

Core duration constants intentionally use Android's numeric categories: SHORT=0,
LONG=1. The iOS timers are 2000/3500 ms. Other category values fall back to SHORT.
Do not pass these values through to TiToasts' millisecond timer: zero there meant
persistent. The explicit iOS `timeout` option preserves that ability (zero means
persistent; positive values are milliseconds, capped at 24 hours).

Each proxy can have one active presentation. Repeated show during visibility or
removal is ignored, and hide is idempotent. A proxy can be reused after completed;
each presentation gets a unique id. Message, position, offsets, margins and glass tint update visible presentations;
other properties apply at the next show. Click/completed payloads include `notification`
and `id`, with the standard event source. Completed adds `reason`, and fires once
after removal/stack rearrangement. First removal reason wins. SDK retention ends
at completion while callbacks may safely start another presentation.

Top/bottom are independent stacks. Properties belong to individual notifications. Position and glass tint also
update live, preserving the module's relocation and tint interactions without
recreating the presentation or restarting its timer. Geometry offsets are points on iOS. Fractional margins
add width/height-relative displacement; positive y moves inward from the selected
edge. Capsules remain within the available safe area.

## Optional iOS enhancements

See the Notification YAML for defaults/types. iOS-only additions are `hide()`,
`window`, `position`, `title`, `symbol`, `symbolWeight`, `tintColor`, `actionSymbol`, `actionSymbolWeight`,
`actionBackgroundColor`, `actionSymbolColor`, `dismissOnClick`, `timeout`,
`toastWidth`, `topOffset`, `bottomOffset`, `keyboardOffset`, `glassTintOpacity`, `softBackground`,
`entranceDuration`, `entranceScale`, `entranceBounce`, `click`, and `completed`.
`symbolWeight` and `actionSymbolWeight` independently select any of the nine SF
Symbol weights. They are case-insensitive strings captured at show time; omitted,
null or invalid values preserve the original system configuration. Applying a
weight retains the leading symbol's title1 text style and the action button's
existing size and template tint behavior.
The Android implementation is unchanged. Its standard text Toast does not gain
interactive actions or these events by sharing the Notification API name.

## Android inconsistencies and follow-up work

Observed in the 14.0.0 baseline:

| Issue | Evidence | Suggested separate Android follow-up |
| --- | --- | --- |
| Offset names differ | Notification.yml documents xOffset/yOffset; TiUINotification.java reads offsetX/offsetY | Accept documented names while retaining legacy aliases; add property-change tests before deprecation |
| Positioning is restricted by Android | TiUINotification forwards gravity/setMargin to android.widget.Toast; both setters are no-ops for text toasts targeting API 30+ | Document limitations; evaluate another foreground component separately rather than promising unsupported positioning |
| Margin semantics are misleading | YAML describes signed positional displacement; native Toast.setMargin uses fractional margins in combination with gravity | Clarify Android behavior with platform tests and examples; do not assume identical iOS geometry |
| Inheritance and hide differ from docs | YAML extends Titanium.Proxy and documents show only; NotificationProxy extends TiViewProxy, and TiUINotification implements hide via Toast.cancel | Audit actual JS exposure, document or standardize cancellation, and test before advertising parity |
| Duration values are unchecked | processProperties passes any integer directly to Toast.setDuration | Define invalid-value behavior explicitly; preserve SHORT/LONG as categories, not milliseconds |
| Existing tests miss message behavior | Fixtures use title; success path never calls finish; suite was absent from tests/Resources/app.js | This patch corrects fixtures/completion and registers the suite; Android maintainers can expand runtime assertions |

Sources:
- `android/modules/ui/src/java/ti/modules/titanium/ui/NotificationProxy.java`
- `android/modules/ui/src/java/ti/modules/titanium/ui/widget/TiUINotification.java`
- <https://developer.android.com/reference/android/widget/Toast#setGravity(int,int,int)>
- <https://developer.android.com/reference/android/widget/Toast#setMargin(float,float)>

## Validation

The integration suite is `tests/Resources/ti.ui.notification.test.js`. It tests
factory/constants, actual show, default and LONG timers, reuse, unique ids,
duplicate show/hide, interruption during entrance, timer cancellation, window
cleanup, independent positions, and symbol fallback. Manual coverage lives in
`tests/manual/notifications/`, including Classic and Alloy usage. Exercise partial
and full swipes, open-body taps, action taps, keyboard, safe areas, rotation,
light/dark mode, Reduced Motion, VoiceOver, modal and navigation windows, and
multiple scenes. Build-only success does not establish gesture/rendering behavior.

## Attribution

The reused UIKit rendering originates from TiToasts 0.5.0, MIT, Copyright (c) 2026
DesignByMind LLC (<https://github.com/designbymind/TiToasts>). Its full notice is
retained in both Swift source files. SDK integration code follows the repository
Apache-2.0 license. Do not bundle the original Kavsoft SwiftUI source or the module
binary as a dependency.

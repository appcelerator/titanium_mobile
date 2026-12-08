# SDK notification demo

Use Titanium SDK 14.0.0.GA with this patch applied. Copy `app.js` into a Classic
app's `Resources/app.js`, or use the Alloy sample below in an Alloy app. No native
module dependency is needed. This patch's provisional documented introduction
version is 14.1.0, pending the eventual upstream release.

The demo uses a full-height ScrollView, with additional scroll range at its end.
SDK-managed toast overlays float above it; their empty areas pass through touches.

1. Test the message-only core SHORT toast, then LONG duration.
2. Add three original samples and swipe the newest to reveal its circular action.
3. Compare the blue/yellow trash action, full swipe, body tap and dismiss-on-tap.
4. Switch position and add top/bottom stacks. Close a hosting window while a toast
   is visible; verify it completes and no old timers fire later.
5. With a persistent bottom toast visible, open the keyboard. The entire visible
   stack must rise above a docked keyboard and return when it closes. Dismiss all
   toasts, leave the keyboard open, then add another: it must appear above it on
   its first frame. Repeat after the prior toast completes. Top placement must
   stay at the top safe area. The samples use `bottomOffset: 12` for the normal
   position and `keyboardOffset: 24` above the keyboard. These gaps replace one
   another; they are not added. Omit `keyboardOffset` to follow `bottomOffset`. Floating iPad keyboards must not lift the stack.
6. Rotate, change appearance and toggle Reduced Motion.
7. Test a navigation detail window, modal window and separate scene; notifications
   must remain in their owning scene and disappear with their owning host.

## Alloy

The `alloy/app/` directory is a complete small Alloy example. Copy its contents
into a fresh Alloy app's `app/`, select the patched SDK, and build for iOS.

No `window.add(notification)` is required. Keep the Notification as a nonvisual
proxy alongside the Window in the Alloy document, rather than adding it as a
native child view.

```xml
<Alloy>
    <Window id="window" title="Notifications">
        <Button title="Show notification" onClick="showNotification" />
    </Window>
    <Notification id="toast" message="Changes saved"
        duration="Ti.UI.NOTIFICATION_DURATION_LONG" />
</Alloy>
```

```javascript
function showNotification() {
    $.toast.show();
}
$.window.open();
```

For optional iOS styling, pass `position: 'top'`, `title`, `symbol`, `tintColor`,
`symbolWeight`, `actionSymbolWeight`, `actionSymbol`, `actionBackgroundColor`, `actionSymbolColor` or entrance options
to `Ti.UI.createNotification()`. Register `click` and `completed` listeners on the
notification before showing. Remove owned listeners when the controller closes.
Use `timeout: 0` for persistent toasts; SDK duration SHORT is numeric zero and
still auto-dismisses. A completed proxy can be shown again with a new event id.

Symbol weights accept `ultraLight`, `thin`, `light`, `regular`, `medium`,
`semibold`, `bold`, `heavy`, or `black` (case-insensitive). Omit either weight
for the existing system appearance. The Classic demo includes a thin/bold
comparison; the Alloy sample uses a thin leading symbol and bold action.
Changes apply on the next show.

## Landscape

Enable portrait and both landscape orientations in the app's iPhone supported
orientations. The demo windows permit all three. Keep a persistent stack visible
while rotating left/right and back to portrait, then create the first toast after
rotation. Repeat with the keyboard already open and while opening/hiding it.
Normal bottomOffset must apply whenever the keyboard is hidden; keyboardOffset
replaces it only for a docked keyboard. Rotation must not complete or recreate a
toast. Placement follows the host's current safe area, including notch insets.

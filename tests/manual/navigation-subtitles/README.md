# Native navigation subtitles (iOS 26+)

Requires Node.js 22.19+ and Titanium CLI 9.1+.

Use a locally built SDK containing this change. Stock 14.0.0.GA does not expose
these properties. Create a Classic app, replace its `Resources/app.js` with the
adjacent `app.js`, then build it for an iOS 26+ device or simulator:

```sh
ti create --type app --name NavigationSubtitleDemo --id org.titanium.navigationSubtitles --platforms ios --workspace-dir /tmp --no-prompt
cp tests/manual/navigation-subtitles/app.js /tmp/NavigationSubtitleDemo/Resources/app.js
ti build --project-dir /tmp/NavigationSubtitleDemo --platform ios --sdk <patched-sdk-version>
```

For a physical device, select the appropriate application ID, provisioning profile
and signing identity as usual.

1. At the top, expect the large `All Inboxes` title and `1 Unread` subtitle.
2. Scroll down: expect the native compact title and `All Mail · 1 Unread`.
   Return to the top and repeat slowly in both directions.
3. Tap **Update** in either state. Both subtitle strings should update immediately.
4. Use each of the first four rows, scrolling down and back up after each:
   separate subtitles; a shared subtitle via `null`; an empty expanded subtitle;
   and both subtitles cleared. The first row restores separate values.
5. Open a message. It has no subtitle and must not inherit the inbox subtitle.
   Tap its button to change the inbox while hidden, then go back. The new values
   should appear. Repeat push/pop and test rotation and light/dark appearance.
6. On an older supported iOS version, the same properties should remain readable
   and writable without a crash; subtitle rendering is only available on iOS 26+.

The TableView is the window's direct content. UIKit owns title collapse/expansion;
there are no scroll listeners, custom title views or manual content insets.

/**
 * Titanium SDK
 * Copyright TiDev, Inc. 04/07/2022-Present
 * Licensed under the terms of the Apache Public License
 * Please see the LICENSE included with this distribution for details.
 */
package org.appcelerator.titanium.proxy;

import java.lang.ref.WeakReference;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

import org.appcelerator.kroll.KrollDict;
import org.appcelerator.kroll.KrollPromise;
import org.appcelerator.kroll.KrollProxy;
import org.appcelerator.kroll.annotations.Kroll;
import org.appcelerator.kroll.common.Log;
import org.appcelerator.titanium.TiActivityWindow;
import org.appcelerator.titanium.TiActivityWindows;
import org.appcelerator.titanium.TiApplication;
import org.appcelerator.titanium.TiBaseActivity;
import org.appcelerator.titanium.TiBlob;
import org.appcelerator.titanium.TiC;
import org.appcelerator.titanium.TiDimension;
import org.appcelerator.titanium.TiLaunchActivity;
import org.appcelerator.titanium.util.TiConvert;
import org.appcelerator.titanium.util.TiDeviceOrientation;
import org.appcelerator.titanium.util.TiRHelper;
import org.appcelerator.titanium.util.TiUIHelper;
import org.appcelerator.titanium.util.TiWeakList;
import org.appcelerator.titanium.view.TiAnimation;
import org.appcelerator.titanium.view.TiUIView;

import android.app.Activity;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.content.res.Configuration;
import android.graphics.Rect;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;

import androidx.core.app.ActivityOptionsCompat;
import androidx.core.util.Pair;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;

import android.view.View;
import android.view.WindowManager;
import android.view.ViewParent;

@Kroll.proxy(propertyAccessors = {
	TiC.PROPERTY_EXIT_ON_CLOSE,
	TiC.PROPERTY_FULLSCREEN,
	TiC.PROPERTY_ON_BACK,
	TiC.PROPERTY_TITLE,
	TiC.PROPERTY_TITLEID,
	TiC.PROPERTY_TITLE_ATTRIBUTES,
	TiC.PROPERTY_WINDOW_SOFT_INPUT_MODE
})
public abstract class TiWindowProxy extends TiViewProxy
{
	private static final String TAG = "TiWindowProxy";

	private static final int MSG_FIRST_ID = TiViewProxy.MSG_LAST_ID + 1;
	protected static final int MSG_LAST_ID = MSG_FIRST_ID + 999;

	private static WeakReference<TiWindowProxy> waitingForOpen;
	private final TiWeakList<KrollProxy> proxiesWaitingForActivity = new TiWeakList<>();

	protected boolean opened, opening;

	/**
	 * Set true if this window's activity was destroyed by the Android OS while this window stayed
	 * open, and is now waiting to be re-created (re-hosted) by the root activity.
	 */
	private boolean pendingRehost;

	/** Set true if this window's current activity was created to re-host this window. */
	private boolean activityRehosted;
	protected boolean isFocused;
	protected int[] orientationModes = null;
	protected TiViewProxy tabGroup;
	protected TiViewProxy tab;
	protected boolean inTab;
	protected PostOpenListener postOpenListener;
	protected boolean windowActivityCreated = false;
	protected List<Pair<View, String>> sharedElementPairs;
	public TiWindowProxy navigationWindow;
	protected KrollPromise openPromise;
	protected KrollPromise closePromise;
	private KrollDict savedActivityProperties;
	private Map<String, Object> savedActionBarState;

	public interface PostOpenListener {
		void onPostOpen(TiWindowProxy window);
	}

	public static TiWindowProxy getWaitingForOpen()
	{
		if (waitingForOpen == null) {
			return null;
		}
		return waitingForOpen.get();
	}

	public TiWindowProxy()
	{
		inTab = false;
		sharedElementPairs = new ArrayList<>();
	}

	@Override
	public TiUIView createView(Activity activity)
	{
		throw new IllegalStateException("Windows are created during open");
	}

	@Kroll.method
	@SuppressWarnings("unchecked")
	public KrollPromise<Void> open(@Kroll.argument(optional = true) Object arg)
	{
		if (opened || opening) {
			return KrollPromise.create((promise) -> {
				promise.reject(new Throwable("Window is already opened or opening."));
			});
		}
		opening = true;
		waitingForOpen = new WeakReference<>(this);

		openPromise = KrollPromise.create((promise) -> {
			KrollDict options = null;
			TiAnimation animation = null;

			if (arg != null) {
				if (arg instanceof KrollDict) {
					options = (KrollDict) arg;

				} else if (arg instanceof HashMap<?, ?>) {
					options = new KrollDict((HashMap<String, Object>) arg);

				} else if (arg instanceof TiAnimation) {
					options = new KrollDict();
					options.put("_anim", animation);
				}

			} else {
				options = new KrollDict();
			}

			// If the OS destroyed window activities which are about to be re-created, then open this
			// window after them. Otherwise the re-created windows would cover this window.
			final KrollDict finalOptions = options;
			TiActivityWindows.runAfterRehost(() -> {
				if (!opening) {
					return;
				}
				if (closePromise != null) {
					// The window was closed before it could be opened. Settle both promises instead
					// of leaving the caller hanging.
					handleOpenFailure(new Throwable("Window was closed before it could be opened."));
					closePromise.resolve(null);
					closePromise = null;
					return;
				}
				handleOpen(finalOptions);
			});
		});
		return openPromise;
	}

	/**
	 * Settles an open operation that cannot reach {@link #handlePostOpen()}.
	 * @param error reason the window could not be opened
	 */
	protected void handleOpenFailure(Throwable error)
	{
		opening = false;
		if (waitingForOpen != null && waitingForOpen.get() == this) {
			waitingForOpen = null;
		}
		if (openPromise != null) {
			openPromise.reject(error);
			openPromise = null;
		}
	}

	@Kroll.getProperty(name = "closed")
	public boolean isClosed()
	{
		return !opened && !opening;
	}

	@Kroll.getProperty(name = "focused")
	public boolean isFocused()
	{
		return isFocused;
	}

	@SuppressWarnings("unchecked")
	@Kroll.method
	public KrollPromise<Void> close(@Kroll.argument(optional = true) Object arg)
	{
		if (!(opened || opening)) {
			return KrollPromise.create((promise) -> {
				promise.reject(new Throwable("Window is not open or opening, so cannot be closed."));
			});
		}

		// A close is already in flight. "opened" stays true until the activity is destroyed, so a
		// 2nd close() call would otherwise re-run the close logic against half-torn-down state.
		// (For example, this window is already removed from TiActivityWindows and would mistake
		// itself for the last open window and suspend the app via the "exitOnClose" handling below.)
		if (closePromise != null) {
			return closePromise;
		}

		// FIXME: Can we "cancel" the open() promise if it's not finished?
		closePromise = KrollPromise.create((promise) -> {
			KrollDict options = null;
			TiAnimation animation = null;

			if (arg != null) {
				if (arg instanceof HashMap<?, ?>) {
					options = new KrollDict((HashMap<String, Object>) arg);

				} else if (arg instanceof TiAnimation) {
					options = new KrollDict();
					options.put("_anim", animation);
				}

			} else {
				options = new KrollDict();
			}

			// If this is the last Titanium window and "exitOnClose" is explicitly false, then suspend
			// the app to the background instead of closing, like onBackPressed() does for the Back
			// button. Closing would resurface the root splash activity with no content left to show.
			// Note: The decision must be deferred so that a window opened in the same JS tick
			//       (flows that close this window and immediately open another one) still
			//       closes this window normally.
			if (shouldSuspendToBackgroundOnClose()) {
				final KrollDict finalOptions = options;
				new Handler(Looper.getMainLooper()).post(() -> {
					if (shouldSuspendToBackgroundOnClose()) {
						Activity activity = getActivity();
						if (activity == null) {
							activity = TiApplication.getAppRootOrCurrentActivity();
						}
						if (activity != null) {
							activity.moveTaskToBack(true);
						}
						// The window is intentionally left open. Resolve so callers won't hang.
						promise.resolve(null);
						closePromise = null;
					} else {
						handleClose(finalOptions);
					}
				});
				return;
			}

			handleClose(options);
			// FIXME: Maybe fire the close event here and set opened to false as well, rather than leaving to subclasses?
		});
		return closePromise;
	}

	private boolean shouldSuspendToBackgroundOnClose()
	{
		// Never suspend while root activity is not allowed to exit. (Typically during a LiveView restart.)
		if (!TiBaseActivity.canFinishRoot) {
			return false;
		}

		// Does not apply to windows managed by a tab group or navigation window.
		if ((this.tab != null) || (this.navigationWindow != null)) {
			return false;
		}

		// Only applies to an open window that is the last one left.
		if (!opened || (TiActivityWindows.getWindowCount() > 1)) {
			return false;
		}

		// Does not apply if this window is no longer in the collection, such as a close already
		// in flight or a native back-out. The remaining window count then refers to OTHER open
		// windows, so this window must not mistake itself for the last one.
		if ((this instanceof TiActivityWindow activityWindow) && !TiActivityWindows.hasWindow(activityWindow)) {
			return false;
		}

		// Only applies if "exitOnClose" was explicitly set false.
		if (!hasProperty(TiC.PROPERTY_EXIT_ON_CLOSE)) {
			return false;
		}
		return !TiConvert.toBoolean(getProperty(TiC.PROPERTY_EXIT_ON_CLOSE), true);
	}

	public void closeFromActivity(boolean activityIsFinishing)
	{
		if (!opened) {
			return;
		}

		KrollDict data = null;
		if (activityIsFinishing) {
			releaseViews();
		} else {
			// If the activity is forced to destroy by Android OS due to lack of memory or
			// enabling "Don't keep activities" (TIMOB-12939), we will not release the
			// top-most view proxy (window and tabgroup).
			releaseViewsForActivityForcedToDestroy();
			data = new KrollDict();
			data.put("_closeFromActivityForcedToDestroy", true);
		}
		opened = false;
		activity = null;

		// Once the window's activity is destroyed we will fire the close event.
		// And it will dispose the handler of the window in the JS if the activity
		// is not forced to destroy.
		fireSyncEvent(TiC.EVENT_CLOSE, data);
		if (closePromise != null) {
			closePromise.resolve(null);
			closePromise = null; // FIXME: call release() first?
		}
	}

	/**
	 * Detaches this window from its activity after the Android OS destroyed the activity while this
	 * window was still open. This happens when an intent clears all activities above the Titanium
	 * root activity, such as a launcher intent with the FLAG_ACTIVITY_CLEAR_TOP flag.
	 * <p>
	 * The window is kept open from JavaScript's point of view and its views are released so that it
	 * can be re-attached to a new activity later on. This allows the app's UI to be restored without
	 * restarting the JavaScript runtime.
	 * @return
	 * Returns true if this window has been detached and is now waiting to be re-hosted.
	 * <p>
	 * Returns false if this window is not open or is already waiting to be re-hosted.
	 */
	public boolean detachForRehost()
	{
		// Validate.
		if (!opened || pendingRehost) {
			return false;
		}

		// Release the views belonging to the destroyed activity.
		// Note: This keeps the "tab" and "tabGroup" references of a tab group's windows.
		releaseViewsForActivityForcedToDestroy();

		// Clear the destroyed activity reference and ready this proxy for re-hosting.
		activity = null;
		onDetachedFromActivity();
		pendingRehost = true;
		return true;
	}

	/**
	 * Invoked after this window's activity reference has been cleared by detachForRehost().
	 * Subclasses that track the activity with their own reference are to clear it here.
	 */
	protected void onDetachedFromActivity()
	{
	}

	/**
	 * Determines if this window is open, but its activity was destroyed by the OS.
	 * @return true if this window is waiting to be re-hosted in a new activity.
	 */
	public boolean isPendingRehost()
	{
		return opened && pendingRehost;
	}

	/**
	 * Determines if this window's activity is currently being re-created to re-host this window.
	 * Clears the pending re-host flag.
	 * @return true if the activity being created is re-hosting this window.
	 */
	protected boolean consumePendingRehost()
	{
		boolean isRehosting = pendingRehost;
		pendingRehost = false;
		activityRehosted = isRehosting;
		return isRehosting;
	}

	/**
	 * Determines if this window's current activity was created to re-host this window after the
	 * Android OS destroyed its previous activity.
	 * @return true if the current activity is a re-host.
	 */
	public boolean wasActivityRehosted()
	{
		return activityRehosted;
	}

	/**
	 * Cancels a pending re-host and closes this window.
	 */
	public void cancelPendingRehost()
	{
		if (!pendingRehost) {
			return;
		}
		pendingRehost = false;
		if (opened) {
			closeFromActivity(true);
		}
	}

	public void addProxyWaitingForActivity(KrollProxy waitingProxy)
	{
		proxiesWaitingForActivity.add(new WeakReference<>(waitingProxy));
	}

	protected void releaseViewsForActivityForcedToDestroy()
	{
		releaseViews();
	}

	@Kroll.setProperty(name = "tab")
	public void setTabProxy(TiViewProxy tabProxy)
	{
		setParent(tabProxy);
		this.tab = tabProxy;
	}
	@Kroll.getProperty(name = "tab")
	public TiViewProxy getTabProxy()
	{
		return this.tab;
	}

	@Kroll.setProperty(name = "tabGroup")
	public void setTabGroupProxy(TiViewProxy tabGroupProxy)
	{
		this.tabGroup = tabGroupProxy;
	}

	@Kroll.getProperty(name = "tabGroup")
	public TiViewProxy getTabGroupProxy()
	{
		return this.tabGroup;
	}

	public void setPostOpenListener(PostOpenListener listener)
	{
		this.postOpenListener = listener;
	}

	public TiBlob handleToImage()
	{
		KrollDict d = TiUIHelper.viewToImage(new KrollDict(), getActivity().getWindow().getDecorView());
		return TiUIHelper.getImageFromDict(d);
	}

	/**
	 * Stores the state of an activity that the OS is about to destroy and recreate, such as on a
	 * dark/light theme switch. Re-applied to the new activity by restoreActivityState().
	 * @param activityProperties Copy of the old ActivityProxy's properties (onCreateOptionsMenu, etc.).
	 * @param actionBarState State from ActionBarProxy.getStateToRestore(). Can be null.
	 */
	public void setSavedActivityState(KrollDict activityProperties, Map<String, Object> actionBarState)
	{
		this.savedActivityProperties = activityProperties;
		this.savedActionBarState = actionBarState;
	}

	/**
	 * Re-applies the ActivityProxy properties and ActionBar state saved from the previous activity
	 * to the new activity. Must be called after the new activity's content view and title have been
	 * set up, but before the "open" event fires so JavaScript can still override it.
	 */
	protected void restoreActivityState()
	{
		KrollDict activityProperties = this.savedActivityProperties;
		Map<String, Object> actionBarState = this.savedActionBarState;
		this.savedActivityProperties = null;
		this.savedActionBarState = null;
		if ((activityProperties == null) && (actionBarState == null)) {
			return;
		}
		Activity activity = getActivity();
		if (!(activity instanceof TiBaseActivity tiActivity)) {
			return;
		}
		ActivityProxy activityProxy = tiActivity.getActivityProxy();
		if (activityProxy == null) {
			return;
		}
		if ((activityProperties != null) && !activityProperties.isEmpty()) {
			activityProxy.extend(activityProperties);
		}
		if ((actionBarState != null) && !actionBarState.isEmpty()) {
			ActionBarProxy actionBarProxy = activityProxy.getActionBar();
			if (actionBarProxy != null) {
				actionBarProxy.restoreState(actionBarState);
			}
		}
	}

	/*
	 * Called when the window's activity has been created.
	 */
	public void onWindowActivityCreated()
	{
		windowActivityCreated = true;

		synchronized (proxiesWaitingForActivity.synchronizedList())
		{
			for (KrollProxy proxy : proxiesWaitingForActivity.nonNull()) {
				try {
					proxy.attachActivityLifecycle(getActivity());
				} catch (Throwable t) {
					Log.e(TAG, "Error attaching activity to proxy: " + t.getMessage(), t);
				}
			}
		}

		// Make sure the activity opens according to any orientation modes
		// set on the window before the activity was actually created.
		if (orientationModes != null) {
			setOrientationModes(orientationModes);
		}
	}

	/**
	 * Called when the window gained or lost focus.
	 *
	 * Default implementation will fire "focus" and "blur" events
	 * when the focus state has changed.
	 *
	 * @param focused true if focus was gained
	 */
	public void onWindowFocusChange(boolean focused)
	{
		this.isFocused = focused;
		fireEvent((focused) ? TiC.EVENT_FOCUS : TiC.EVENT_BLUR, null, false);
	}

	public void fireSafeAreaChangedEvent()
	{
		TiUIHelper.firePostLayoutEvent(this);
	}

	@Kroll.setProperty
	public void setLeftNavButton(Object button)
	{
		Log.w(TAG, "setLeftNavButton not supported in Android");
	}

	@Kroll.setProperty
	public void setOrientationModes(int[] modes)
	{
		int activityOrientationMode = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED;
		boolean hasPortrait = false;
		boolean hasPortraitReverse = false;
		boolean hasLandscape = false;
		boolean hasLandscapeReverse = false;

		// Store the given orientation modes.
		orientationModes = modes;

		// Fetch the activity to apply orientation modes to.
		Activity activity = getActivity();
		if (activity == null) {
			return;
		}

		// Convert given Titanium orientation modes to an Android orientation identifier.
		if (modes != null) {
			// look through orientation modes and determine what has been set
			for (int i = 0; i < orientationModes.length; i++) {
				int integerId = orientationModes[i];
				TiDeviceOrientation orientation = TiDeviceOrientation.fromTiIntId(integerId);
				if (orientation != null) {
					switch (orientation) {
						case PORTRAIT:
							hasPortrait = true;
							break;
						case UPSIDE_PORTRAIT:
							hasPortraitReverse = true;
							break;
						case LANDSCAPE_RIGHT:
							hasLandscape = true;
							break;
						case LANDSCAPE_LEFT:
							hasLandscapeReverse = true;
							break;
						default:
							Log.w(TAG, "'orientationMode' cannot be set to: " + orientation.toTiConstantName());
							break;
					}
				} else {
					Log.w(TAG, "'orientationMode' was given unknown value: " + integerId);
				}
			}

			// determine if we have a valid activity orientation mode based on provided modes list
			if (orientationModes.length == 0) {
				activityOrientationMode = ActivityInfo.SCREEN_ORIENTATION_SENSOR;
			} else if ((hasPortrait || hasPortraitReverse) && (hasLandscape || hasLandscapeReverse)) {
				activityOrientationMode = ActivityInfo.SCREEN_ORIENTATION_SENSOR;
			} else if (hasPortrait && hasPortraitReverse) {
				activityOrientationMode = ActivityInfo.SCREEN_ORIENTATION_SENSOR_PORTRAIT;
			} else if (hasLandscape && hasLandscapeReverse) {
				activityOrientationMode = ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE;
			} else if (hasPortrait) {
				activityOrientationMode = ActivityInfo.SCREEN_ORIENTATION_PORTRAIT;
			} else if (hasPortraitReverse) {
				activityOrientationMode = ActivityInfo.SCREEN_ORIENTATION_REVERSE_PORTRAIT;
			} else if (hasLandscape) {
				activityOrientationMode = ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE;
			} else if (hasLandscapeReverse) {
				activityOrientationMode = ActivityInfo.SCREEN_ORIENTATION_REVERSE_LANDSCAPE;
			}
		} else if (activity instanceof TiBaseActivity) {
			activityOrientationMode = ((TiBaseActivity) activity).getOriginalOrientationMode();
		}

		// Attempt to change the activity's orientation setting.
		// Note: A semi-transparent activity cannot be assigned a fixed orientation. Will throw an exception.
		// Note: Android 16 (API 36) ignores fixed orientation on large screens (>600dp) for apps targeting API 36.
		try {
			if (Build.VERSION.SDK_INT >= 36 && isFixedOrientation(activityOrientationMode)) {
				Configuration config = activity.getResources().getConfiguration();
				int smallestScreenWidthDp = config.smallestScreenWidthDp;
				if (smallestScreenWidthDp > 600) {
					Log.w(TAG, "Fixed orientation is not supported on large screens (smallest width: "
						+ smallestScreenWidthDp + "dp). Orientation request will be ignored on Android 16+.");
				}
			}
			activity.setRequestedOrientation(activityOrientationMode);
		} catch (Exception ex) {
			Log.e(TAG, ex.getMessage());
		}
	}

	@Kroll.getProperty
	public int[] getOrientationModes()
	{
		return orientationModes;
	}

	// Expose the method and property here, instead of in KrollProxy
	@Kroll.method(name = "getActivity")
	@Kroll.getProperty(name = "_internalActivity")
	public ActivityProxy getActivityProxy()
	{
		return super.getActivityProxy();
	}

	@Kroll.method(name = "_getWindowActivityProxy")
	public ActivityProxy getWindowActivityProxy()
	{
		if (opened) {
			return super.getActivityProxy();
		} else {
			return null;
		}
	}

	@Kroll.getProperty
	public KrollDict getSafeAreaPadding()
	{
		// Initialize safe-area padding to zero. (ie: no padding)
		double paddingLeft = 0;
		double paddingTop = 0;
		double paddingRight = 0;
		double paddingBottom = 0;

		// Fetch safe-area from activity. (Returned safe-area is relative to root decor view.)
		Rect safeAreaRect = null;
		Activity activity = getActivity();
		if (activity instanceof TiBaseActivity) {
			safeAreaRect = ((TiBaseActivity) activity).getSafeAreaRect();
		}

		// Fetch content view that the safe-area should be made relative to.
		View contentView = null;
		if (this.tabGroup != null) {
			// This window is displayed within a TabGroup. Use the TabGroup's container view.
			// Note: Don't use this window's content view because if its tab is not currently selected,
			//       then this window's view coordinates will be offscreen and won't intersect safe-area.
			TiUIView uiView = this.tabGroup.peekView();
			if (uiView != null) {
				contentView = uiView.getNativeView();
			}
		}
		if ((contentView == null) && (this.view != null)) {
			// Use this window's content view.
			contentView = this.view.getNativeView();
		}

		// Calculate safe-area padding relative to content view.
		if ((contentView != null) && (safeAreaRect != null)) {
			// Get the content view's x/y position relative to window's root decor view.
			// Note: Do not use the getLocationInWindow() method, because it'll fetch the view's current position
			//       during transition animations. Such as when the ActionBar is being shown/hidden.
			int contentX = contentView.getLeft();
			int contentY = contentView.getTop();
			{
				ViewParent viewParent = contentView.getParent();
				for (; viewParent instanceof View; viewParent = viewParent.getParent()) {
					View view = (View) viewParent;
					contentX += view.getLeft() - view.getScrollX();
					contentY += view.getTop() - view.getScrollY();
				}
			}

			// Convert safe-area coordinates to be relative to content view.
			safeAreaRect.offset(-contentX, -contentY);

			// Calculate the safe-area padding relative to the content view.
			// Do not allow the padding to be less than zero on any side.
			paddingLeft = (double) Math.max(safeAreaRect.left, 0);
			paddingTop = (double) Math.max(safeAreaRect.top, 0);
			paddingRight = (double) Math.max(contentView.getWidth() - safeAreaRect.right, 0);
			paddingBottom = (double) Math.max(contentView.getHeight() - safeAreaRect.bottom, 0);

			// Convert padding values from pixels to Titanium's default units.
			TiDimension leftDimension = new TiDimension(paddingLeft, TiDimension.TYPE_LEFT);
			TiDimension topDimension = new TiDimension(paddingTop, TiDimension.TYPE_TOP);
			TiDimension rightDimension = new TiDimension(paddingRight, TiDimension.TYPE_RIGHT);
			TiDimension bottomDimension = new TiDimension(paddingBottom, TiDimension.TYPE_BOTTOM);
			paddingLeft = leftDimension.getAsDefault(contentView);
			paddingTop = topDimension.getAsDefault(contentView);
			paddingRight = rightDimension.getAsDefault(contentView);
			paddingBottom = bottomDimension.getAsDefault(contentView);
		}

		// Return the result via a Titanium "ViewPadding" dictionary.
		KrollDict dictionary = new KrollDict();
		dictionary.put(TiC.PROPERTY_LEFT, paddingLeft);
		dictionary.put(TiC.PROPERTY_TOP, paddingTop);
		dictionary.put(TiC.PROPERTY_RIGHT, paddingRight);
		dictionary.put(TiC.PROPERTY_BOTTOM, paddingBottom);
		return dictionary;
	}

	protected abstract void handleOpen(KrollDict options);
	protected abstract void handleClose(@NonNull KrollDict options);
	protected abstract Activity getWindowActivity();

	/**
	 * Sub-classes will need to call handlePostOpen after their window is visible
	 * so any pending dialogs can successfully show after the window is opened
	 */
	protected void handlePostOpen()
	{
		if (postOpenListener != null) {
			getMainHandler().post(() -> {
				postOpenListener.onPostOpen(TiWindowProxy.this);
			});
		}

		if (waitingForOpen != null && waitingForOpen.get() == this) {
			waitingForOpen = null;
		}

		View nativeView = view.getNativeView();

		// Make sure we draw the view during the layout pass. This does not seem to cause another layout pass. We need
		// to force the view to be drawn due to TIMOB-7685
		if (nativeView != null) {
			nativeView.postInvalidate();
		}

		if (openPromise != null) {
			openPromise.resolve(null);
			openPromise = null;
		}
	}

	protected void fillIntent(Activity activity, Intent intent)
	{
		boolean accessibilityHidden = TiConvert.toBoolean(getProperty(TiC.PROPERTY_ACCESSIBILITY_HIDDEN), false);
		intent.putExtra(TiC.PROPERTY_ACCESSIBILITY_HIDDEN, accessibilityHidden);

		int windowFlags = 0;
		if (hasProperty(TiC.PROPERTY_WINDOW_FLAGS)) {
			windowFlags = TiConvert.toInt(getProperty(TiC.PROPERTY_WINDOW_FLAGS), 0);
		}

		//Set the fullscreen flag
		if (hasProperty(TiC.PROPERTY_FULLSCREEN)) {
			boolean flagVal = TiConvert.toBoolean(getProperty(TiC.PROPERTY_FULLSCREEN), false);
			if (flagVal) {
				intent.putExtra(TiC.PROPERTY_FULLSCREEN, flagVal);
				windowFlags = windowFlags | WindowManager.LayoutParams.FLAG_FULLSCREEN;
			}
		}

		//Set the secure flag
		if (hasProperty(TiC.PROPERTY_FLAG_SECURE)) {
			boolean flagVal = TiConvert.toBoolean(getProperty(TiC.PROPERTY_FLAG_SECURE), false);
			if (flagVal) {
				windowFlags = windowFlags | WindowManager.LayoutParams.FLAG_SECURE;
			}
		}

		//Stuff flags in intent
		intent.putExtra(TiC.PROPERTY_WINDOW_FLAGS, windowFlags);

		if (hasProperty(TiC.PROPERTY_WINDOW_SOFT_INPUT_MODE)) {
			intent.putExtra(TiC.PROPERTY_WINDOW_SOFT_INPUT_MODE,
							TiConvert.toInt(getProperty(TiC.PROPERTY_WINDOW_SOFT_INPUT_MODE), -1));
		}

		if (hasProperty(TiC.PROPERTY_EXTEND_SAFE_AREA)) {
			boolean value = TiConvert.toBoolean(getProperty(TiC.PROPERTY_EXTEND_SAFE_AREA), false);
			intent.putExtra(TiC.PROPERTY_EXTEND_SAFE_AREA, value);
		}

		if (hasProperty(TiC.PROPERTY_EXIT_ON_CLOSE)) {
			// Use proxy's assigned "exitOnClose" property setting.
			boolean exitOnClose = TiConvert.toBoolean(getProperty(TiC.PROPERTY_EXIT_ON_CLOSE), false);
			intent.putExtra(TiC.INTENT_PROPERTY_FINISH_ROOT, exitOnClose);
		} else if (activity.isTaskRoot() || (activity == TiApplication.getInstance().getRootActivity())) {
			// We're opening child activity from Titanium root activity. Have it exit out of app by default.
			// Note: If launched via startActivityForResult(), then root activity won't be the task's root.
			intent.putExtra(TiC.INTENT_PROPERTY_FINISH_ROOT, true);

			// Set default value on first window proxy also if not already set above.
			setProperty(TiC.PROPERTY_EXIT_ON_CLOSE, true);
		}

		// Set the theme property
		if (hasProperty(TiC.PROPERTY_THEME)) {
			String theme = TiConvert.toString(getProperty(TiC.PROPERTY_THEME));
			if (theme != null) {
				try {
					intent.putExtra(TiC.PROPERTY_THEME,
									TiRHelper.getResource("style." + theme.replaceAll("[^A-Za-z0-9_]", "_")));
				} catch (Exception e) {
					Log.w(TAG, "Cannot find the theme: " + theme);
				}
			}
		}

		// Pass status bar color to activity intent so it can be applied before super.onCreate().
		if (hasProperty(TiC.PROPERTY_STATUS_BAR_COLOR)) {
			intent.putExtra(TiC.PROPERTY_STATUS_BAR_COLOR,
				TiConvert.toString(getProperty(TiC.PROPERTY_STATUS_BAR_COLOR)));
		}

		// Pass "navBarHidden" to the activity intent so the ActionBar can be hidden during
		// activity creation, before the first frame is drawn.
		if (hasProperty(TiC.PROPERTY_NAV_BAR_HIDDEN)) {
			boolean navBarHidden = TiConvert.toBoolean(getProperty(TiC.PROPERTY_NAV_BAR_HIDDEN), false);
			if (navBarHidden) {
				intent.putExtra(TiC.PROPERTY_NAV_BAR_HIDDEN, true);
			}
		}
	}

	@Kroll.getProperty
	public int getOrientation()
	{
		return TiDeviceOrientation.fromDefaultDisplay().toTiIntId();
	}

	@Override
	public KrollProxy getParentForBubbling()
	{
		// No events bubble up to decor view.
		if (getParent() instanceof DecorViewProxy) {
			return null;
		}
		return super.getParentForBubbling();
	}

	@Kroll.method
	public void addSharedElement(TiViewProxy view, String transitionName)
	{
		TiUIView v = view.peekView();
		if (v != null) {
			Pair<View, String> p = new Pair<>(v.getNativeView(), transitionName);
			sharedElementPairs.add(p);
		}
	}

	@Kroll.method
	public void removeAllSharedElements()
	{
		sharedElementPairs.clear();
	}

	@Kroll.getProperty
	public TiWindowProxy getNavigationWindow()
	{
		return navigationWindow;
	}

	public void setNavigationWindow(TiWindowProxy navigationWindow)
	{
		this.navigationWindow = navigationWindow;
	}

	/**
	 * Helper method to create an activity options bundle.
	 * @param activity The activity on which options bundle should be created.
	 * @return The Bundle or null.
	 */
	@SuppressWarnings("unchecked")
	@Nullable
	protected Bundle createActivityOptionsBundle(Activity activity)
	{
		ActivityOptionsCompat options = null;

		// Do NOT apply transitions to launch activity.
		if (hasActivityTransitions() && !(activity instanceof TiLaunchActivity)) {
			if (!sharedElementPairs.isEmpty()) {
				options = ActivityOptionsCompat.makeSceneTransitionAnimation(
					activity, sharedElementPairs.toArray(new Pair[0]));
			} else {
				options = ActivityOptionsCompat.makeSceneTransitionAnimation(activity);
			}
		} else {
			options = ActivityOptionsCompat.makeBasic();
		}
		return (options != null) ? options.toBundle() : null;
	}

	/**
	 * @return true if this window has activity transitions
	 */
	protected boolean hasActivityTransitions()
	{
		// Don't do transition if "animated" property was set false.
		boolean isAnimated = TiConvert.toBoolean(getProperty(TiC.PROPERTY_ANIMATED), true);
		if (!isAnimated) {
			return false;
		}

		// Do activity transition if at least 1 shared element has been configured.
		// Note: It doesn't matter if transition animation properties were assigned.
		//       System will do default transition animation if not assign to window proxy.
		if ((this.sharedElementPairs != null) && (this.sharedElementPairs.size() > 0)) {
			return true;
		}

		// Do activity transition if at least 1 transition property was assigned to proxy.
		if (hasPropertyAndNotNull(TiC.PROPERTY_ENTER_TRANSITION) || hasPropertyAndNotNull(TiC.PROPERTY_EXIT_TRANSITION)
			|| hasPropertyAndNotNull(TiC.PROPERTY_RETURN_TRANSITION)
			|| hasPropertyAndNotNull(TiC.PROPERTY_REENTER_TRANSITION)
			|| hasPropertyAndNotNull(TiC.PROPERTY_SHARED_ELEMENT_ENTER_TRANSITION)
			|| hasPropertyAndNotNull(TiC.PROPERTY_SHARED_ELEMENT_EXIT_TRANSITION)
			|| hasPropertyAndNotNull(TiC.PROPERTY_SHARED_ELEMENT_REENTER_TRANSITION)
			|| hasPropertyAndNotNull(TiC.PROPERTY_SHARED_ELEMENT_RETURN_TRANSITION)) {
			return true;
		}

		// Don't do activity transition.
		return false;
	}

	/**
	 * Checks if the given orientation mode locks to a single orientation (not sensor/user/unspecified).
	 * Used to detect orientation restrictions on Android 16+ large screen devices.
	 */
	private boolean isFixedOrientation(int orientationMode)
	{
		return orientationMode == ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
			|| orientationMode == ActivityInfo.SCREEN_ORIENTATION_REVERSE_PORTRAIT
			|| orientationMode == ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE
			|| orientationMode == ActivityInfo.SCREEN_ORIENTATION_REVERSE_LANDSCAPE
			|| orientationMode == ActivityInfo.SCREEN_ORIENTATION_SENSOR_PORTRAIT
			|| orientationMode == ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
			|| orientationMode == ActivityInfo.SCREEN_ORIENTATION_USER_PORTRAIT
			|| orientationMode == ActivityInfo.SCREEN_ORIENTATION_USER_LANDSCAPE;
	}
}

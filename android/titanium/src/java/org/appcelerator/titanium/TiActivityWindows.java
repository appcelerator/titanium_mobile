/**
 * Titanium SDK
 * Copyright TiDev, Inc. 04/07/2022-Present
 * Licensed under the terms of the Apache Public License
 * Please see the LICENSE included with this distribution for details.
 */
package org.appcelerator.titanium;

import java.util.ArrayList;
import java.util.HashMap;

import org.appcelerator.kroll.common.Log;
import org.appcelerator.titanium.proxy.TiWindowProxy;

import android.app.Activity;
import android.content.Intent;
import android.os.Bundle;

/**
 * A registry for TiBaseActivity<->Window creation logic.
 */
public final class TiActivityWindows
{
	public static final int INVALID_WINDOW_ID = -1;

	private static final String TAG = "TiActivityWindows";

	private static int nextWindowId = 1;
	private static final HashMap<Integer, TiActivityWindow> windowMap = new HashMap<>(32);

	/**
	 * Window activities that were destroyed by the Android OS while their window proxies were still
	 * open, and are now waiting to be re-created (re-hosted) by the root activity.
	 */
	private static final ArrayList<PendingRehost> pendingRehosts = new ArrayList<>(8);

	/** Window opens that wait for the pending re-hosts, so that they end up on top of them. */
	private static final ArrayList<Runnable> afterRehostRunnables = new ArrayList<>(4);

	/** Set true while window activities are re-created one at a time. */
	private static boolean isRehostInProgress;

	private TiActivityWindows()
	{
	}

	/** Holds info needed to re-create the activity of a window that the OS destroyed. */
	private static final class PendingRehost
	{
		final int windowId;
		final Intent launchIntent;

		PendingRehost(int windowId, Intent launchIntent)
		{
			this.windowId = windowId;
			this.launchIntent = launchIntent;
		}
	}

	public static int addWindow(TiActivityWindow window)
	{
		// Validate argument.
		if (window == null) {
			return INVALID_WINDOW_ID;
		}

		// Do not continue if window has already been added to the collection.
		// Instead, return its already assigned ID.
		for (HashMap.Entry<Integer, TiActivityWindow> nextEntry : windowMap.entrySet()) {
			if ((nextEntry != null) && (nextEntry.getValue() == window)) {
				return nextEntry.getKey();
			}
		}

		// Generate a unique ID for the given window.
		int windowId = nextWindowId;
		while ((windowId == INVALID_WINDOW_ID) || windowMap.containsKey(windowId)) {
			windowId++;
		}
		nextWindowId = windowId + 1;

		// Add the window to the collection.
		windowMap.put(windowId, window);
		return windowId;
	}

	public static void windowCreated(TiBaseActivity activity, int windowId, Bundle savedInstanceState)
	{
		TiActivityWindow window = windowMap.get(windowId);
		if (window != null) {
			window.windowCreated(activity, savedInstanceState);
		}
	}

	public static void removeWindow(TiActivityWindow window)
	{
		if (window != null) {
			for (HashMap.Entry<Integer, TiActivityWindow> nextEntry : windowMap.entrySet()) {
				if ((nextEntry != null) && (nextEntry.getValue() == window)) {
					windowMap.remove(nextEntry.getKey());
					removePendingRehost(nextEntry.getKey());
					break;
				}
			}
		}
	}

	public static void removeWindow(int windowId)
	{
		if (windowId != INVALID_WINDOW_ID) {
			windowMap.remove(windowId);
			removePendingRehost(windowId);
		}
	}

	public static boolean hasWindow(int windowId)
	{
		return (windowMap.get(windowId) != null);
	}

	public static boolean hasWindow(TiActivityWindow window)
	{
		return (window != null) && windowMap.containsValue(window);
	}

	public static int getWindowCount()
	{
		return windowMap.size();
	}

	/**
	 * Queues the given window activity to be re-created once the root activity is resumed again.
	 * <p>
	 * To be called by TiBaseActivity.onDestroy() after it has detached a window from an activity
	 * that the Android OS destroyed without closing the window.
	 * @param windowId ID of the window whose activity is to be re-created.
	 * @param launchIntent Intent the activity was originally launched with. A copy is stored.
	 */
	public static void addPendingRehost(int windowId, Intent launchIntent)
	{
		// Validate arguments.
		if ((windowId == INVALID_WINDOW_ID) || (launchIntent == null)) {
			return;
		}
		if (hasWindow(windowId) == false) {
			return;
		}

		// Do not add the same window twice.
		for (int index = 0; index < pendingRehosts.size(); index++) {
			if (pendingRehosts.get(index).windowId == windowId) {
				return;
			}
		}
		pendingRehosts.add(new PendingRehost(windowId, new Intent(launchIntent)));
	}

	/**
	 * Determines if there are any windows waiting to be re-hosted.
	 * @return true if at least 1 window activity needs to be re-created.
	 */
	public static boolean hasPendingRehosts()
	{
		return !pendingRehosts.isEmpty();
	}

	/**
	 * Runs the given window open after all pending window activities have been re-created.
	 * This keeps a window that is opened in the meantime, such as by a "newintent" event handler,
	 * on top of the re-created windows.
	 * <p>
	 * Runs it immediately if no re-host is about to happen.
	 * @param runnable The runnable which opens a window. Can be null.
	 */
	public static void runAfterRehost(Runnable runnable)
	{
		if (runnable == null) {
			return;
		}

		// Only wait if a re-host is about to happen. This is the case if the root activity is
		// resumed or if this class is in the middle of re-creating the window activities.
		boolean isRehostImminent = false;
		if (!pendingRehosts.isEmpty()) {
			TiRootActivity rootActivity = TiApplication.getInstance().getRootActivity();
			isRehostImminent = isRehostInProgress || ((rootActivity != null) && rootActivity.isActivityResumed());
		}
		if (isRehostImminent) {
			afterRehostRunnables.add(runnable);
		} else {
			runnable.run();
		}
	}

	/** Runs the waiting window opens if there is nothing left to re-host. */
	private static void runAfterRehostRunnablesIfDone()
	{
		if (!pendingRehosts.isEmpty()) {
			return;
		}
		isRehostInProgress = false;
		if (afterRehostRunnables.isEmpty()) {
			return;
		}
		ArrayList<Runnable> runnables = new ArrayList<>(afterRehostRunnables);
		afterRehostRunnables.clear();
		for (Runnable next : runnables) {
			try {
				next.run();
			} catch (Exception ex) {
				Log.e(TAG, "Failed to open a window after the re-host.", ex);
			}
		}
	}

	/**
	 * Removes the given window from the pending re-host collection.
	 * @param window Window to remove. Can be null.
	 */
	public static void removePendingRehost(TiActivityWindow window)
	{
		if (window != null) {
			for (HashMap.Entry<Integer, TiActivityWindow> nextEntry : windowMap.entrySet()) {
				if ((nextEntry != null) && (nextEntry.getValue() == window)) {
					removePendingRehost(nextEntry.getKey());
					break;
				}
			}
		}
	}

	/**
	 * Removes the given window ID from the pending re-host collection.
	 * @param windowId ID of the window to remove.
	 */
	public static void removePendingRehost(int windowId)
	{
		for (int index = pendingRehosts.size() - 1; index >= 0; index--) {
			if (pendingRehosts.get(index).windowId == windowId) {
				pendingRehosts.remove(index);
			}
		}
		runAfterRehostRunnablesIfDone();
	}

	/**
	 * Closes all windows that are waiting to be re-hosted. To be called when they can no longer be
	 * re-created, such as when the root activity is being destroyed.
	 */
	public static void closePendingRehosts()
	{
		if (pendingRehosts.isEmpty()) {
			return;
		}

		// Fetch a copy of the collection. Closing a window can modify the collections.
		ArrayList<PendingRehost> windowsToClose = new ArrayList<>(pendingRehosts);
		pendingRehosts.clear();
		for (PendingRehost next : windowsToClose) {
			TiActivityWindow window = windowMap.remove(next.windowId);
			if (window instanceof TiWindowProxy windowProxy) {
				windowProxy.cancelPendingRehost();
			}
		}
		runAfterRehostRunnablesIfDone();
	}

	/**
	 * Re-creates the activity of the bottom-most window that was destroyed by the OS while it was
	 * still open. The other destroyed window activities are re-created on top of it, one at a time,
	 * as each re-created activity reaches its onCreate() method.
	 * @param activity Activity (normally the root activity) to launch the window activity from.
	 * @return true if a window activity was re-created.
	 */
	public static boolean rehostNextPendingWindow(Activity activity)
	{
		// Validate.
		if ((activity == null) || pendingRehosts.isEmpty()) {
			return false;
		}

		// Find the bottom-most window that still needs its activity to be re-created.
		// Note: Window IDs are assigned in the order the windows were opened, which matches their
		//       order in the activity stack.
		PendingRehost nextToRehost = null;
		for (int index = pendingRehosts.size() - 1; index >= 0; index--) {
			PendingRehost next = pendingRehosts.get(index);
			TiActivityWindow window = windowMap.get(next.windowId);
			if (!(window instanceof TiWindowProxy windowProxy) || !windowProxy.isPendingRehost()) {
				// This window was closed before it could be re-hosted. Drop it from the collection.
				Log.d(TAG, "Skipping re-host of window " + next.windowId
					+ ". Still registered: " + hasWindow(next.windowId), Log.DEBUG_MODE);
				pendingRehosts.remove(index);
				continue;
			}
			if ((nextToRehost == null) || (next.windowId < nextToRehost.windowId)) {
				nextToRehost = next;
			}
		}
		if (nextToRehost == null) {
			runAfterRehostRunnablesIfDone();
			return false;
		}
		pendingRehosts.remove(nextToRehost);
		isRehostInProgress = true;

		// Re-create the window activity.
		try {
			Intent intent = new Intent(nextToRehost.launchIntent);
			intent.addFlags(Intent.FLAG_ACTIVITY_NO_ANIMATION);
			activity.startActivity(intent);

			// Activities are stacked in the order they are started. So, windows that waited for
			// the re-host can be opened as soon as the last window activity has been started.
			runAfterRehostRunnablesIfDone();
			return true;
		} catch (Exception ex) {
			Log.e(TAG, "Failed to re-create window activity: " + nextToRehost.windowId, ex);
			TiActivityWindow window = windowMap.get(nextToRehost.windowId);
			removeWindow(nextToRehost.windowId);
			if (window instanceof TiWindowProxy windowProxy) {
				windowProxy.cancelPendingRehost();
			}
			runAfterRehostRunnablesIfDone();
			return false;
		}
	}

	public static void dispose()
	{
		pendingRehosts.clear();
		afterRehostRunnables.clear();
		isRehostInProgress = false;
		windowMap.clear();
	}
}

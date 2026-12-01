/**
 * Titanium SDK
 * Copyright TiDev, Inc. 04/07/2022-Present
 * Licensed under the terms of the Apache Public License
 * Please see the LICENSE included with this distribution for details.
 */
package org.appcelerator.titanium.proxy;

import java.util.List;

import org.appcelerator.kroll.KrollDict;
import org.appcelerator.kroll.KrollFunction;
import org.appcelerator.kroll.KrollObject;
import org.appcelerator.kroll.KrollPropertyChange;
import org.appcelerator.kroll.KrollProxy;
import org.appcelerator.kroll.KrollProxyListener;
import org.appcelerator.kroll.annotations.Kroll;
import org.appcelerator.kroll.common.Log;
import org.appcelerator.titanium.TiApplication;
import org.appcelerator.titanium.TiBaseActivity;
import org.appcelerator.titanium.TiC;
import org.appcelerator.titanium.util.TiActivityResultHandler;
import org.appcelerator.titanium.util.TiActivitySupport;
import org.appcelerator.titanium.util.TiActivitySupportHelper;

import android.app.Activity;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.content.res.Configuration;
import android.os.Build;
import androidx.appcompat.app.AppCompatActivity;
import androidx.appcompat.widget.Toolbar;

@Kroll.proxy(propertyAccessors = {
	TiC.PROPERTY_SUPPORT_TOOLBAR,
	TiC.PROPERTY_ON_CREATE_OPTIONS_MENU,
	TiC.PROPERTY_ON_PREPARE_OPTIONS_MENU,
	TiC.PROPERTY_ON_CREATE,
	TiC.PROPERTY_ON_START,
	TiC.PROPERTY_ON_RESTART,
	TiC.PROPERTY_ON_RESUME,
	TiC.PROPERTY_ON_PAUSE,
	TiC.PROPERTY_ON_STOP,
	TiC.PROPERTY_ON_DESTROY
})
/**
 * This is a proxy representation of the Android Activity type.
 * Refer to <a href="http://developer.android.com/reference/android/app/Activity.html">Android Activity</a>
 * for more details.
 */
public class ActivityProxy extends KrollProxy implements TiActivityResultHandler
{
	private static final String TAG = "ActivityProxy";

	protected Activity wrappedActivity;
	protected IntentProxy intentProxy;
	protected DecorViewProxy savedDecorViewProxy;
	protected ActionBarProxy actionBarProxy;
	private boolean isActionBarProxyBorrowed;

	private KrollFunction resultCallback;

	public ActivityProxy()
	{
		// Setting up both proxy support and model listener allows us to detect when events have been
		// added and removed on the JavaScript side.
		KrollObject krollObject = getKrollObject();
		if (krollObject != null) {
			krollObject.setProxySupport(this);
		}
		this.modelListener = ActivityProxy.ProxyModelListener.getInstance();
	}

	public ActivityProxy(Activity activity)
	{
		this();
		setActivity(activity);
		setWrappedActivity(activity);
	}

	public void setWrappedActivity(Activity activity)
	{
		this.wrappedActivity = activity;
		Intent intent = activity.getIntent();
		if (intent != null) {
			intentProxy = new IntentProxy(activity.getIntent());
		}
	}

	protected Activity getWrappedActivity()
	{
		if (wrappedActivity != null) {
			return wrappedActivity;
		}
		return TiApplication.getInstance().getRootActivity();
	}

	@Kroll.method
	public DecorViewProxy getDecorView()
	{
		if (savedDecorViewProxy == null) {
			Activity activity = getActivity();
			if (!(activity instanceof TiBaseActivity)) {
				Log.e(TAG, "Unable to return decor view, activity is not TiBaseActivity", Log.DEBUG_MODE);

				return null;
			}
			DecorViewProxy decorViewProxy = new DecorViewProxy(((TiBaseActivity) activity).getLayout());
			decorViewProxy.setActivity(activity);
			savedDecorViewProxy = decorViewProxy;
		}

		return savedDecorViewProxy;
	}

	@Kroll.method
	public void startActivity(IntentProxy intent)
	{
		Activity activity = getWrappedActivity();
		if (activity != null) {
			activity.startActivity(intent.getIntent());
		}
	}

	@Kroll.method
	public void startActivityForResult(IntentProxy intent, KrollFunction callback)
	{
		Activity activity = getWrappedActivity();
		if (activity != null) {
			TiActivitySupport support = null;
			if (activity instanceof TiActivitySupport) {
				support = (TiActivitySupport) activity;
			} else {
				support = new TiActivitySupportHelper(activity);
			}

			this.resultCallback = callback;
			int requestCode = support.getUniqueResultCode();
			support.launchActivityForResult(intent.getIntent(), requestCode, this);
		}
	}

	@Kroll.method
	public void startActivityFromChild(ActivityProxy child, IntentProxy intent, int requestCode)
	{
		Activity activity = getWrappedActivity();
		if (activity != null) {
			activity.startActivityFromChild(child.getWrappedActivity(), intent.getIntent(), requestCode);
		}
	}

	@Kroll.method
	public boolean startActivityIfNeeded(IntentProxy intent, int requestCode)
	{
		Activity activity = getWrappedActivity();
		if (activity != null) {
			return activity.startActivityIfNeeded(intent.getIntent(), requestCode);
		}
		return false;
	}

	@Kroll.method
	public boolean startNextMatchingActivity(IntentProxy intent)
	{
		Activity activity = getWrappedActivity();
		if (activity != null) {
			return activity.startNextMatchingActivity(intent.getIntent());
		}
		return false;
	}

	@Kroll.method
	public void sendBroadcast(IntentProxy intent)
	{
		Activity activity = getWrappedActivity();
		if (activity != null) {
			activity.sendBroadcast(intent.getIntent());
		}
	}

	@Kroll.method
	public void sendBroadcastWithPermission(IntentProxy intent,
											@Kroll.argument(optional = true) String receiverPermission)
	{
		Activity activity = getWrappedActivity();
		if (activity != null) {
			activity.sendBroadcast(intent.getIntent(), receiverPermission);
		}
	}

	@Kroll.method
	public String getString(int resId, Object[] formatArgs)
	{
		TiApplication application = TiApplication.getInstance();
		if (formatArgs == null || formatArgs.length == 0) {
			return application.getString(resId);
		}
		return application.getString(resId, formatArgs);
	}

	@Kroll.getProperty
	public IntentProxy getIntent()
	{
		return intentProxy;
	}

	@Kroll.setProperty
	public void setRequestedOrientation(int orientation)
	{
		Activity activity = getWrappedActivity();
		if (activity != null) {
			try {
				// Warn if trying to lock orientation on Android 16+ large screen devices.
				if (Build.VERSION.SDK_INT >= 36 && isFixedOrientation(orientation)) {
					Configuration config = activity.getResources().getConfiguration();
					int smallestScreenWidthDp = config.smallestScreenWidthDp;
					if (smallestScreenWidthDp > 600) {
						Log.w(TAG, "Fixed orientation is not supported on large screens (smallest width: "
							+ smallestScreenWidthDp + "dp). Orientation request will be ignored on Android 16+.");
					}
				}
				activity.setRequestedOrientation(orientation);
			} catch (Exception ex) {
				Log.e(TAG, ex.getMessage());
			}
		}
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

	@Kroll.method
	public void setResult(int resultCode, @Kroll.argument(optional = true) IntentProxy intent)
	{
		Activity activity = getWrappedActivity();
		if (activity != null) {
			if (intent == null) {
				activity.setResult(resultCode);
			} else {
				activity.setResult(resultCode, intent.getIntent());
			}
		}
	}

	@Kroll.method
	public void finish()
	{
		Activity activity = getWrappedActivity();
		if (activity != null) {
			activity.finish();
		}
	}

	@Kroll.method
	public String getDir(String name, int mode)
	{
		Activity activity = getWrappedActivity();
		if (activity != null) {
			return activity.getDir(name, mode).getAbsolutePath();
		}
		return null;
	}

	@Kroll.getProperty
	public TiWindowProxy getWindow()
	{
		Activity activity = getWrappedActivity();
		if (!(activity instanceof TiBaseActivity tiActivity)) {
			return null;
		}

		return tiActivity.getWindowProxy();
	}

	/** Returns the ActionBarProxy if JS has accessed it. Does not create one. */
	public ActionBarProxy peekActionBar()
	{
		return actionBarProxy;
	}

	@Kroll.getProperty
	public ActionBarProxy getActionBar()
	{
		AppCompatActivity activity = (AppCompatActivity) getWrappedActivity();
		if (actionBarProxy == null && activity != null) {
			TiWindowProxy window = getWindow();
			if (window == null) {
				actionBarProxy = new ActionBarProxy(activity);
			} else {
				actionBarProxy = window.getActionBarProxy();
				if (actionBarProxy == null) {
					actionBarProxy = new ActionBarProxy(activity);
					window.setActionBarProxy(actionBarProxy);
				} else {
					actionBarProxy.rebind(activity);
				}
				isActionBarProxyBorrowed = true;
			}
		}
		return actionBarProxy;
	}

	@Kroll.method
	public void openOptionsMenu()
	{
		Activity activity = getWrappedActivity();
		if (activity != null) {
			activity.openOptionsMenu();
		}
	}

	@Kroll.method
	public void invalidateOptionsMenu()
	{
		Activity activity = getWrappedActivity();
		if (activity instanceof AppCompatActivity) {
			((AppCompatActivity) activity).supportInvalidateOptionsMenu();
		}
	}

	@Kroll.method
	public void setSupportActionBar(TiToolbarProxy tiToolbarProxy)
	{
		TiBaseActivity activity = (TiBaseActivity) getWrappedActivity();
		if (activity != null) {
			activity.setSupportActionBar((Toolbar) tiToolbarProxy.getToolbarInstance());
		}
	}

	public void onNewIntent(Intent newIntent)
	{
		// Replace previously stored intent with the given one.
		this.intentProxy = new IntentProxy(newIntent);

		// Fire a Titanium "newintent" event.
		KrollDict data = new KrollDict();
		data.put(TiC.PROPERTY_INTENT, this.intentProxy);
		fireSyncEvent(TiC.EVENT_NEW_INTENT, data);
	}

	public void onResult(Activity activity, int requestCode, int resultCode, Intent data)
	{
		IntentProxy intent = null;
		if (data != null) {
			intent = new IntentProxy(data);
		}

		KrollDict event = new KrollDict();
		event.put(TiC.EVENT_PROPERTY_REQUEST_CODE, requestCode);
		event.put(TiC.EVENT_PROPERTY_RESULT_CODE, resultCode);
		event.put(TiC.EVENT_PROPERTY_INTENT, intent);
		event.put(TiC.EVENT_PROPERTY_SOURCE, this);
		this.resultCallback.callAsync(krollObject, event);
	}

	public void onError(Activity activity, int requestCode, Exception e)
	{
		KrollDict event = new KrollDict();
		event.put(TiC.EVENT_PROPERTY_REQUEST_CODE, requestCode);
		event.putCodeAndMessage(TiC.ERROR_CODE_UNKNOWN, e.getMessage());
		event.put(TiC.EVENT_PROPERTY_SOURCE, this);
		this.resultCallback.callAsync(krollObject, event);
	}

	@Override
	public void release()
	{
		super.release();
		wrappedActivity = null;
		if (savedDecorViewProxy != null) {
			savedDecorViewProxy.release();
			savedDecorViewProxy = null;
		}
		if (intentProxy != null) {
			intentProxy.release();
			intentProxy = null;
		}
		if (actionBarProxy != null) {
			if (!isActionBarProxyBorrowed) {
				actionBarProxy.release();
			}
			actionBarProxy = null;
			isActionBarProxyBorrowed = false;
		}
	}

	@Override
	public String getApiName()
	{
		return "Ti.Android.Activity";
	}

	/**
	 * Monitors proxy object's property changes and added/removed events on the JavaScript side.
	 * <p>
	 * TODO: Remove this in Titanium 9.0.0. We only use it to log an event deprecation warning.
	 */
	private static class ProxyModelListener implements KrollProxyListener
	{
		private static final ProxyModelListener instance = new ProxyModelListener();

		public static ProxyModelListener getInstance()
		{
			return ProxyModelListener.instance;
		}

		@Override
		public void listenerAdded(String type, int count, KrollProxy proxy)
		{
			// Log a deprecation warning if using event name "newIntent" instead of "newintent".
			final String DEPRECATED_NEW_INTENT_NAME = "newIntent";
			if (DEPRECATED_NEW_INTENT_NAME.equals(type)) {
				String message = "Event '" + DEPRECATED_NEW_INTENT_NAME + "' is deprecated. Use '"
								 + TiC.EVENT_NEW_INTENT + "' instead.";
				Log.w(TAG, message);
			}
		}

		@Override
		public void listenerRemoved(String type, int count, KrollProxy proxy)
		{
		}

		@Override
		public void propertyChanged(String key, Object oldValue, Object newValue, KrollProxy proxy)
		{
		}

		@Override
		public void propertiesChanged(List<KrollPropertyChange> changes, KrollProxy proxy)
		{
			for (KrollPropertyChange change : changes) {
				propertyChanged(change.getName(), change.getOldValue(), change.getNewValue(), proxy);
			}
		}

		@Override
		public void processProperties(KrollDict properties)
		{
		}
	}
}

/**
 * Titanium SDK
 * Copyright TiDev, Inc. 04/07/2022-Present. All Rights Reserved.
 * Licensed under the terms of the Apache Public License
 * Please see the LICENSE included with this distribution for details.
 */

package ti.modules.titanium.ui;

import static ti.modules.titanium.android.AndroidModule.STATUS_BAR_LIGHT;

import android.annotation.SuppressLint;
import android.app.Activity;
import android.content.Intent;
import android.graphics.Color;
import android.graphics.PixelFormat;
import android.graphics.drawable.ColorDrawable;
import android.graphics.drawable.Drawable;
import android.os.Bundle;
import android.os.Message;
import android.text.Spannable;
import android.util.TypedValue;
import android.text.SpannableStringBuilder;
import android.text.style.ForegroundColorSpan;
import android.transition.ChangeBounds;
import android.transition.ChangeClipBounds;
import android.transition.ChangeImageTransform;
import android.transition.ChangeTransform;
import android.transition.Explode;
import android.transition.Fade;
import android.transition.Slide;
import android.transition.Transition;
import android.view.Gravity;
import android.view.LayoutInflater;
import android.view.View;
import android.view.ViewGroup.LayoutParams;
import android.view.Window;

import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.appcompat.app.ActionBar;
import androidx.appcompat.app.AppCompatActivity;
import androidx.appcompat.widget.Toolbar;
import androidx.core.view.WindowCompat;
import androidx.core.view.WindowInsetsCompat;
import androidx.core.view.WindowInsetsControllerCompat;

import org.appcelerator.kroll.KrollDict;
import org.appcelerator.kroll.KrollPromise;
import org.appcelerator.kroll.KrollProxy;
import org.appcelerator.kroll.annotations.Kroll;
import org.appcelerator.kroll.common.Log;
import org.appcelerator.titanium.TiActivity;
import org.appcelerator.titanium.TiActivityWindow;
import org.appcelerator.titanium.TiActivityWindows;
import org.appcelerator.titanium.TiApplication;
import org.appcelerator.titanium.TiBaseActivity;
import org.appcelerator.titanium.TiC;
import org.appcelerator.titanium.TiDimension;
import org.appcelerator.titanium.TiRootActivity;
import org.appcelerator.titanium.TiTranslucentActivity;
import org.appcelerator.titanium.proxy.ActivityProxy;
import org.appcelerator.titanium.proxy.TiWindowProxy;
import org.appcelerator.titanium.util.TiColorHelper;
import org.appcelerator.titanium.util.TiConvert;
import org.appcelerator.titanium.util.TiRHelper;
import org.appcelerator.titanium.view.TiUIView;

import java.lang.ref.WeakReference;
import java.util.HashMap;

import ti.modules.titanium.ui.widget.TiView;

@Kroll.proxy(creatableInModule = UIModule.class,
	propertyAccessors = {
		TiC.PROPERTY_MODAL,
		TiC.PROPERTY_WINDOW_PIXEL_FORMAT,
		TiC.PROPERTY_FLAG_SECURE,
		TiC.PROPERTY_BAR_COLOR,
		TiC.PROPERTY_STATUS_BAR_COLOR,
		TiC.PROPERTY_UI_FLAGS,
		TiC.PROPERTY_NAV_BAR_COLOR
	})

public class WindowProxy extends TiWindowProxy implements TiActivityWindow
{
	private static final String TAG = "WindowProxy";
	private static final String PROPERTY_POST_WINDOW_CREATED = "postWindowCreated";

	private static final int MSG_FIRST_ID = TiWindowProxy.MSG_LAST_ID + 1;
	protected static final int MSG_LAST_ID = MSG_FIRST_ID + 999;
	private static final int MSG_SET_PIXEL_FORMAT = MSG_FIRST_ID + 100;
	private static final int MSG_SET_TITLE = MSG_FIRST_ID + 101;
	private static int id_toolbar;
	private int barColor = -1;

	private WeakReference<TiBaseActivity> windowActivity;
	// Saved position insets (px) for heavyweight windows, where left/right/top/bottom
	// properties are otherwise stripped and never applied to the Activity window.
	private int savedLeft = 0;
	private int savedTop = 0;
	private int savedRight = 0;
	private int savedBottom = 0;

	public WindowProxy()
	{
		super();
		defaultValues.put(TiC.PROPERTY_WINDOW_PIXEL_FORMAT, PixelFormat.UNKNOWN);
		defaultValues.put(TiC.PROPERTY_SUSTAINED_PERFORMANCE_MODE, false);
	}

	@Override
	protected KrollDict getLangConversionTable()
	{
		KrollDict table = new KrollDict();
		table.put(TiC.PROPERTY_TITLE, TiC.PROPERTY_TITLEID);
		return table;
	}

	@Override
	public TiUIView createView(Activity activity)
	{
		TiUIView v = new TiView(this) {
			@Override
			public void propertyChanged(String key, Object oldValue, Object newValue, KrollProxy proxy)
			{
				super.propertyChanged(key, oldValue, newValue, proxy);
				if (TiC.PROPERTY_BACKGROUND_COLOR.equals(key)) {
					applyContentFrameBackgroundColor(newValue);
				}
			}
		};
		v.getLayoutParams().autoFillsHeight = true;
		v.getLayoutParams().autoFillsWidth = true;
		setView(v);
		return v;
	}

	/**
	 * Applies the window's backgroundColor to the activity's content frame.
	 * <p>
	 * TiBaseActivity.onCreate() does the same when the activity is created. The content frame
	 * is the view TiEdgeToEdgeHelper pads for the system bar insets, so its background is what
	 * shows beneath the status and navigation bars. The window's own view only covers the inset
	 * area, so a later color change must be mirrored here or the bars keep the old color.
	 * @param value The new backgroundColor value. Null clears the content frame's background.
	 */
	private void applyContentFrameBackgroundColor(Object value)
	{
		if (windowActivity == null) {
			return;
		}
		AppCompatActivity activity = windowActivity.get();
		if (activity == null) {
			return;
		}
		View content = activity.findViewById(android.R.id.content);
		if (content == null) {
			return;
		}
		if (value != null) {
			content.setBackgroundColor(TiConvert.toColor(value, activity));
		} else {
			content.setBackground(null);
		}
	}

	@Kroll.getProperty
	public KrollDict getRect()
	{
		// Heavyweight windows fill the screen and don't have a proxy view, so
		// the inherited TiViewProxy.getRect() returns zeros. Report the intended
		// position from the saved left/top insets and the actual window size.
		KrollDict rect = new KrollDict();
		View decorView = null;
		TiBaseActivity activity = (windowActivity != null) ? windowActivity.get() : null;
		if (activity != null) {
			decorView = activity.getWindow().getDecorView();
		}
		TiDimension xDim = new TiDimension(savedLeft, TiDimension.TYPE_LEFT, TypedValue.COMPLEX_UNIT_DIP);
		TiDimension yDim = new TiDimension(savedTop, TiDimension.TYPE_TOP, TypedValue.COMPLEX_UNIT_DIP);
		if (decorView != null && decorView.getWidth() > 0) {
			TiDimension wDim = new TiDimension(decorView.getWidth(), TiDimension.TYPE_WIDTH);
			TiDimension hDim = new TiDimension(decorView.getHeight(), TiDimension.TYPE_HEIGHT);
			rect.put(TiC.PROPERTY_WIDTH, wDim.getAsDefault(decorView));
			rect.put(TiC.PROPERTY_HEIGHT, hDim.getAsDefault(decorView));
			rect.put(TiC.PROPERTY_X, xDim.getAsDefault(decorView));
			rect.put(TiC.PROPERTY_Y, yDim.getAsDefault(decorView));
			rect.put(TiC.PROPERTY_X_ABSOLUTE, xDim.getAsDefault(decorView));
			rect.put(TiC.PROPERTY_Y_ABSOLUTE, yDim.getAsDefault(decorView));
		} else {
			rect.put(TiC.PROPERTY_WIDTH, 0);
			rect.put(TiC.PROPERTY_HEIGHT, 0);
			rect.put(TiC.PROPERTY_X, (double) savedLeft);
			rect.put(TiC.PROPERTY_Y, (double) savedTop);
			rect.put(TiC.PROPERTY_X_ABSOLUTE, (double) savedLeft);
			rect.put(TiC.PROPERTY_Y_ABSOLUTE, (double) savedTop);
		}
		return rect;
	}

	@Override
	public KrollPromise<Void> open(@Kroll.argument(optional = true) Object arg)
	{
		HashMap<String, Object> option = null;
		if (arg instanceof HashMap) {
			option = (HashMap<String, Object>) arg;
		}
		if (option != null) {
			properties.putAll(option);
		}

		if (hasProperty(TiC.PROPERTY_ORIENTATION_MODES)) {
			Object obj = getProperty(TiC.PROPERTY_ORIENTATION_MODES);
			if (obj instanceof Object[]) {
				orientationModes = TiConvert.toIntArray((Object[]) obj);
			}
		}

		// The "top", "bottom", "left" and "right" properties do not work for heavyweight windows.
		// Save them before stripping so getRect() can report the intended position.
		savedLeft = TiConvert.toInt(getProperty(TiC.PROPERTY_LEFT), 0);
		savedTop = TiConvert.toInt(getProperty(TiC.PROPERTY_TOP), 0);
		savedRight = TiConvert.toInt(getProperty(TiC.PROPERTY_RIGHT), 0);
		savedBottom = TiConvert.toInt(getProperty(TiC.PROPERTY_BOTTOM), 0);
		properties.remove(TiC.PROPERTY_TOP);
		properties.remove(TiC.PROPERTY_BOTTOM);
		properties.remove(TiC.PROPERTY_LEFT);
		properties.remove(TiC.PROPERTY_RIGHT);
		return super.open(arg);
	}

	@Override
	protected void handleOpen(KrollDict options)
	{
		Activity topActivity = TiApplication.getAppCurrentActivity();
		// Don't open if app is closing or closed
		if (topActivity == null || topActivity.isFinishing() || topActivity.isDestroyed()) {
			return;
		}
		Intent intent = new Intent(topActivity, TiActivity.class);
		fillIntent(topActivity, intent);

		int windowId = TiActivityWindows.addWindow(this);
		intent.putExtra(TiC.INTENT_PROPERTY_WINDOW_ID, windowId);

		boolean animated = TiConvert.toBoolean(options, TiC.PROPERTY_ANIMATED, true);
		if (!animated) {
			intent.addFlags(Intent.FLAG_ACTIVITY_NO_ANIMATION);
			topActivity.startActivity(intent);
			topActivity.overridePendingTransition(0, 0);
		} else if (options.containsKey(TiC.PROPERTY_ACTIVITY_ENTER_ANIMATION)
			|| options.containsKey(TiC.PROPERTY_ACTIVITY_EXIT_ANIMATION)) {
			topActivity.startActivity(intent);
			int enterAnimation = TiConvert.toInt(options.get(TiC.PROPERTY_ACTIVITY_ENTER_ANIMATION), 0);
			int exitAnimation = TiConvert.toInt(options.get(TiC.PROPERTY_ACTIVITY_EXIT_ANIMATION), 0);
			topActivity.overridePendingTransition(enterAnimation, exitAnimation);
		} else if (hasActivityTransitions()) {
			topActivity.startActivity(intent, createActivityOptionsBundle(topActivity));
		} else {
			topActivity.startActivity(intent);
			if (topActivity instanceof TiRootActivity) {
				// A fade-in transition from root splash screen to first window looks better than a slide-up.
				// Also works-around issue where splash in mid-transition might do a 2nd transition on cold start.
				topActivity.overridePendingTransition(android.R.anim.fade_in, android.R.anim.fade_out);
			}
		}

		if (options.containsKey(TiC.PROPERTY_SUSTAINED_PERFORMANCE_MODE)) {
			setSustainedPerformanceMode((Boolean) options.get(TiC.PROPERTY_SUSTAINED_PERFORMANCE_MODE));
		}
	}

	@Override
	protected void handleClose(@NonNull KrollDict options)
	{
		// If the OS destroyed this window's activity while the window was kept open for a re-host,
		// then there is no activity left to finish. Complete the close from here.
		if (isPendingRehost()) {
			TiActivityWindows.removeWindow(this);
			cancelPendingRehost();
			return;
		}

		// Fetch this window's "exitOnClose" property setting.
		boolean exitOnClose = (TiActivityWindows.getWindowCount() <= 1);
		exitOnClose = TiConvert.toBoolean(getProperty(TiC.PROPERTY_EXIT_ON_CLOSE), exitOnClose);

		// Remove this window proxy from the active/open collection.
		// Note: If the activity's onCreate() can't find this proxy, then it'll automatically destroy itself.
		//       This is needed in case the proxy's close() method was called before the activity was created.
		TiActivityWindows.removeWindow(this);

		// Fetch this proxy's assigned activity, if opened.
		boolean animated = TiConvert.toBoolean(options, TiC.PROPERTY_ANIMATED, true);
		TiBaseActivity activity = (windowActivity != null) ? windowActivity.get() : null;
		windowActivity = null;
		if (activity == null) {
			return;
		}

		// Do not continue if the activity is already being destroyed.
		if (activity.isFinishing() || activity.isDestroyed()) {
			return;
		}

		// Destroy the activity and apply exit animations if configured.
		if (!exitOnClose && super.hasActivityTransitions()) {
			activity.finishAfterTransition();
		} else {
			activity.finish();
		}
		if (!animated) {
			activity.overridePendingTransition(0, 0);
		} else if (options.containsKey(TiC.PROPERTY_ACTIVITY_ENTER_ANIMATION)
			|| options.containsKey(TiC.PROPERTY_ACTIVITY_EXIT_ANIMATION)) {
			int enterAnimation = TiConvert.toInt(options.get(TiC.PROPERTY_ACTIVITY_ENTER_ANIMATION), 0);
			int exitAnimation = TiConvert.toInt(options.get(TiC.PROPERTY_ACTIVITY_EXIT_ANIMATION), 0);
			activity.overridePendingTransition(enterAnimation, exitAnimation);
		}
	}

	@Override
	protected void onDetachedFromActivity()
	{
		// Clear the destroyed activity so it cannot be used before this window is re-hosted.
		windowActivity = null;
	}

	@SuppressWarnings("unchecked")
	@Override
	public void windowCreated(TiBaseActivity activity, Bundle savedInstanceState)
	{
		windowActivity = new WeakReference<>(activity);
		activity.setWindowProxy(this);
		setActivity(activity);

		// Handle the "activity" property.
		ActivityProxy activityProxy = activity.getActivityProxy();
		KrollDict options = null;
		if (hasProperty(TiC.PROPERTY_ACTIVITY)) {
			Object activityObject = getProperty(TiC.PROPERTY_ACTIVITY);
			if (activityObject instanceof HashMap<?, ?>) {
				options = new KrollDict((HashMap<String, Object>) activityObject);
				activityProxy.handleCreationDict(options);
			}
		}

		Window win = activity.getWindow();
		// Handle the background of the window activity if it is a translucent activity.
		// If it is a modal window, set a translucent dimmed background to the window.
		// If the opacity is given, set a transparent background to the window. In this case, if no backgroundColor or
		// backgroundImage is given, the window will be completely transparent.
		boolean modal = TiConvert.toBoolean(getProperty(TiC.PROPERTY_MODAL), false);
		Drawable background = null;
		if (modal) {
			background = new ColorDrawable(0x9F000000);
		} else if (hasProperty(TiC.PROPERTY_OPACITY)) {
			background = new ColorDrawable(0x00000000);
		}
		if (background != null) {
			win.setBackgroundDrawable(background);
		}

		// Handle activity transitions
		applyActivityTransitions(win, properties);

		// Handle the width and height of the window.
		// TODO: If width / height is a percentage value, we can not get the dimension in pixel because
		// the width / height of the decor view is not measured yet at this point. So we can not use the
		// getAsPixels() method. Maybe we can use WindowManager.getDefaultDisplay.getRectSize(rect) to
		// get the application display dimension.
		if (hasProperty(TiC.PROPERTY_WIDTH) || hasProperty(TiC.PROPERTY_HEIGHT)) {
			Object width = getProperty(TiC.PROPERTY_WIDTH);
			Object height = getProperty(TiC.PROPERTY_HEIGHT);
			View decorView = win.getDecorView();
			if (decorView != null) {
				int w = LayoutParams.MATCH_PARENT;
				if (!(width == null || width.equals(TiC.LAYOUT_FILL))) {
					TiDimension wDimension = TiConvert.toTiDimension(width, TiDimension.TYPE_WIDTH);
					if (!wDimension.isUnitPercent()) {
						w = wDimension.getAsPixels(decorView);
					}
				}
				int h = LayoutParams.MATCH_PARENT;
				if (!(height == null || height.equals(TiC.LAYOUT_FILL))) {
					TiDimension hDimension = TiConvert.toTiDimension(height, TiDimension.TYPE_HEIGHT);
					if (!hDimension.isUnitPercent()) {
						h = hDimension.getAsPixels(decorView);
					}
				}
				win.setLayout(w, h);
			}
		}

		// add toolbar to NavigationWindow
		if (this.getNavigationWindow() != null && !(this instanceof NavigationWindowProxy)) {
			if (activity.getSupportActionBar() == null) {
				try {
					if (id_toolbar == 0) {
						id_toolbar = TiRHelper.getResource("layout.titanium_ui_toolbar");
					}
				} catch (TiRHelper.ResourceNotFoundException e) {
					android.util.Log.e(TAG, "XML resources could not be found!!!");
				}
				LayoutInflater inflater = LayoutInflater.from(activity);
				Toolbar toolbar = (Toolbar) inflater.inflate(id_toolbar, null, false);

				activity.setSupportActionBar(toolbar);
			}
			activity.getSupportActionBar().setHomeButtonEnabled(
				!getProperties().optBoolean(TiC.PROPERTY_HIDES_BACK_BUTTON, false));
			// Get a reference to the root window in the NavigationWindow.
			TiWindowProxy rootTiWindowProxy =
				((NavigationWindowProxy) this.getNavigationWindow()).getRootTiWindowProxy();
			// If the root window matches this window do not show the Up navigation button.
			activity.getSupportActionBar().setDisplayHomeAsUpEnabled(rootTiWindowProxy != this);
		}

		// Handle barColor property.
		if (hasProperty(TiC.PROPERTY_BAR_COLOR)) {
			int colorInt = TiColorHelper.parseColor(getProperty(TiC.PROPERTY_BAR_COLOR), activity);
			ActionBar actionBar = activity.getSupportActionBar();
			// Guard for using a theme with actionBar disabled.
			if (actionBar != null) {
				actionBar.setBackgroundDrawable(new ColorDrawable(colorInt));
			} else {
				Log.w(TAG, "Trying to set a barColor on a Window with ActionBar disabled. Property will be ignored.");
			}
		}

		if (hasProperty(TiC.PROPERTY_STATUS_BAR_COLOR)) {
			int colorInt = TiColorHelper.parseColor(
				TiConvert.toString(getProperty(TiC.PROPERTY_STATUS_BAR_COLOR)), activity);
			win.setStatusBarColor(colorInt);
		}

		if (hasProperty(TiC.PROPERTY_NAV_BAR_COLOR)) {
			int colorInt = TiColorHelper.parseColor(
				TiConvert.toString(getProperty(TiC.PROPERTY_NAV_BAR_COLOR)), activity);
			win.setNavigationBarColor(colorInt);
		}

		if (hasProperty(TiC.PROPERTY_UI_FLAGS)) {
			int flags = TiConvert.toInt(getProperty(TiC.PROPERTY_UI_FLAGS), 0);
			WindowInsetsControllerCompat insetsController = WindowCompat.getInsetsController(win, win.getDecorView());
			if (insetsController != null) {
				insetsController.setAppearanceLightStatusBars(
					(flags & View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR) != 0);
				insetsController.setAppearanceLightNavigationBars(
					(flags & View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR) != 0);
				if ((flags & View.SYSTEM_UI_FLAG_FULLSCREEN) != 0) {
					insetsController.hide(WindowInsetsCompat.Type.systemBars());
					insetsController.setSystemBarsBehavior(
						WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE);
				}
			}
		}

		if (hasProperty(TiC.PROPERTY_WINDOW_FLAGS)) {
			if ((TiConvert.toInt(getProperty(TiC.PROPERTY_WINDOW_FLAGS), 0) & STATUS_BAR_LIGHT) != 0) {
				WindowInsetsControllerCompat insetsController = WindowCompat
					.getInsetsController(win, win.getDecorView());
				if (insetsController != null) {
					insetsController.setAppearanceLightStatusBars(true);
				}
			}
		}

		// Handle titleAttributes property.
		if (hasProperty(TiC.PROPERTY_TITLE_ATTRIBUTES)) {
			KrollDict innerAttributes = getProperties().getKrollDict(TiC.PROPERTY_TITLE_ATTRIBUTES);
			int colorInt = TiColorHelper.parseColor(
				TiConvert.toString(innerAttributes.getString(TiC.PROPERTY_COLOR)), activity);
			ActionBar actionBar = activity.getSupportActionBar();

			if (actionBar != null) {
				changeTitleColor(actionBar, colorInt);
			} else {
				Log.w(TAG,
					"Trying to set a titleAttributes on a Window with ActionBar disabled. Property will be ignored.");
			}
		}
		activity.getActivityProxy().getDecorView().add(this);

		// Need to handle the cached activity proxy properties and URL window in the JS side.
		callPropertySync(PROPERTY_POST_WINDOW_CREATED, null);
	}

	private void changeTitleColor(ActionBar actionBar, int colorInt)
	{
		SpannableStringBuilder ssb;
		if (actionBar.getTitle() instanceof SpannableStringBuilder) {
			ssb = (SpannableStringBuilder) actionBar.getTitle();
		} else {
			String abTitle = TiConvert.toString(actionBar.getTitle());
			ssb = new SpannableStringBuilder(abTitle);
		}

		barColor = colorInt;
		ssb.setSpan(new ForegroundColorSpan(colorInt),
			0, ssb.length(), Spannable.SPAN_INCLUSIVE_INCLUSIVE);
		actionBar.setTitle(ssb);
	}

	@Override
	public void onWindowActivityCreated()
	{
		// If this activity is re-hosting a window that was never closed from JavaScript's point of
		// view, then do not fire a 2nd "open" event. The window never appeared to be closed.
		boolean isRehosting = consumePendingRehost();

		// Fire the open event after setContentView() because getActionBar() need to be called
		// after setContentView(). (TIMOB-14914)
		opened = true;
		opening = false;
		restoreActivityState();
		if (!isRehosting) {
			fireEvent(TiC.EVENT_OPEN, null);
		}
		handlePostOpen();

		super.onWindowActivityCreated();
	}

	@Override
	protected Activity getWindowActivity()
	{
		return (windowActivity != null) ? windowActivity.get() : null;
	}

	protected void fillIntent(Activity activity, Intent intent)
	{
		super.fillIntent(activity, intent);

		boolean modal = false;
		if (hasProperty(TiC.PROPERTY_MODAL)) {
			modal = TiConvert.toBoolean(getProperty(TiC.PROPERTY_MODAL), false);
			if (modal) {
				intent.setClass(activity, TiTranslucentActivity.class);
			}
			intent.putExtra(TiC.PROPERTY_MODAL, modal);
		}
		if (!modal && hasProperty(TiC.PROPERTY_OPACITY)) {
			intent.setClass(activity, TiTranslucentActivity.class);
		} else if (hasProperty(TiC.PROPERTY_BACKGROUND_COLOR)) {
			int bgColor = TiConvert.toColor(properties, TiC.PROPERTY_BACKGROUND_COLOR, getActivity());
			if (Color.alpha(bgColor) < 0xFF) {
				intent.setClass(activity, TiTranslucentActivity.class);
			}
		}
		if (hasProperty(TiC.PROPERTY_WINDOW_PIXEL_FORMAT)) {
			intent.putExtra(TiC.PROPERTY_WINDOW_PIXEL_FORMAT,
				TiConvert.toInt(getProperty(TiC.PROPERTY_WINDOW_PIXEL_FORMAT), PixelFormat.UNKNOWN));
		}

		// Set the splitActionBar property
		if (hasProperty(TiC.PROPERTY_SPLIT_ACTIONBAR)) {
			boolean splitActionBar = TiConvert.toBoolean(getProperty(TiC.PROPERTY_SPLIT_ACTIONBAR), false);
			if (splitActionBar) {
				intent.putExtra(TiC.PROPERTY_SPLIT_ACTIONBAR, splitActionBar);
			}
		}
	}

	@Override
	public void onPropertyChanged(String name, Object value)
	{
		if (opening || opened) {
			if (TiC.PROPERTY_WINDOW_PIXEL_FORMAT.equals(name)) {
				getMainHandler().obtainMessage(MSG_SET_PIXEL_FORMAT, value).sendToTarget();
			} else if (TiC.PROPERTY_TITLE.equals(name)) {
				getMainHandler().obtainMessage(MSG_SET_TITLE, value).sendToTarget();
			} else if (TiC.PROPERTY_TOP.equals(name) || TiC.PROPERTY_BOTTOM.equals(name)
				|| TiC.PROPERTY_LEFT.equals(name) || TiC.PROPERTY_RIGHT.equals(name)) {
				// The "top", "bottom", "left" and "right" properties do not work for heavyweight windows.
				return;
			} else if (TiC.PROPERTY_HIDES_BACK_BUTTON.equals(name)) {
				if (windowActivity != null && windowActivity.get() != null
					&& windowActivity.get().getSupportActionBar() != null) {
					windowActivity.get().getSupportActionBar().setHomeButtonEnabled(!TiConvert.toBoolean(value));
				}
			}
		}
		if (name.equals(TiC.PROPERTY_BAR_COLOR)) {
			// Guard for activity being destroyed
			if (windowActivity != null && windowActivity.get() != null) {
				// Get a reference to the ActionBar.
				AppCompatActivity activity = windowActivity.get();
				ActionBar actionBar = activity.getSupportActionBar();
				// Check if it is available ( app is using a theme with one or a Toolbar is used as one ).
				if (actionBar != null) {
					// Change to background to the new color.
					actionBar.setBackgroundDrawable(
						new ColorDrawable(TiColorHelper.parseColor(value, activity)));
				} else {
					// Log a warning if there is no ActionBar available.
					Log.w(TAG, "There is no ActionBar available for this Window.");
				}
			}
		}

		if (name.equals(TiC.PROPERTY_STATUS_BAR_COLOR)) {
			if (windowActivity != null && windowActivity.get() != null) {
				AppCompatActivity activity = windowActivity.get();
				int colorInt = TiColorHelper.parseColor(TiConvert.toString(value), activity);
				activity.getWindow().setStatusBarColor(colorInt);
			}
		}

		if (name.equals(TiC.PROPERTY_NAV_BAR_COLOR)) {
			if (windowActivity != null && windowActivity.get() != null) {
				AppCompatActivity activity = windowActivity.get();
				int colorInt = TiColorHelper.parseColor(TiConvert.toString(value), activity);
				activity.getWindow().setNavigationBarColor(colorInt);
			}
		}

		if (name.equals(TiC.PROPERTY_UI_FLAGS)) {
			if (windowActivity != null && windowActivity.get() != null) {
				AppCompatActivity activity = windowActivity.get();
				Window window = activity.getWindow();
				int flags = TiConvert.toInt(value);
				WindowInsetsControllerCompat insetsController = WindowCompat
					.getInsetsController(window, window.getDecorView());
				if (insetsController != null) {
					insetsController.setAppearanceLightStatusBars(
						(flags & View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR) != 0);
					insetsController.setAppearanceLightNavigationBars(
						(flags & View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR) != 0);
					if ((flags & View.SYSTEM_UI_FLAG_FULLSCREEN) != 0
						|| (flags & View.SYSTEM_UI_FLAG_HIDE_NAVIGATION) != 0) {
						insetsController.hide(WindowInsetsCompat.Type.systemBars());
						insetsController.setSystemBarsBehavior(
							WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE);
					}
				}
			}
		}

		if (name.equals(TiC.PROPERTY_TITLE_ATTRIBUTES)) {
			if (windowActivity != null && windowActivity.get() != null) {
				// Get a reference to the ActionBar.
				AppCompatActivity activity = windowActivity.get();
				ActionBar actionBar = activity.getSupportActionBar();
				// Check if it is available ( app is using a theme with one or a Toolbar is used as one ).
				if (actionBar != null) {
					HashMap innerAttributes = (HashMap) value;
					changeTitleColor(actionBar,
						TiConvert.toColor(innerAttributes.get(TiC.PROPERTY_COLOR), activity));
				} else {
					// Log a warning if there is no ActionBar available.
					Log.w(TAG, "There is no ActionBar available for this Window.");
				}
			}
		}
		super.onPropertyChanged(name, value);
	}

	@Kroll.getProperty
	public boolean getSustainedPerformanceMode()
	{
		return TiConvert.toBoolean(getProperty(TiC.PROPERTY_SUSTAINED_PERFORMANCE_MODE), false);
	}

	@Kroll.setProperty
	public void setSustainedPerformanceMode(boolean mode)
	{
		setProperty(TiC.PROPERTY_SUSTAINED_PERFORMANCE_MODE, mode);
		Activity activity = getWindowActivity();
		if (activity instanceof TiBaseActivity) {
			((TiBaseActivity) activity).setSustainMode(mode);
		}
	}

	@Override
	@Kroll.setProperty(retain = false)
	public void setWidth(Object width)
	{
		if (opening || opened) {
			Object current = getProperty(TiC.PROPERTY_WIDTH);
			if (shouldFireChange(current, width)) {
				Object height = getProperty(TiC.PROPERTY_HEIGHT);
				setWindowWidthHeight(width, height);
			}
		}
		super.setWidth(width);
	}

	@Override
	@Kroll.setProperty(retain = false)
	public void setHeight(Object height)
	{
		if (opening || opened) {
			Object current = getProperty(TiC.PROPERTY_HEIGHT);
			if (shouldFireChange(current, height)) {
				Object width = getProperty(TiC.PROPERTY_WIDTH);
				setWindowWidthHeight(width, height);
			}
		}
		super.setHeight(height);
	}

	@Override
	public boolean handleMessage(Message msg)
	{
		switch (msg.what) {
			case MSG_SET_PIXEL_FORMAT: {
				Activity activity = getWindowActivity();
				if (activity != null) {
					Window win = activity.getWindow();
					if (win != null) {
						win.setFormat(TiConvert.toInt(msg.obj, PixelFormat.UNKNOWN));
						win.getDecorView().invalidate();
					}
				}
				return true;
			}
			case MSG_SET_TITLE: {
				Activity activity = getWindowActivity();
				if (activity != null) {
					activity.setTitle(TiConvert.toString(msg.obj, ""));

					if (windowActivity != null && windowActivity.get() != null
						&& windowActivity.get().getSupportActionBar() != null) {
						ActionBar actionBar = windowActivity.get().getSupportActionBar();
						if (actionBar.getTitle() instanceof SpannableStringBuilder) {
							SpannableStringBuilder stringBuilder =
								new SpannableStringBuilder(TiConvert.toString(msg.obj, ""));
							if (barColor != -1) {
								stringBuilder.setSpan(new ForegroundColorSpan(barColor),
									0, stringBuilder.length(), Spannable.SPAN_INCLUSIVE_INCLUSIVE);
							}
							actionBar.setTitle(stringBuilder);
						} else {
							actionBar.setTitle(TiConvert.toString(msg.obj, ""));
						}
					}
				}
				return true;
			}
		}
		return super.handleMessage(msg);
	}

	private void setWindowWidthHeight(Object width, Object height)
	{
		Activity activity = getWindowActivity();
		if (activity != null) {
			Window win = activity.getWindow();
			if (win != null) {
				View decorView = win.getDecorView();
				if (decorView != null) {
					int w = LayoutParams.MATCH_PARENT;
					if (!(width == null || width.equals(TiC.LAYOUT_FILL))) {
						TiDimension wDimension = TiConvert.toTiDimension(width, TiDimension.TYPE_WIDTH);
						if (!wDimension.isUnitPercent()) {
							w = wDimension.getAsPixels(decorView);
						}
					}
					int h = LayoutParams.MATCH_PARENT;
					if (!(height == null || height.equals(TiC.LAYOUT_FILL))) {
						TiDimension hDimension = TiConvert.toTiDimension(height, TiDimension.TYPE_HEIGHT);
						if (!hDimension.isUnitPercent()) {
							h = hDimension.getAsPixels(decorView);
						}
					}
					win.setLayout(w, h);
				}
			}
		}
	}

	/**
	 * Helper method to apply activity transitions.
	 *
	 * @param win   The window holding the activity.
	 * @param props The property dictionary.
	 */
	private void applyActivityTransitions(Window win, KrollDict props)
	{
		// Return and reenter transitions defaults to enter and exit transitions respectively only if they are not set.
		// And setting a null transition makes the view unaccounted from transition.
		if (props.containsKeyAndNotNull(TiC.PROPERTY_ENTER_TRANSITION)) {
			win.setEnterTransition(createTransition(props, TiC.PROPERTY_ENTER_TRANSITION));
		}

		if (props.containsKeyAndNotNull(TiC.PROPERTY_EXIT_TRANSITION)) {
			win.setExitTransition(createTransition(props, TiC.PROPERTY_EXIT_TRANSITION));
		}

		if (props.containsKeyAndNotNull(TiC.PROPERTY_RETURN_TRANSITION)) {
			win.setReturnTransition(createTransition(props, TiC.PROPERTY_RETURN_TRANSITION));
		}

		if (props.containsKeyAndNotNull(TiC.PROPERTY_REENTER_TRANSITION)) {
			win.setReenterTransition(createTransition(props, TiC.PROPERTY_REENTER_TRANSITION));
		}

		if (props.containsKeyAndNotNull(TiC.PROPERTY_SHARED_ELEMENT_ENTER_TRANSITION)) {
			win.setSharedElementEnterTransition(
				createTransition(props, TiC.PROPERTY_SHARED_ELEMENT_ENTER_TRANSITION));
		}

		if (props.containsKeyAndNotNull(TiC.PROPERTY_SHARED_ELEMENT_EXIT_TRANSITION)) {
			win.setSharedElementExitTransition(
				createTransition(props, TiC.PROPERTY_SHARED_ELEMENT_EXIT_TRANSITION));
		}

		if (props.containsKeyAndNotNull(TiC.PROPERTY_SHARED_ELEMENT_REENTER_TRANSITION)) {
			win.setSharedElementReenterTransition(
				createTransition(props, TiC.PROPERTY_SHARED_ELEMENT_REENTER_TRANSITION));
		}

		if (props.containsKeyAndNotNull(TiC.PROPERTY_SHARED_ELEMENT_RETURN_TRANSITION)) {
			win.setSharedElementReturnTransition(
				createTransition(props, TiC.PROPERTY_SHARED_ELEMENT_RETURN_TRANSITION));
		}
	}

	/**
	 * Creates a transition for the supplied transition type.
	 *
	 * @param props The property dictionary.
	 * @param key   The transition type
	 * @return A Transition or null if UIModule.TRANSITION_NONE or unknown transition is specified.
	 */
	@SuppressLint({ "InlinedApi", "RtlHardcoded" })
	@Nullable
	private Transition createTransition(KrollDict props, String key)
	{
		// Validate arguments.
		if ((props == null) || (key == null)) {
			return null;
		}

		// Create the requested transition.
		Transition transition = null;
		final int transitionType = props.getInt(key);
		switch (transitionType) {
			case TiUIView.TRANSITION_EXPLODE:
				transition = new Explode();
				break;
			case TiUIView.TRANSITION_FADE_IN:
				transition = new Fade(Fade.IN);
				break;
			case TiUIView.TRANSITION_FADE_OUT:
				transition = new Fade(Fade.OUT);
				break;
			case TiUIView.TRANSITION_SLIDE_TOP:
				transition = new Slide(Gravity.TOP);
				break;
			case TiUIView.TRANSITION_SLIDE_RIGHT:
				transition = new Slide(Gravity.RIGHT);
				break;
			case TiUIView.TRANSITION_SLIDE_BOTTOM:
				transition = new Slide(Gravity.BOTTOM);
				break;
			case TiUIView.TRANSITION_SLIDE_LEFT:
				transition = new Slide(Gravity.LEFT);
				break;
			case TiUIView.TRANSITION_CHANGE_BOUNDS:
				transition = new ChangeBounds();
				break;
			case TiUIView.TRANSITION_CHANGE_CLIP_BOUNDS:
				transition = new ChangeClipBounds();
				break;
			case TiUIView.TRANSITION_CHANGE_TRANSFORM:
				transition = new ChangeTransform();
				break;
			case TiUIView.TRANSITION_CHANGE_IMAGE_TRANSFORM:
				transition = new ChangeImageTransform();
				break;
			default:
				return null;
		}

		// Exclude the top status bar and bottom navigation bar from the transition animation.
		// This prevents the activity window's animation from overlapping it, which looks bad.
		transition.excludeTarget(android.R.id.statusBarBackground, true);
		transition.excludeTarget(android.R.id.navigationBarBackground, true);
		return transition;
	}

	@Override
	public String toString()
	{
		return "[object Window]";
	}

	@Override
	public String getApiName()
	{
		return "Ti.UI.Window";
	}
}

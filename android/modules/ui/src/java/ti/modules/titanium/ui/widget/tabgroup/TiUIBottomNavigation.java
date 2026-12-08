/**
 * Titanium SDK
 * Copyright TiDev, Inc. 04/07/2022-Present. All Rights Reserved.
 * Licensed under the terms of the Apache Public License
 * Please see the LICENSE included with this distribution for details.
 */
package ti.modules.titanium.ui.widget.tabgroup;

import android.annotation.SuppressLint;
import android.app.Activity;
import android.content.res.ColorStateList;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.RippleDrawable;
import android.os.Build;
import android.os.Bundle;
import android.util.Log;
import android.view.LayoutInflater;
import android.view.MenuItem;
import android.view.View;
import android.view.ViewGroup;
import android.view.Window;
import android.widget.FrameLayout;
import android.widget.RelativeLayout;
import android.widget.ScrollView;

import androidx.annotation.NonNull;
import androidx.core.graphics.ColorUtils;
import androidx.core.view.WindowCompat;
import androidx.core.view.WindowInsetsControllerCompat;
import androidx.core.widget.NestedScrollView;
import androidx.recyclerview.widget.RecyclerView;

import com.google.android.material.badge.BadgeDrawable;
import com.google.android.material.bottomnavigation.BottomNavigationMenuView;
import com.google.android.material.bottomnavigation.BottomNavigationView;
import com.google.android.material.navigation.NavigationBarView;
import com.google.android.material.shape.AbsoluteCornerSize;
import com.google.android.material.shape.ClampedCornerSize;
import com.google.android.material.shape.CornerFamily;
import com.google.android.material.shape.MaterialShapeDrawable;
import com.google.android.material.shape.ShapeAppearanceModel;

import org.appcelerator.titanium.TiBaseActivity;
import org.appcelerator.titanium.TiC;
import org.appcelerator.titanium.TiDimension;
import org.appcelerator.titanium.TiLifecycle;
import org.appcelerator.titanium.proxy.TiViewProxy;
import org.appcelerator.titanium.proxy.TiWindowProxy;
import org.appcelerator.titanium.util.TiConvert;
import org.appcelerator.titanium.util.TiIconDrawable;
import org.appcelerator.titanium.util.TiRHelper;
import org.appcelerator.titanium.util.TiUIHelper;
import org.appcelerator.titanium.view.TiUIView;

import java.util.ArrayList;
import java.util.WeakHashMap;

import ti.modules.titanium.ui.TabGroupProxy;
import ti.modules.titanium.ui.TabProxy;

/**
 * TabGroup implementation using BottomNavigationView XML as a controller.
 */
public class TiUIBottomNavigation extends TiUIAbstractTabGroup implements BottomNavigationView.OnItemSelectedListener
{

	protected final static String TAG = "TiUIBottomNavigation";
	private final static String PROPERTY_AUTO_ADJUST_SCROLL_VIEW_INSETS = "autoAdjustScrollViewInsets";
	private int currentlySelectedIndex = -1;
	private int lastNightMode = -1;
	private ArrayList<MenuItem> mMenuItemsArray;
	private RelativeLayout layout;
	private FrameLayout centerView;
	private BottomNavigationView bottomNavigation;
	private ArrayList<Object> tabsArray = new ArrayList<Object>();
	// Scrollable views that received extra bottom padding for the floating tab bar,
	// mapped to the bottom padding they had before.
	private final WeakHashMap<View, Integer> adjustedScrollViews = new WeakHashMap<>();

	public TiUIBottomNavigation(TabGroupProxy proxy, TiBaseActivity activity)
	{
		super(proxy, activity);

		activity.addOnLifecycleEventListener(new TiLifecycle.OnLifecycleEvent()
		{
			@Override
			public void onCreate(Activity activity, Bundle savedInstanceState) {}

			@Override
			public void onStart(Activity activity) {}

			@Override
			public void onResume(Activity activity)
			{
				if (centerView == null || tabsArray == null || tabsArray.isEmpty()) {
					return;
				}

				int currentNightMode = activity.getResources().getConfiguration().uiMode
					& android.content.res.Configuration.UI_MODE_NIGHT_MASK;

				if (currentNightMode == lastNightMode) {
					return;
				}
				lastNightMode = currentNightMode;

				// Always update activity context on all tab window proxies so they
				// re-resolve theme colors on the next mode switch.
				for (Object tab : tabsArray) {
					Object windowProp = ((TabProxy) tab).getProperty(TiC.PROPERTY_WINDOW);
					if (windowProp instanceof TiWindowProxy windowProxy) {
						((TabProxy) tab).setActivity(activity);
						windowProxy.setActivity(activity);
						windowProxy.getOrCreateView();
					}
				}

				// Skip view rebuild on first run — just prime the proxies.
				if (lastNightMode == -1) {
					return;
				}

				// Rebuild the visible tab content.
				if (currentlySelectedIndex >= 0 && currentlySelectedIndex < tabsArray.size()) {
					Object windowProp = ((TabProxy) tabsArray.get(currentlySelectedIndex))
						.getProperty(TiC.PROPERTY_WINDOW);
					if (windowProp instanceof TiWindowProxy windowProxy) {
						centerView.removeAllViews();
						TiUIView view = windowProxy.getOrCreateView();
						if (view != null) {
							centerView.addView(view.getOuterView());
						}
					}
				}

				updateIconTint();
			}

			@Override
			public void onPause(Activity activity) {}

			@Override
			public void onStop(Activity activity) {}

			@Override
			public void onDestroy(Activity activity) {}
		});
	}

	// Overriding addTab method to provide a proper guard for trying to add more tabs than the limit
	// for BottomNavigationView class.
	@Override
	public void addTab(TabProxy tabProxy)
	{
		if (this.bottomNavigation == null) {
			return;
		}
		final int MAX_TABS = this.bottomNavigation.getMaxItemCount();
		if (this.tabs.size() < MAX_TABS) {
			super.addTab(tabProxy);
		} else {
			Log.w(TAG, "Bottom style TabGroup cannot have more than " + MAX_TABS + " tabs.");
		}
	}

	private Drawable setIcon(Object icon, Object iconFamily)
	{
		Drawable drawable = null;

		if (icon instanceof Number) {
			drawable = TiUIHelper.getResourceDrawable((int) icon);
		} else if (iconFamily != null) {
			drawable = new TiIconDrawable(TiConvert.toString(icon), TiConvert.toString(iconFamily));
		} else {
			drawable = TiUIHelper.getResourceDrawable(icon);
		}
		return drawable;
	}

	@Override
	public void addViews(TiBaseActivity activity)
	{
		mMenuItemsArray = new ArrayList<>();

		try {
			int id_layout = TiRHelper.getResource("layout.titanium_ui_bottom_navigation");
			int id_content = TiRHelper.getResource("id.bottomNavBar_content");
			int id_bottomNavigation = TiRHelper.getResource("id.bottomNavBar");

			LayoutInflater inflater = LayoutInflater.from(activity);
			layout = (RelativeLayout) inflater.inflate(id_layout, null, false);
			bottomNavigation = layout.findViewById(id_bottomNavigation);
			centerView = layout.findViewById(id_content);

			bottomNavigation.setOnItemSelectedListener(this);
			activity.setLayout(layout);

			// Provide the tab bar as a bottom inset, so that a window beneath a floating tab bar
			// can read the covered height from its "safeAreaPadding" property.
			bottomNavigation.addOnLayoutChangeListener(
				(view, l, t, r, b, oldL, oldT, oldR, oldB) -> insetsProvider.setBottomBasedOn(view));

			if (proxy.hasPropertyAndNotNull(TiC.PROPERTY_PADDING_LEFT)
				|| proxy.hasPropertyAndNotNull(TiC.PROPERTY_PADDING_RIGHT)
				|| proxy.hasPropertyAndNotNull(TiC.PROPERTY_PADDING_BOTTOM)) {
				// Floating Bottom Navigation
				// Fetch padding properties. If at least 1 property is non-zero, then show a floating tab bar.
				final TiDimension paddingLeft = TiConvert.toTiDimension(
					proxy.getProperty(TiC.PROPERTY_PADDING_LEFT), TiDimension.TYPE_LEFT);
				final TiDimension paddingRight = TiConvert.toTiDimension(
					proxy.getProperty(TiC.PROPERTY_PADDING_RIGHT), TiDimension.TYPE_RIGHT);
				final TiDimension paddingBottom = TiConvert.toTiDimension(
					proxy.getProperty(TiC.PROPERTY_PADDING_BOTTOM), TiDimension.TYPE_BOTTOM);
				final boolean isFloating
					= ((paddingLeft != null) && (paddingLeft.getValue() > 0))
					|| ((paddingRight != null) && (paddingRight.getValue() > 0))
					|| ((paddingBottom != null) && (paddingBottom.getValue() > 0));

				if (isFloating) {
					// Set up tab bar to look like a floating toolbar with rounded corners.
					int pLeft = (paddingLeft != null) ? paddingLeft.getAsPixels(bottomNavigation) : 0;
					int pRight = (paddingRight != null) ? paddingRight.getAsPixels(bottomNavigation) : 0;
					int pBottom = (paddingBottom != null) ? paddingBottom.getAsPixels(bottomNavigation) : 0;

					MaterialShapeDrawable shapeDrawable = null;
					Drawable background = bottomNavigation.getBackground();
					if (background instanceof MaterialShapeDrawable) {
						shapeDrawable = (MaterialShapeDrawable) background;
					} else {
						shapeDrawable = new MaterialShapeDrawable();
						background = shapeDrawable;
						bottomNavigation.setBackground(shapeDrawable);
					}
					ShapeAppearanceModel model = shapeDrawable.getShapeAppearanceModel();
					final float defaultRadius
						= (new TiDimension("17dp", TiDimension.TYPE_LEFT)).getAsPixels(bottomNavigation);
					final Object radiusValue = this.proxy.getProperty(TiC.PROPERTY_BORDER_RADIUS);
					final TiDimension borderRadius = TiConvert.toTiDimension(radiusValue, TiDimension.TYPE_LEFT);
					if ((radiusValue != null) && (borderRadius == null)) {
						Log.w(TAG, "borderRadius only supports a single value on a floating BottomNavigation.");
					}
					float radius = (borderRadius != null) ? borderRadius.getAsPixels(bottomNavigation) : defaultRadius;
					// Note: Corner sizes must be clamped to half of the tab bar's shortest side. Otherwise the
					//       corner arcs overlap, self-intersecting the path and rendering jagged corners.
					model = model.toBuilder()
						.setAllCorners(CornerFamily.ROUNDED, radius)
						.setAllCornerSizes(ClampedCornerSize.createFromCornerSize(new AbsoluteCornerSize(radius)))
						.build();
					shapeDrawable.setShapeAppearanceModel(model);

					// Clip tab items to the rounded background. Tabs paint their own opaque backgrounds
					// (see "tabsBackgroundColor"), which would otherwise show through the rounded corners.
					bottomNavigation.setClipToOutline(true);

					// Keep the horizontal padding in step with the corner radius so that tab items are not
					// pushed into the rounded corners. The radius is clamped to half of the tab bar's height,
					// which is only known once laid out.
					final float requestedRadius = radius;
					bottomNavigation.setPadding((int) (radius * 0.75), 0, (int) (radius * 0.75), 0);
					bottomNavigation.addOnLayoutChangeListener(
						(view, l, t, r, b, oldL, oldT, oldR, oldB) -> {
							float clampedRadius = Math.min(requestedRadius, (b - t) * 0.5f);
							int padding = (int) (clampedRadius * 0.75);
							if (view.getPaddingLeft() != padding) {
								view.setPadding(padding, 0, padding, 0);
							}
						});
					bottomNavigation.setElevation(
						(new TiDimension("8dp", TiDimension.TYPE_BOTTOM)).getAsPixels(bottomNavigation));
					RelativeLayout.LayoutParams params
						= (RelativeLayout.LayoutParams) bottomNavigation.getLayoutParams();
					params.setMargins(pLeft, 0, pRight, pBottom);

					RelativeLayout.LayoutParams paramsCenter
						= (RelativeLayout.LayoutParams) centerView.getLayoutParams();
					paramsCenter.removeRule(RelativeLayout.ABOVE);

					// The tab bar now overlays the tab's window. Pad the window's scrollable views
					// so that their last item can scroll above the tab bar, if the window asks for it.
					layout.getViewTreeObserver().addOnGlobalLayoutListener(this::updateScrollViewInsets);
				}
			}

		} catch (Exception ex) {
			Log.e(TAG, "XML resources could not be found!!!" + ex.getMessage());
		}
	}

	@Override
	public View getTabContentView()
	{
		return centerView;
	}

	/**
	 * Adds the height covered by the floating tab bar as bottom padding to the vertically
	 * scrollable views of the selected tab's window. The content still scrolls beneath the tab bar,
	 * but its end can be scrolled above it. Only applies to windows which have the
	 * "autoAdjustScrollViewInsets" property set true. Removes the padding again otherwise.
	 */
	private void updateScrollViewInsets()
	{
		if ((centerView == null) || (bottomNavigation == null)) {
			return;
		}

		boolean isEnabled = false;
		if ((currentlySelectedIndex >= 0) && (currentlySelectedIndex < tabsArray.size())) {
			Object window = ((TabProxy) tabsArray.get(currentlySelectedIndex)).getProperty(TiC.PROPERTY_WINDOW);
			if (window instanceof TiWindowProxy windowProxy) {
				isEnabled = TiConvert.toBoolean(
					windowProxy.getProperty(PROPERTY_AUTO_ADJUST_SCROLL_VIEW_INSETS), false);
			}
		}
		if (!isEnabled && adjustedScrollViews.isEmpty()) {
			return;
		}

		// Fetch the tab bar's top edge in the window. Ignore the translation of its show/hide animation.
		int barTop = Integer.MAX_VALUE;
		if (isEnabled && (bottomNavigation.getVisibility() == View.VISIBLE)) {
			int[] location = new int[2];
			bottomNavigation.getLocationInWindow(location);
			barTop = location[1] - (int) bottomNavigation.getTranslationY();
		}
		updateScrollViewInsets(centerView, barTop);
	}

	private void updateScrollViewInsets(ViewGroup parent, int barTop)
	{
		int[] location = new int[2];
		for (int i = 0; i < parent.getChildCount(); i++) {
			View child = parent.getChildAt(i);
			boolean isScrollable = (child instanceof NestedScrollView) || (child instanceof ScrollView);
			if (child instanceof RecyclerView recyclerView) {
				RecyclerView.LayoutManager manager = recyclerView.getLayoutManager();
				isScrollable = (manager != null) && manager.canScrollVertically();
			}
			if (!isScrollable) {
				if (child instanceof ViewGroup viewGroup) {
					updateScrollViewInsets(viewGroup, barTop);
				}
				continue;
			}

			// Calculate how much of the scrollable view is covered by the tab bar.
			child.getLocationInWindow(location);
			int inset = Math.max(location[1] + child.getHeight() - barTop, 0);
			Integer basePadding = adjustedScrollViews.get(child);
			if (basePadding == null) {
				if (inset <= 0) {
					continue;
				}
				basePadding = child.getPaddingBottom();
				adjustedScrollViews.put(child, basePadding);
				((ViewGroup) child).setClipToPadding(false);
			}
			if (child.getPaddingBottom() != (basePadding + inset)) {
				child.setPadding(
					child.getPaddingLeft(), child.getPaddingTop(), child.getPaddingRight(), basePadding + inset);
			}
		}
	}

	/**
	 * Handle the removing of the controller from the UI layout when tab navigation is disabled.
	 *
	 * @param disable
	 */
	@Override
	public void disableTabNavigation(boolean disable)
	{
		super.disableTabNavigation(disable);
		setEnabled();
	}

	@Override
	public void addTabItemInController(TiViewProxy tabProxy)
	{
		// Guard for the limit of tabs in the BottomNavigationView.
		if (this.mMenuItemsArray.size() == 5) {
			Log.e(TAG, "Trying to add more than five tabs in a TabGroup with TABS_STYLE_BOTTOM_NAVIGATION style.");
			return;
		}

		tabsArray.add(tabProxy);
		MenuItem menuItem = bottomNavigation.getMenu().add(0, mMenuItemsArray.size(), 0, "");
		if (tabProxy.hasPropertyAndNotNull(TiC.PROPERTY_TITLE)) {
			menuItem.setTitle(tabProxy.getProperty(TiC.PROPERTY_TITLE).toString());
		}
		if (tabProxy.hasPropertyAndNotNull(TiC.PROPERTY_ICON)) {
			menuItem.setIcon(setIcon(tabProxy.getProperty(TiC.PROPERTY_ICON), tabProxy.getProperty("iconFamily")));
		}

		mMenuItemsArray.add(menuItem);
		int index = this.mMenuItemsArray.size() - 1;
		updateDrawablesAfterNewItem(index);

		final int shiftMode = proxy.getProperties().optInt(TiC.PROPERTY_SHIFT_MODE, 1);
		switch (shiftMode) {
			case 0:
				this.bottomNavigation.setLabelVisibilityMode(NavigationBarView.LABEL_VISIBILITY_LABELED);
				break;
			case 1:
				this.bottomNavigation.setLabelVisibilityMode(NavigationBarView.LABEL_VISIBILITY_AUTO);
				break;
			case 2:
				// NOTE: Undocumented for now, will create new property that has parity with iOS.
				this.bottomNavigation.setLabelVisibilityMode(NavigationBarView.LABEL_VISIBILITY_UNLABELED);
				break;
		}
	}

	/**
	 * Remove an item from the BottomNavigationView for a specific index.
	 *
	 * @param position the position of the removed item.
	 */
	@Override
	public void removeTabItemFromController(int position)
	{
		this.bottomNavigation.getMenu().clear();
		this.mMenuItemsArray.clear();
		for (TiUITab tabView : tabs) {
			addTabItemInController(tabView.getProxy());
		}
	}

	/**
	 * Select an item from the BottomNavigationView with a specific position.
	 *
	 * @param position the position of the item to be selected.
	 */
	@Override
	public void selectTabItemInController(int position)
	{
		// select first tab and fire event
		currentlySelectedIndex = position;
		((TabGroupProxy) getProxy()).onTabSelected(position);
	}

	private void updateDrawablesAfterNewItem(int index)
	{
		updateTabTitle(index);
		updateTabIcon(index);
		updateBadge(index);
		updateBadgeColor(index);

		for (int i = 0; i < this.bottomNavigation.getMenu().size(); i++) {
			// Set the title text color.
			updateTabTitleColor(i);
			// Set the background drawable.
			updateTabBackgroundDrawable(i);
		}
	}

	@Override
	public void setBackgroundColor(int colorInt)
	{
		if (bottomNavigation == null) {
			return;
		}
		// Update tab bar's background color.
		Drawable drawable = bottomNavigation.getBackground();
		if (drawable instanceof MaterialShapeDrawable shapeDrawable) {
			shapeDrawable.setFillColor(ColorStateList.valueOf(colorInt));
			shapeDrawable.setElevation(0); // Drawable will tint the fill color if elevation is non-zero.
		} else {
			bottomNavigation.setBackgroundColor(colorInt);
		}

		// Apply given color to bottom navigation bar if using a "solid" theme.
		if (isUsingSolidTitaniumTheme() && (Build.VERSION.SDK_INT >= 27)) {
			Activity activity = (this.proxy != null) ? this.proxy.getActivity() : null;
			Window window = (activity != null) ? activity.getWindow() : null;
			if (window != null) {
				window.setNavigationBarColor(colorInt);
				WindowInsetsControllerCompat insetsController =
					WindowCompat.getInsetsController(window, window.getDecorView());
				if (insetsController != null) {
					insetsController.setAppearanceLightNavigationBars(
						ColorUtils.calculateLuminance(colorInt) > 0.5);
				}
			}
		}
	}

	@Override
	@SuppressLint("RestrictedApi")
	public void updateTabBackgroundDrawable(int index)
	{
		try {
			// BottomNavigationMenuView rebuilds itself after adding a new item, so we need to reset the colors each time.
			TiViewProxy tabProxy = ((TabProxy) tabsArray.get(index));
			boolean hasTouchFeedback = TiConvert.toBoolean(tabProxy.getProperty(TiC.PROPERTY_TOUCH_FEEDBACK), true);
			boolean hasTouchFeedbackColor = tabProxy.hasPropertyAndNotNull(TiC.PROPERTY_TOUCH_FEEDBACK_COLOR);
			if (hasTouchFeedback && (hasCustomBackground(tabProxy) || hasCustomIconTint(tabProxy)
				|| hasTouchFeedbackColor)) {
				BottomNavigationMenuView bottomMenuView =
					((BottomNavigationMenuView) this.bottomNavigation.getChildAt(0));
				Drawable drawable = createBackgroundDrawableForState(tabProxy, android.R.attr.state_checked);
				int color = getActiveColor(tabProxy);
				if (hasTouchFeedbackColor) {
					color = TiConvert.toColor(tabProxy.getProperty(TiC.PROPERTY_TOUCH_FEEDBACK_COLOR),
						tabProxy.getActivity());
				}
				drawable = new RippleDrawable(createRippleColorStateListFrom(color), drawable, null);
				bottomMenuView.getChildAt(index).setBackground(drawable);
			}

			if (!hasTouchFeedback) {
				// Don't clear background - only remove the ripple wrapping.
				// Apply state drawable background if custom tab colors are defined.
				if (hasCustomBackground(tabProxy)) {
					BottomNavigationMenuView bottomMenuView =
						((BottomNavigationMenuView) this.bottomNavigation.getChildAt(0));
					Drawable drawable = createBackgroundDrawableForState(tabProxy, android.R.attr.state_checked);
					bottomMenuView.getChildAt(index).setBackground(drawable);
				}
			}

			if (tabProxy.hasPropertyAndNotNull(TiC.PROPERTY_BACKGROUND_COLOR)) {
				BottomNavigationMenuView bottomMenuView =
					((BottomNavigationMenuView) this.bottomNavigation.getChildAt(0));
				bottomMenuView.getChildAt(index).setBackgroundColor(TiConvert.toColor(
					tabProxy.getProperty(TiC.PROPERTY_BACKGROUND_COLOR), tabProxy.getActivity()
				));
			}
		} catch (Exception e) {
			Log.w(TAG, WARNING_LAYOUT_MESSAGE);
		}
	}

	@Override
	public void updateTabTitle(int index)
	{
		if ((index < 0) || (index >= this.tabs.size()) || tabsArray == null || tabsArray.isEmpty()) {
			return;
		}

		TiViewProxy tabProxy = ((TabProxy) tabsArray.get(index));
		if (tabProxy == null) {
			return;
		}

		String title = TiConvert.toString(tabProxy.getProperty(TiC.PROPERTY_TITLE));
		this.bottomNavigation.getMenu().getItem(index).setTitle(title);
	}

	@SuppressLint("RestrictedApi")
	@Override
	public void updateBadge(int index)
	{
		if ((index < 0) || (index >= tabsArray.size())) {
			return;
		}

		TiViewProxy tabProxy = ((TabProxy) tabsArray.get(index));
		if (tabProxy == null) {
			return;
		}

		Object badgeValue = tabProxy.getProperty(TiC.PROPERTY_BADGE);
		if ((badgeValue == null) && !TiUIHelper.isUsingMaterialTheme(bottomNavigation.getContext())) {
			return;
		}

		int menuItemId = bottomNavigation.getMenu().getItem(index).getItemId();
		BadgeDrawable badgeDrawable = bottomNavigation.getOrCreateBadge(menuItemId);
		if (badgeValue != null) {
			badgeDrawable.setVisible(true);
			badgeDrawable.setNumber(TiConvert.toInt(badgeValue, 0));
		} else {
			badgeDrawable.setVisible(false);
		}
	}

	@Override
	public void updateBadgeColor(int index)
	{
		if ((index < 0) || (index >= this.tabs.size())) {
			return;
		}

		TiViewProxy tabProxy = ((TabProxy) tabsArray.get(index));
		if (tabProxy == null) {
			return;
		}

		// TODO: reset to default value when property is null
		if (tabProxy.hasPropertyAndNotNull(TiC.PROPERTY_BADGE_COLOR)) {
			Log.w(TAG, "badgeColor is deprecated.  Use badgeBackgroundColor instead.");
			int menuItemId = this.bottomNavigation.getMenu().getItem(index).getItemId();
			BadgeDrawable badgeDrawable = this.bottomNavigation.getOrCreateBadge(menuItemId);
			badgeDrawable.setBackgroundColor(
				TiConvert.toColor(tabProxy.getProperty(TiC.PROPERTY_BADGE_COLOR), tabProxy.getActivity()));
		}
		if (tabProxy.hasPropertyAndNotNull(TiC.PROPERTY_BADGE_BACKGROUND_COLOR)) {
			int menuItemId = this.bottomNavigation.getMenu().getItem(index).getItemId();
			BadgeDrawable badgeDrawable = this.bottomNavigation.getOrCreateBadge(menuItemId);
			badgeDrawable.setBackgroundColor(
				TiConvert.toColor(tabProxy.getProperty(TiC.PROPERTY_BADGE_BACKGROUND_COLOR), tabProxy.getActivity()));
		}
		if (tabProxy.hasPropertyAndNotNull(TiC.PROPERTY_BADGE_TEXT_COLOR)) {
			int menuItemId = this.bottomNavigation.getMenu().getItem(index).getItemId();
			BadgeDrawable badgeDrawable = this.bottomNavigation.getOrCreateBadge(menuItemId);
			badgeDrawable.setBadgeTextColor(
				TiConvert.toColor(tabProxy.getProperty(TiC.PROPERTY_BADGE_TEXT_COLOR), tabProxy.getActivity()));
		}
	}

	@Override
	@SuppressLint("RestrictedApi")
	public void updateTabTitleColor(int index)
	{
		try {
			TiViewProxy tabProxy = ((TabProxy) tabsArray.get(index));
			if (hasCustomTextColor(tabProxy)) {
				this.bottomNavigation.setItemTextColor(textColorStateList(tabProxy, android.R.attr.state_checked));
			}
		} catch (Exception e) {
			Log.w(TAG, WARNING_LAYOUT_MESSAGE);
		}
	}

	@SuppressLint("RestrictedApi")
	public void updateActiveIndicatorColor(int color)
	{
		try {
			// BottomNavigationMenuView rebuilds itself after adding a new item, so we need to reset the colors each time.

			int[][] states = new int[][] {
				new int[] { android.R.attr.state_enabled }, // enabled
				new int[] { -android.R.attr.state_enabled }, // disabled
				new int[] { -android.R.attr.state_checked }, // unchecked
				new int[] { android.R.attr.state_pressed }  // pressed
			};

			int[] colors = new int[] {
				color,
				color,
				color,
				color
			};

			ColorStateList myList = new ColorStateList(states, colors);

			bottomNavigation.setItemActiveIndicatorColor(myList);
		} catch (Exception e) {
			Log.w(TAG, WARNING_LAYOUT_MESSAGE);
		}
	}

	@Override
	public void updateTabIcon(int index)
	{
		if ((index < 0) || (index >= this.tabs.size()) || tabsArray == null || tabsArray.isEmpty()) {
			return;
		}

		TiViewProxy tabProxy = ((TabProxy) tabsArray.get(index));
		if (tabProxy == null) {
			return;
		}

		if (tabProxy.hasPropertyAndNotNull(TiC.PROPERTY_ICON)) {
			this.bottomNavigation.getMenu().getItem(index).setIcon(setIcon(
				tabProxy.getProperty(TiC.PROPERTY_ICON),
				tabProxy.getProperty("iconFamily")
			));
		}
		updateIconTint();
	}

	private void updateIconTint()
	{
		for (int i = 0; i < this.bottomNavigation.getMenu().size(); i++) {
			if (i < tabsArray.size()) {
				TiViewProxy tabProxy = ((TabProxy) tabsArray.get(i));
				if (hasCustomIconTint(tabProxy)) {
					final boolean selected = i == currentlySelectedIndex;
					Drawable drawable = this.bottomNavigation.getMenu().getItem(i).getIcon();
					drawable = updateIconTint(tabProxy, drawable, selected);
					this.bottomNavigation.getMenu().getItem(i).setIcon(drawable);
				}
			}
		}
	}

	@Override
	public String getTabTitle(int index)
	{
		// Validate index.
		if (index < 0 || index > tabs.size() - 1) {
			return null;
		}
		return this.bottomNavigation.getMenu().getItem(index).getTitle().toString();
	}

	@Override
	public void setEnabled()
	{
		for (int i = 0; i < this.bottomNavigation.getMenu().size(); i++) {
			this.bottomNavigation.getMenu().getItem(i).setEnabled(!tabsDisabled);
		}
	}

	@Override
	public void selectTab(int tabIndex)
	{
		super.selectTab(tabIndex);
		if (tabsArray == null || tabsArray.isEmpty()) {
			return;
		}

		// unselected event
		if ((currentlySelectedIndex >= 0) && (tabIndex != currentlySelectedIndex)
			&& (currentlySelectedIndex < this.tabs.size()) && (getProxy() != null)) {
			TiViewProxy tabProxy = ((TabProxy) tabsArray.get(currentlySelectedIndex));
			if (tabProxy != null) {
				tabProxy.fireEvent(TiC.EVENT_UNSELECTED, null, false);
			}
		}
		currentlySelectedIndex = tabIndex;

		if (bottomNavigation != null && bottomNavigation.getMenu() != null) {
			if (tabIndex < bottomNavigation.getMenu().size()) {
				bottomNavigation.getMenu().getItem(tabIndex).setChecked(true);
			}
		}

		TabProxy tp = ((TabProxy) tabsArray.get(tabIndex));
		if (tp != null) {
			Object windowProp = tp.getProperty(TiC.PROPERTY_WINDOW);
			if (windowProp instanceof TiWindowProxy windowProxy) {
				centerView.removeAllViews();
				TiUIView view = windowProxy.getOrCreateView();
				if (view != null) {
					centerView.addView(view.getOuterView());
				}
			}
		}
		updateIconTint();
	}

	@Override
	public boolean onNavigationItemSelected(@NonNull MenuItem item)
	{
		item.setChecked(true);
		selectTab(item.getItemId());
		((TabGroupProxy) getProxy()).onTabSelected(item.getItemId());
		return true;
	}

	public void showHideTabBar(boolean visible)
	{
		super.setTabGroupVisibilityWithAnimation(bottomNavigation, visible);
	}

	public void setTabGroupVisibility(boolean visible)
	{
		super.setTabGroupVisibility(bottomNavigation, visible);
	}

	@Override
	public void onViewSizeAvailable(Runnable runnable)
	{
		if (bottomNavigation.getHeight() > 0) {
			// Height is already available, run immediately.
			runnable.run();
		} else {
			// Height not available, post it to run after a layout pass.
			bottomNavigation.post(runnable);
		}
	}
}

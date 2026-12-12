/**
 * Titanium SDK
 * Copyright TiDev, Inc. 04/07/2022-Present. All Rights Reserved.
 * Licensed under the terms of the Apache Public License
 * Please see the LICENSE included with this distribution for details.
 */
package ti.modules.titanium.ui.widget.tabgroup;

import org.appcelerator.titanium.TiApplication;
import org.appcelerator.titanium.TiC;
import org.appcelerator.titanium.proxy.TiWindowProxy;
import org.appcelerator.titanium.view.TiUIView;

import ti.modules.titanium.ui.TabProxy;
import android.app.Activity;
import android.graphics.Color;
import android.view.View;
import android.view.ViewGroup;
import android.view.ViewParent;
import android.widget.FrameLayout;

public class TiUITab extends TiUIView
{
	// Holds the content of this tab if the tab group uses "lazyLoadingEnabled". Empty until the tab is shown.
	private FrameLayout lazyContainer;
	// True after the tab group asked for the content of this tab.
	private boolean isContentRequested;

	public TiUITab(TabProxy proxy)
	{
		super(proxy);
		proxy.setView(this);
	}

	/**
	 * Returns the content view for this tab.
	 *
	 * @return the content view or null if the tab is empty
	 */
	public View getContentView()
	{
		TiWindowProxy windowProxy = getWindowProxy();
		if (windowProxy == null || proxy == null) {
			// If no window is provided use an empty view.
			View emptyContent = new View(TiApplication.getInstance().getApplicationContext());
			emptyContent.setBackgroundColor(Color.BLACK);
			return emptyContent;
		}

		bindWindow(windowProxy);
		return windowProxy.getOrCreateView().getOuterView();
	}

	/**
	 * Returns a container for the content of this tab. Used by a tab group with "lazyLoadingEnabled".
	 * <p>
	 * The container stays empty until loadContentView() is called, so the views of the tab's window
	 * are not created before the tab is shown. The window is bound to the tab group right away.
	 *
	 * @return the container, or the content view if the tab has no window
	 */
	public View getLazyContentView()
	{
		TiWindowProxy windowProxy = getWindowProxy();
		if (windowProxy == null || proxy == null) {
			return getContentView();
		}

		bindWindow(windowProxy);
		this.lazyContainer = new FrameLayout(proxy.getActivity());
		if (this.isContentRequested || (windowProxy.peekView() != null)) {
			addContentToLazyContainer();
		}
		return this.lazyContainer;
	}

	/**
	 * Creates the content view of this tab and adds it to the container from getLazyContentView().
	 * Does nothing if the content was already added. Can be called before the container exists.
	 */
	public void loadContentView()
	{
		this.isContentRequested = true;
		if ((this.lazyContainer != null) && (this.lazyContainer.getChildCount() == 0)) {
			addContentToLazyContainer();
		}
	}

	private void addContentToLazyContainer()
	{
		View contentView = getContentView();
		ViewParent parent = contentView.getParent();
		if (parent == this.lazyContainer) {
			return;
		}
		if (parent instanceof ViewGroup) {
			((ViewGroup) parent).removeView(contentView);
		}
		this.lazyContainer.addView(contentView, new FrameLayout.LayoutParams(
			ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));

		// The container already received the window insets. Ask for them again for the new content.
		contentView.requestApplyInsets();
	}

	private void bindWindow(TiWindowProxy windowProxy)
	{
		// A tab's window should be bound to the tab group's activity.
		// In order for the 'activity' property to work correctly
		// we need to set the content view's activity to that of the group.
		Activity tabGroupActivity = ((TabProxy) proxy).getTabGroup().getActivity();
		proxy.setActivity(tabGroupActivity);
		windowProxy.setActivity(tabGroupActivity);

		// Assign parent so events bubble up correctly.
		windowProxy.setParent(proxy);
	}

	public TiWindowProxy getWindowProxy()
	{
		if (proxy != null) {
			Object windowProxy = proxy.getProperty(TiC.PROPERTY_WINDOW);
			if (windowProxy instanceof TiWindowProxy) {
				return (TiWindowProxy) windowProxy;
			}
		}
		return null;
	}
}

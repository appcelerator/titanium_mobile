/**
 * Titanium SDK
 * Copyright TiDev, Inc. 04/07/2022-Present
 * Licensed under the terms of the Apache Public License
 * Please see the LICENSE included with this distribution for details.
 */
package org.appcelerator.kroll;

import java.lang.ref.WeakReference;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.concurrent.atomic.AtomicInteger;

import org.appcelerator.kroll.KrollExceptionHandler.ExceptionMessage;
import org.appcelerator.kroll.common.Log;
import org.appcelerator.kroll.common.TiMessenger;
import org.appcelerator.kroll.util.KrollAssetHelper;

import android.content.Context;
import android.os.Handler;
import android.os.Looper;
import android.os.Message;

import androidx.annotation.NonNull;
import androidx.annotation.Nullable;

/**
 * The common Javascript runtime instance that Titanium interacts with.
 *
 * The runtime instance itself is static and lives with the Android process.
 * KrollRuntime use activity reference counting to tear down the runtime state
 * when all of the application's Titanium activities have been destroyed.
 *
 * Even after all of the activities have been destroyed, Android can (and usually does)
 * keep the application process running. When the application is re-entered from
 * this "torn down" state, we simply re-initialize again, this time from the first
 * activity ref increment (TiBaseActivity.onCreate), instead of TiApplication.onCreate
 */
public abstract class KrollRuntime implements Handler.Callback
{
	private static final String TAG = "KrollRuntime";
	private static final int MSG_INIT = 100;
	private static final int MSG_DISPOSE = 101;
	private static final int MSG_RUN_MODULE = 102;
	private static final int MSG_EVAL_STRING = 103;
	private static final int MSG_RUN_MODULE_BYTES = 104;
	private static final String PROPERTY_FILENAME = "filename";
	private static final String PROPERTY_SOURCE = "source";

	public interface OnDisposingListener {
		void onDisposing(KrollRuntime runtime);
	}

	private static KrollRuntime instance;
	private static final ArrayList<OnDisposingListener> disposingListeners = new ArrayList<>();
	private static int activityRefCount = 0;
	private static int serviceReceiverRefCount = 0;

	private WeakReference<KrollApplication> krollApplication;
	private long threadId;
	private KrollEvaluator evaluator;
	private KrollExceptionHandler primaryExceptionHandler;
	private HashMap<String, KrollExceptionHandler> exceptionHandlers;

	public enum State { INITIALIZED, RELEASED, DISPOSED }
	private static State runtimeState = State.DISPOSED;
	private static boolean isDisposing;
	private static final AtomicInteger handlingExceptionCount = new AtomicInteger();

	protected Handler handler;

	public static final int MSG_LAST_ID = MSG_RUN_MODULE_BYTES + 100;

	public static final Object UNDEFINED = new Object() {
		public String toString()
		{
			return "undefined";
		}
	};

	public static final int DONT_INTERCEPT = Integer.MIN_VALUE + 1;
	public static final int DEFAULT_THREAD_STACK_SIZE = 16 * 1024;
	public static final String SOURCE_ANONYMOUS = "<anonymous>";

	public static void init(Context context, KrollRuntime runtime)
	{
		// Initialize asset helper, if not done already.
		KrollAssetHelper.init(context);

		// Do not continue if already initialized.
		if (runtimeState == State.INITIALIZED) {
			return;
		}

		// Keep a reference to the given runtime.
		// Must be done before calling doInit() below.
		instance = runtime;
		handlingExceptionCount.set(0);

		// Load all application properties.
		((KrollApplication) context).loadAppProperties();

		// Set up runtime member variables.
		Looper looper = Looper.getMainLooper();
		runtime.krollApplication = new WeakReference<>((KrollApplication) context);
		runtime.exceptionHandlers = new HashMap<>();
		runtime.threadId = looper.getThread().getId();
		runtime.handler = new Handler(looper, runtime);

		// Initialize the TiMessenger instance for the current thread.
		// NOTE: This must occur after "threadId" is set and before doInit() is called.
		TiMessenger.getMessenger();

		// Initialize the given runtime.
		runtime.doInit();
	}

	@Nullable
	public static KrollRuntime getInstance()
	{
		// TODO: Prevent this method from requiring `null` checks.
		return instance;
	}

	/**
	 * Suggest V8 garbage collection during idle.
	 */
	public static void suggestGC()
	{
		if (instance != null) {
			instance.setGCFlag();
		}
	}

	/**
	 * Force V8 garbage collection.
	 */
	public static void softGC()
	{
		// Force V8 garbage collection.
		if (instance != null) {
			instance.forceGC();
		}
	}

	/**
	 * Force both V8 and JVM garbage collection.
	 */
	public static void hardGC()
	{
		softGC();

		// Force JVM garbage collection.
		System.gc();
	}

	public static boolean isInitialized()
	{
		if (instance != null) {
			synchronized (runtimeState)
			{
				return runtimeState == State.INITIALIZED;
			}
		}
		return false;
	}

	public static boolean isDisposed()
	{
		if (instance != null) {
			synchronized (runtimeState)
			{
				return runtimeState == State.DISPOSED;
			}
		}
		return true;
	}

	public KrollApplication getKrollApplication()
	{
		if (krollApplication != null) {
			return krollApplication.get();
		}
		return null;
	}

	public boolean isRuntimeThread()
	{
		return Thread.currentThread().getId() == threadId;
	}

	public long getThreadId()
	{
		return threadId;
	}

	private void doInit()
	{
		// Do not continue if already initialized.
		if (runtimeState == State.INITIALIZED) {
			return;
		}

		// Make sure this method is being called on the runtime's thread.
		if (!isRuntimeThread()) {
			instance.handler.sendEmptyMessage(MSG_INIT);
			return;
		}

		// If currently scheduled to be disposed, then do so now.
		if (runtimeState == State.RELEASED) {
			internalDispose();
			if (runtimeState != State.DISPOSED) {
				instance.handler.sendEmptyMessage(MSG_INIT);
				return;
			}
		}

		// Initialize the JavaScript runtime.
		initRuntime();
		runtimeState = State.INITIALIZED;
	}

	public void dispose()
	{
		// Flag the runtime as "released" to indicate that it's about to be disposed.
		synchronized (runtimeState)
		{
			switch (runtimeState) {
				case RELEASED:
				case DISPOSED:
					return;
			}
			runtimeState = State.RELEASED;
		}

		// Dispose the runtime on the thread it was created on.
		Log.d(TAG, "Disposing runtime.", Log.DEBUG_MODE);
		internalDispose();
	}

	public void runModuleBytes(byte[] source, String filename, KrollProxySupport activityProxy)
	{
		if (isRuntimeThread()) {
			doRunModuleBytes(source, filename, activityProxy);

		} else {
			Message message = handler.obtainMessage(MSG_RUN_MODULE_BYTES, activityProxy);
			message.getData().putByteArray(PROPERTY_SOURCE, source);
			message.getData().putString(PROPERTY_FILENAME, filename);
			message.sendToTarget();
		}
	}

	public void runModule(String source, String filename, KrollProxySupport activityProxy)
	{
		if (isRuntimeThread()) {
			doRunModule(source, filename, activityProxy);

		} else {
			Message message = handler.obtainMessage(MSG_RUN_MODULE, activityProxy);
			message.getData().putString(PROPERTY_SOURCE, source);
			message.getData().putString(PROPERTY_FILENAME, filename);
			message.sendToTarget();
		}
	}

	/**
	 * Equivalent to <pre>evalString(source, SOURCE_ANONYMOUS)</pre>
	 * @see #evalString(String, String)
	 * @param source A string containing Javascript source
	 * @return The Java representation of the return value of {@code source}, as long as Kroll supports the return value
	 */
	public Object evalString(String source)
	{
		return evalString(source, SOURCE_ANONYMOUS);
	}

	/**
	 * Evaluates a String of Javascript code, returning the result of the execution
	 * when this method is called on the KrollRuntime thread. If this method is called
	 * ony any other thread, then the code is executed asynchronous, and this method returns null.
	 *
	 * Currently, Kroll supports converting the following Javascript return types:
	 * <ul>
	 * <li>Primitives (String, Number, Boolean, etc)</li>
	 * <li>Javascript object literals as {@link org.appcelerator.kroll.KrollDict}</li>
	 * <li>Arrays</li>
	 * <li>Any Proxy type that extends {@link org.appcelerator.kroll.KrollProxy}</li>
	 * </ul>
	 * @param source A string containing Javascript source
	 * @param filename The name of the filename represented by {@code source}
	 * @return The Java representation of the return value of {@code source}, as long as Kroll supports the return value
	 */
	public Object evalString(String source, String filename)
	{
		if (isRuntimeThread()) {
			return doEvalString(source, filename);

		} else {
			Message message = handler.obtainMessage(MSG_EVAL_STRING);
			message.getData().putString(PROPERTY_SOURCE, source);
			message.getData().putString(PROPERTY_FILENAME, filename);
			message.sendToTarget();
			return null;
		}
	}

	public int getThreadStackSize(Context context)
	{
		if (context instanceof KrollApplication app) {
			return app.getThreadStackSize();
		}
		return DEFAULT_THREAD_STACK_SIZE;
	}

	public boolean handleMessage(Message msg)
	{
		switch (msg.what) {
			case MSG_INIT: {
				doInit();
				return true;
			}

			case MSG_DISPOSE: {
				internalDispose();
				return true;
			}

			case MSG_RUN_MODULE: {
				String source = msg.getData().getString(PROPERTY_SOURCE);
				String filename = msg.getData().getString(PROPERTY_FILENAME);
				KrollProxySupport activityProxy = (KrollProxySupport) msg.obj;

				doRunModule(source, filename, activityProxy);
				return true;
			}

			case MSG_EVAL_STRING: {
				String source = msg.getData().getString(PROPERTY_SOURCE);
				String filename = msg.getData().getString(PROPERTY_FILENAME);

				doEvalString(source, filename);
				return true;
			}

			case MSG_RUN_MODULE_BYTES: {
				byte[] source = msg.getData().getByteArray(PROPERTY_SOURCE);
				String filename = msg.getData().getString(PROPERTY_FILENAME);
				KrollProxySupport activityProxy = (KrollProxySupport) msg.obj;

				doRunModuleBytes(source, filename, activityProxy);
				return true;
			}
		}

		return false;
	}

	/**
	 * This method is expected to be called for every Titanium activity that has been created.
	 * This will startup the JavaScript runtime when the activity count is 1 (the first activity created).
	 * <p>
	 * You must call the decrementActivityRefCount() when the Titanium activity is being destroyed.
	 */
	public static void incrementActivityRefCount()
	{
		// Increment the activity count.
		activityRefCount++;

		// If this is the 1st activity, then start up the runtime, if not done already.
		if ((activityRefCount == 1) && (instance != null)) {
			instance.doInit();
		}
	}

	public static void decrementActivityRefCount(boolean willDisposeRuntime)
	{
		// Validate.
		if (activityRefCount <= 0) {
			Log.e(TAG, "The decrementActivityRefCount() method was called while count is zero.");
			return;
		}

		// Decrement the activity count.
		activityRefCount--;

		// Terminate the runtime if activity count is zero.
		if (!willDisposeRuntime) {
			return;
		}
		if ((activityRefCount > 0) || (instance == null)) {
			return;
		}
		instance.dispose();
	}

	public static int getActivityRefCount()
	{
		return activityRefCount;
	}

	// Similar to {@link #incrementActivityRefCount} but for a Titanium Service.
	public static void incrementServiceReceiverRefCount()
	{
		serviceReceiverRefCount++;
	}

	public static void decrementServiceReceiverRefCount()
	{
		if (serviceReceiverRefCount > 0) {
			serviceReceiverRefCount--;
		} else {
			Log.e(TAG, "The decrementServiceReceiverRefCount() method was called while count is zero.");
		}
	}

	public static int getServiceReceiverRefCount()
	{
		return serviceReceiverRefCount;
	}

	/**
	 * Starts up the JavaScript runtime if it was disposed after the last Titanium activity was destroyed.
	 * <p>
	 * Services and broadcast receivers must call this before they run JavaScript, because Android can
	 * start them while no activity exists and the runtime is only restarted by the first activity.
	 * Does nothing if the runtime is already initialized.
	 */
	public static void initIfDisposed()
	{
		if ((instance != null) && !isInitialized()) {
			instance.doInit();
		}
	}

	private void internalDispose()
	{
		// Make sure this method is called on the runtime's thread.
		if (!isRuntimeThread()) {
			handler.sendEmptyMessage(MSG_DISPOSE);
			return;
		}

		// Do not continue if already disposed/disposing.
		synchronized (runtimeState)
		{
			if (runtimeState != State.RELEASED) {
				return;
			}
			if (isDisposing) {
				return;
			}
			isDisposing = true;
		}

		// Invoke all OnDisposingListener objects before disposing this runtime.
		onDisposing(this);

		// Dispose/terminate the runtime.
		doDispose();
		synchronized (runtimeState)
		{
			runtimeState = State.DISPOSED;
			isDisposing = false;
		}

		// Request the application to dispose its native resources.
		KrollApplication app = krollApplication.get();
		if (app != null) {
			app.dispose();
		}
	}

	public KrollEvaluator getEvaluator()
	{
		return evaluator;
	}

	public void setEvaluator(KrollEvaluator eval)
	{
		evaluator = eval;
	}

	public void setGCFlag()
	{
		// No-op V8 should override.
	}

	public void forceGC()
	{
		// No-op V8 should override.
	}

	public State getRuntimeState()
	{
		return runtimeState;
	}

	/**
	 * Sets the default exception handler for the runtime. There can only be one default exception handler set at a
	 * time.
	 *
	 * @param handler The exception handler to set
	 */
	public static void setPrimaryExceptionHandler(KrollExceptionHandler handler)
	{
		if (instance != null) {
			instance.primaryExceptionHandler = handler;
		}
	}

	/**
	 * Adds an exception handler to a list of handlers that will be called in addition to the default one. To replace the
	 * default exception, use {@link #setPrimaryExceptionHandler(KrollExceptionHandler)}.
	 *
	 * @param handler The exception handler to set
	 * @param key The key for the exception handler
	 */
	public static void addAdditionalExceptionHandler(KrollExceptionHandler handler, String key)
	{
		if (instance != null && key != null) {
			instance.exceptionHandlers.put(key, handler);
		}
	}

	/**
	 * Removes the exception handler from the list of additional handlers. This will not affect the default handler.
	 * @param key The key for the exception handler
	 */
	public static void removeExceptionHandler(String key)
	{
		if (instance != null && key != null) {
			instance.exceptionHandlers.remove(key);
		}
	}

	/**
	 * Marks the start or the end of an "uncaughtException" event dispatch.
	 * <p>
	 * Promise rejections created while the event is being handled must not be
	 * reported again, otherwise a listener that rejects would recurse forever.
	 * Several events can be queued at the same time, so the dispatches are counted.
	 * Each call with <code>true</code> must be followed by one call with <code>false</code>.
	 */
	public static void setHandlingException(boolean value)
	{
		if (value) {
			handlingExceptionCount.incrementAndGet();
		} else if (handlingExceptionCount.decrementAndGet() < 0) {
			handlingExceptionCount.set(0);
		}
	}

	/**
	 * Gets whether an "uncaughtException" event is currently being dispatched.
	 */
	public static boolean isHandlingException()
	{
		return handlingExceptionCount.get() > 0;
	}

	public static void dispatchException(final String title, final String message, final String sourceName,
										 final int line, final String lineSource, final int lineOffset,
										 final String jsStack, final String javaStack)
	{
		dispatchException(title, message, sourceName, line, lineSource, lineOffset, jsStack, javaStack, false);
	}

	/**
	 * Dispatches an unhandled promise rejection to the registered exception handlers.
	 * <p>
	 * Unlike {@link #dispatchException}, the primary handler logs the rejection and fires
	 * the "uncaughtException" event without opening an error dialog, since ignored promise
	 * rejections are common in third-party code.
	 */
	public static void dispatchRejection(final String title, final String message, final String sourceName,
										 final int line, final String lineSource, final int lineOffset,
										 final String jsStack, final String javaStack)
	{
		dispatchException(title, message, sourceName, line, lineSource, lineOffset, jsStack, javaStack, true);
	}

	private static void dispatchException(final String title, final String message, final String sourceName,
										  final int line, final String lineSource, final int lineOffset,
										  final String jsStack, final String javaStack, final boolean isRejection)
	{
		if (instance != null) {
			HashMap<String, KrollExceptionHandler> handlers = instance.exceptionHandlers;
			ExceptionMessage exceptionMessage =
				new ExceptionMessage(title, message, sourceName, line, lineSource, lineOffset, jsStack, javaStack);
			exceptionMessage.showDialog = !isRejection;

			if (!handlers.isEmpty()) {
				for (KrollExceptionHandler handler : handlers.values()) {
					if (handler != null) {
						if (isRejection) {
							handler.handleRejection(exceptionMessage);
						} else {
							handler.handleException(exceptionMessage);
						}
					}
				}
				return;
			}

			// Handle exception with defaultExceptionHandler
			if (instance.primaryExceptionHandler != null) {
				if (isRejection) {
					instance.primaryExceptionHandler.handleRejection(exceptionMessage);
				} else {
					instance.primaryExceptionHandler.handleException(exceptionMessage);
				}
			}
		}
	}

	/**
	 * Adds a listener to be invoked just before a Titanium JavaScript runtime instance has been terminated.
	 * <p>
	 * You cannot add the same listener instance twice. Duplicate listener instances will be ignored.
	 * @param listener The listener to be added. Null references will be ignored.
	 */
	public static void addOnDisposingListener(KrollRuntime.OnDisposingListener listener)
	{
		if ((listener != null) && (disposingListeners.contains(listener) == false)) {
			disposingListeners.add(listener);
		}
	}

	/**
	 * Removes the given listener by reference that was added via the addOnDisposingListener() method.
	 * @param listener The listener to be removed by reference. Can be null.
	 */
	public static void removeOnDisposingListener(KrollRuntime.OnDisposingListener listener)
	{
		if (listener != null) {
			disposingListeners.remove(listener);
		}
	}

	/**
	 * This method is intended to be called just before the given runtime's doDispose() method has been called.
	 * Invokes all "OnDisposingListener" objects, allowing them to perform final cleanup operations.
	 * @param runtime The runtime instance that is about to be disposed of. Can be null.
	 */
	private static void onDisposing(KrollRuntime runtime)
	{
		// Validate.
		if (runtime == null) {
			return;
		}

		// Create a shallow copy of all listeners to be iterated down below.
		// We do this because an invoked listener can add/remove listeners in main collection.
		ArrayList<OnDisposingListener> clonedListeners =
			(ArrayList<OnDisposingListener>) KrollRuntime.disposingListeners.clone();
		if (clonedListeners == null) {
			return;
		}

		// Notify all listeners.
		for (OnDisposingListener listener : clonedListeners) {
			if (KrollRuntime.disposingListeners.contains(listener)) {
				// Previous listener did not remove this listener. Invoke it.
				try {
					listener.onDisposing(runtime);
				} catch (Exception ex) {
					Log.e(TAG, "OnDisposingListener threw an exception.", ex);
				}
			}
		}
	}

	public abstract void doDispose();
	public abstract void doRunModuleBytes(byte[] source, String filename, KrollProxySupport activityProxy);
	public abstract void doRunModule(String source, String filename, KrollProxySupport activityProxy);
	public abstract Object doEvalString(String source, String filename);

	public abstract String getRuntimeName();
	public abstract void initRuntime();
	public abstract void initObject(KrollProxySupport proxy);
	@NonNull
	public abstract KrollPromise createPromise();
}

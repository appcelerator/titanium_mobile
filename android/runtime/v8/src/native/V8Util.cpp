/**
 * Titanium SDK
 * Copyright TiDev, Inc. 04/07/2022-Present
 * Licensed under the terms of the Apache Public License
 * Please see the LICENSE included with this distribution for details.
 */
#include <cstring>
#include <sstream>
#include <vector>

#include "V8Util.h"
#include "JNIUtil.h"
#include "TypeConverter.h"
#include "V8Runtime.h"

namespace titanium {
using namespace v8;

#define TAG "V8Util"

Utf8Value::Utf8Value(v8::Local<v8::Value> value) : length_(0), str_(str_st_)
{
	if (value.IsEmpty()) return;
	v8::Isolate* isolate = v8::Isolate::GetCurrent();
	Local<Context> context = isolate->GetCurrentContext();
	v8::MaybeLocal<v8::String> maybeString = value->ToString(context);
	if (maybeString.IsEmpty()) return;
	Local<String> string = maybeString.ToLocalChecked();
	// Allocate enough space to include the null terminator
	size_t len = (3 * string->Length()) + 1;
	if (len > sizeof(str_st_)) {
		str_ = static_cast<char*>(malloc(len));
		//CHECK_NE(str_, nullptr);
	}
	const int flags = v8::String::NO_NULL_TERMINATION | v8::String::REPLACE_INVALID_UTF8;
	length_ = string->WriteUtf8(isolate, str_, len, 0, flags);
	str_[length_] = '\0';
}

Local<Value> V8Util::executeString(Isolate* isolate, Local<String> source, Local<Value> filename)
{
	Local<Context> context = isolate->GetCurrentContext();
	EscapableHandleScope scope(isolate);
	TryCatch tryCatch(isolate);

	ScriptOrigin origin(filename);
	MaybeLocal<Script> maybeScript = Script::Compile(context, source, &origin);
	if (maybeScript.IsEmpty()) {
		LOGF(TAG, "Script source is empty");
		reportException(isolate, tryCatch, true);
		return scope.Escape(Undefined(isolate));
	}

	Local<Script> script = maybeScript.ToLocalChecked();
	MaybeLocal<Value> result = script->Run(context);
	if (result.IsEmpty()) {
		LOGF(TAG, "Script result is empty");
		reportException(isolate, tryCatch, true);
		return scope.Escape(Undefined(isolate));
	}

	return scope.Escape(result.ToLocalChecked());
}

Local<Value> V8Util::newInstanceFromConstructorTemplate(Persistent<FunctionTemplate>& t, const FunctionCallbackInfo<Value>& args)
{
	Isolate* isolate = args.GetIsolate();
	EscapableHandleScope scope(isolate);

	const int argc = args.Length();
	const int stackLimit = 8;
	Local<Value> stackBuf[stackLimit];
	Local<Value>* argv = (argc <= stackLimit) ? stackBuf : new Local<Value>[argc];
	for (int i = 0; i < argc; ++i) {
		argv[i] = args[i];
	}

	Local<Context> context = isolate->GetCurrentContext();

	TryCatch tryCatch(isolate);
	Local<Value> nativeObject;
	Local<Object> instance;
	Local<Function> function;
	MaybeLocal<Function> maybeFunction = t.Get(isolate)->GetFunction(context);
	if (!maybeFunction.ToLocal(&function)) {
		if (argv != stackBuf) delete[] argv;
		V8Util::fatalException(isolate, tryCatch);
		return scope.Escape(Undefined(isolate));
	}

	MaybeLocal<Object> maybeInstance = function->NewInstance(context, argc, argv);
	if (argv != stackBuf) delete[] argv;
	if (!maybeInstance.ToLocal(&instance)) {
		V8Util::fatalException(isolate, tryCatch);
		return scope.Escape(Undefined(isolate));
	}
	return scope.Escape(instance);
}

void V8Util::objectExtend(Local<Object> dest, Local<Object> src)
{
	V8Util::objectExtend(Isolate::GetCurrent(), dest, src);
}

void V8Util::objectExtend(Isolate* isolate, Local<Object> dest, Local<Object> src)
{
	Local<Context> context = isolate->GetCurrentContext();
	Local<Array> names = src->GetOwnPropertyNames(context).ToLocalChecked();
	int length = names->Length();

	for (int i = 0; i < length; ++i) {
		Local<Value> name = names->Get(context, i).ToLocalChecked();
		Local<Value> value = src->Get(context, name).ToLocalChecked();
		dest->Set(context, name, value);
	}
}

#define EXC_TAG "V8Exception"

void V8Util::reportException(Isolate* isolate, TryCatch &tryCatch, bool showLine)
{
	HandleScope scope(isolate);
	Local<Context> context = isolate->GetCurrentContext();
	Local<Message> message = tryCatch.Message();

	if (showLine && !message.IsEmpty()) {
		String::Utf8Value filename(isolate, message->GetScriptResourceName());
		String::Utf8Value msg(isolate, message->Get());
		Maybe<int> linenum = message->GetLineNumber(context);
		LOGE(EXC_TAG, "Exception occurred at %s:%i: %s", *filename, linenum.FromMaybe(-1), *msg);
	}

	// Log the stack trace if we have one
	MaybeLocal<Value> maybeStackTrace = tryCatch.StackTrace(context);
	if (!maybeStackTrace.IsEmpty()) {
		Local<Value> stack = maybeStackTrace.ToLocalChecked();
		String::Utf8Value trace(isolate, stack);
		if (trace.length() > 0 && !stack->IsUndefined()) {
			LOGD(EXC_TAG, *trace);
			return;
		}
	}

	// no/empty stack trace, so if the exception is an object,
	// try to get the 'message' and 'name' properties
	Local<Value> exception = tryCatch.Exception();
	if (exception->IsObject()) {
		Local<Object> exceptionObj = exception.As<Object>();
		MaybeLocal<Value> message = exceptionObj->Get(context, NEW_SYMBOL(isolate, "message"));
		MaybeLocal<Value> name = exceptionObj->Get(context, NEW_SYMBOL(isolate, "name"));

		if (!message.IsEmpty() && !message.ToLocalChecked()->IsUndefined() && !name.IsEmpty() && !name.ToLocalChecked()->IsUndefined()) {
			String::Utf8Value nameValue(isolate, name.ToLocalChecked());
			String::Utf8Value messageValue(isolate, message.ToLocalChecked());
			LOGE(EXC_TAG, "%s: %s", *nameValue, *messageValue);
			return;
		}
	}

	// Fall back to logging exception as a string
	String::Utf8Value error(isolate, exception);
	LOGE(EXC_TAG, *error);
}

namespace {

struct PendingRejection {
	v8::Global<v8::Promise> promise;
	v8::Global<v8::Value> reason;
	v8::Global<v8::Message> message;
};

std::vector<PendingRejection> pendingRejections;
bool reportingRejections = false;

// Converts the given value to a string without ever leaving an exception pending
// in the isolate (e.g. a thrown Symbol or a user-defined toString() that throws).
Local<Value> toSafeString(Isolate* isolate, Local<Context> context, Local<Value> value, Local<Value> fallback)
{
	if (!value.IsEmpty()) {
		if (value->IsString()) {
			return value;
		}

		TryCatch tryCatch(isolate);
		Local<String> string;
		if (value->ToString(context).ToLocal(&string)) {
			return string;
		}
	}

	return fallback;
}

// Obtains the JavaScript and Java stack traces of the given exception. Falls back
// to the message's captured stack trace when the value has no "stack" property.
void getExceptionStacks(Isolate* isolate, Local<Context> context, Local<Value> exception, Local<Message> message,
	bool useCurrentStackTrace, Local<Value> &jsStack, Local<Value> &javaStack)
{
	jsStack = Undefined(isolate);
	javaStack = Undefined(isolate);

	if (!exception.IsEmpty() && exception->IsObject()) {
		Local<Object> error = exception.As<Object>();
		Local<Value> value;

		// Accessing these properties may run user code (e.g. a throwing getter),
		// so keep a TryCatch around each access.
		{
			TryCatch tryCatch(isolate);
			if (error->Get(context, STRING_NEW(isolate, "stack")).ToLocal(&value) && !value->IsNullOrUndefined()) {
				jsStack = toSafeString(isolate, context, value, Undefined(isolate));
			}
		}
		{
			TryCatch tryCatch(isolate);
			if (error->Get(context, STRING_NEW(isolate, "nativeStack")).ToLocal(&value) && !value->IsNullOrUndefined()) {
				javaStack = toSafeString(isolate, context, value, Undefined(isolate));
			}
		}
	}

	if (jsStack->IsNullOrUndefined()) {
		Local<StackTrace> frames;
		if (!message.IsEmpty()) {
			frames = message->GetStackTrace();
		}
		if ((frames.IsEmpty() || !frames->GetFrameCount()) && useCurrentStackTrace) {
			frames = StackTrace::CurrentStackTrace(isolate, MAX_STACK);
		}
		if (!frames.IsEmpty() && frames->GetFrameCount() > 0) {
			std::string stackString = V8Util::stackTraceString(isolate, frames);
			if (!stackString.empty()) {
				jsStack = String::NewFromUtf8(isolate, stackString.c_str(), v8::NewStringType::kNormal).ToLocalChecked();
			}
		}
	}
}

// Forwards an exception to the Java error handler.
void dispatchExceptionToJava(Isolate* isolate, jmethodID dispatchMethod, const char* titleText,
	Local<Value> messageText, Local<Value> resourceName, int line, Local<Value> sourceLine,
	int column, Local<Value> jsStack, Local<Value> javaStack)
{
	JNIEnv* env = JNIUtil::getJNIEnv();
	if (env == nullptr) {
		return;
	}

	jstring title = env->NewStringUTF(titleText);
	jstring errorMessage = TypeConverter::jsValueToJavaString(isolate, env, messageText);
	jstring resourceNameString = TypeConverter::jsValueToJavaString(isolate, env, resourceName);
	jstring sourceLineString = TypeConverter::jsValueToJavaString(isolate, env, sourceLine);
	jstring jsStackString = TypeConverter::jsValueToJavaString(isolate, env, jsStack);
	jstring javaStackString = TypeConverter::jsValueToJavaString(isolate, env, javaStack);

	env->CallStaticVoidMethod(
		JNIUtil::krollRuntimeClass,
		dispatchMethod,
		title,
		errorMessage,
		resourceNameString,
		line,
		sourceLineString,
		column,
		jsStackString,
		javaStackString);

	// Never leave a pending Java exception behind in the JNI environment.
	if (env->ExceptionCheck()) {
		env->ExceptionDescribe();
		env->ExceptionClear();
	}

	env->DeleteLocalRef(title);
	env->DeleteLocalRef(errorMessage);
	env->DeleteLocalRef(resourceNameString);
	env->DeleteLocalRef(sourceLineString);
	env->DeleteLocalRef(jsStackString);
	env->DeleteLocalRef(javaStackString);
}

void reportPendingRejection(Isolate* isolate, Local<Context> context, Local<Value> reason, Local<Message> message)
{
	Local<Value> messageText;
	Local<Value> resourceName;
	Local<Value> sourceLine = Null(isolate);
	int line = -1;
	int column = -1;

	if (!message.IsEmpty()) {
		messageText = message->Get();
		resourceName = message->GetScriptResourceName();
		line = message->GetLineNumber(context).FromMaybe(-1);
		column = message->GetEndColumn(context).FromMaybe(-1);

		Local<String> messageSourceLine;
		if (message->GetSourceLine(context).ToLocal(&messageSourceLine)) {
			sourceLine = messageSourceLine;
		}
	}

	// TiExceptionHandler computes "column - 1" spaces for its caret marker, so a
	// negative column would make it throw a NegativeArraySizeException.
	if (column < 1) {
		column = 1;
	}

	messageText = toSafeString(isolate, context, messageText,
		STRING_NEW(isolate, "Unhandled promise rejection"));
	resourceName = toSafeString(isolate, context, resourceName, Undefined(isolate));

	Local<Value> jsStack;
	Local<Value> javaStack;
	getExceptionStacks(isolate, context, reason, message, false, jsStack, javaStack);

	String::Utf8Value utf8Message(isolate, messageText);
	LOGE(TAG, "%s", (*utf8Message != nullptr) ? *utf8Message : "");
	if (!resourceName->IsNullOrUndefined()) {
		String::Utf8Value utf8ResourceName(isolate, resourceName);
		String::Utf8Value utf8SourceLine(isolate, sourceLine);
		LOGE(TAG, "%s @ %d >>> %s",
			(*utf8ResourceName != nullptr) ? *utf8ResourceName : "",
			line,
			(*utf8SourceLine != nullptr) ? *utf8SourceLine : "");
	}

	dispatchExceptionToJava(isolate, JNIUtil::krollRuntimeDispatchRejectionMethod, "Rejected Promise",
		messageText, resourceName, line, sourceLine, column, jsStack, javaStack);
}

} // namespace

void V8Util::reportRejection(v8::PromiseRejectMessage data)
{
	Isolate* isolate = Isolate::GetCurrent();
	if (isolate == nullptr) {
		return;
	}

	// Rejections created while reporting (for example by an application's
	// "uncaughtException" listener) must not be fed back into the reporter,
	// otherwise a listener that rejects would cause an endless report loop.
	if (reportingRejections) {
		LOGD(EXC_TAG, "Promise rejection ignored while reporting another rejection");
		return;
	}

	HandleScope scope(isolate);
	Local<Promise> promise = data.GetPromise();
	if (promise.IsEmpty()) {
		return;
	}

	switch (data.GetEvent()) {
		case v8::kPromiseRejectWithNoHandler: {
			// A rejection created while an "uncaughtException" event is being
			// handled (e.g. by the listener itself) must be ignored, otherwise a
			// listener that rejects would recurse forever.
			if (JNIUtil::isHandlingException()) {
				LOGD(EXC_TAG, "Promise rejection ignored while dispatching uncaughtException");
				return;
			}

			Local<Value> reason = data.GetValue();
			if (reason.IsEmpty()) {
				return;
			}

			// Capture a message here, while the rejection stack is still current.
			// Error objects carry their own stack and are handled at report time.
			Local<Message> message;
			if (!reason->IsNullOrUndefined() && !reason->IsNativeError()) {
				message = Exception::CreateMessage(isolate, reason);
			}

			pendingRejections.emplace_back();
			PendingRejection& rejection = pendingRejections.back();
			rejection.promise.Reset(isolate, promise);
			rejection.reason.Reset(isolate, reason);
			if (!message.IsEmpty()) {
				rejection.message.Reset(isolate, message);
			}
			return;
		}

		case v8::kPromiseHandlerAddedAfterReject: {
			// The rejection is no longer unhandled, so it must not be reported.
			for (auto it = pendingRejections.begin(); it != pendingRejections.end(); ++it) {
				Local<Promise> tracked = it->promise.Get(isolate);
				if (!tracked.IsEmpty() && tracked->StrictEquals(promise)) {
					pendingRejections.erase(it);
					return;
				}
			}
			return;
		}

		default:
			// kPromiseRejectAfterResolved / kPromiseResolveAfterResolved report
			// attempts to settle an already settled promise. They are not
			// unhandled rejections and are ignored.
			return;
	}
}

void V8Util::onMicrotasksCompleted(Isolate* isolate, void*)
{
	if (pendingRejections.empty() || reportingRejections) {
		return;
	}

	HandleScope scope(isolate);
	Local<Context> context = isolate->GetCurrentContext();
	if (context.IsEmpty() && V8Runtime::v8_isolate != nullptr) {
		context = V8Runtime::GlobalContext();
	}
	if (context.IsEmpty()) {
		// The runtime is being torn down; keep the entries around for a later flush.
		return;
	}
	// The string conversions below read the current context of the isolate.
	Context::Scope contextScope(context);

	// Report once the microtask queue has drained and .catch() handlers had a
	// chance to attach.
	reportingRejections = true;

	std::vector<PendingRejection> rejections;
	rejections.swap(pendingRejections);

	for (PendingRejection& rejection : rejections) {
		Local<Promise> promise = rejection.promise.Get(isolate);
		Local<Value> reason = rejection.reason.Get(isolate);

		// A handler may have been attached while the previous rejections were
		// being reported, after the list above was swapped.
		if (promise.IsEmpty() || promise->HasHandler() || reason.IsEmpty()) {
			continue;
		}

		Local<Message> message;
		if (!rejection.message.IsEmpty()) {
			message = rejection.message.Get(isolate);
		} else if (reason->IsNativeError()) {
			TryCatch tryCatch(isolate);
			message = Exception::CreateMessage(isolate, reason);
		}

		reportPendingRejection(isolate, context, reason, message);
	}

	reportingRejections = false;
}

void V8Util::openJSErrorDialog(Isolate* isolate, TryCatch &tryCatch)
{
	HandleScope scope(isolate);

	Local<Context> context = isolate->GetCurrentContext();
	Local<Message> message = tryCatch.Message();
	Local<Value> exception = tryCatch.Exception();

	Local<Value> jsStack;
	Local<Value> javaStack;
	getExceptionStacks(isolate, context, exception, message, true, jsStack, javaStack);

	dispatchExceptionToJava(isolate, JNIUtil::krollRuntimeDispatchExceptionMethod, "Runtime Error",
		message->Get(),
		message->GetScriptResourceName(),
		message->GetLineNumber(context).FromMaybe(-1),
		message->GetSourceLine(context).FromMaybe(Null(isolate).As<Value>()),
		message->GetEndColumn(context).FromMaybe(-1),
		jsStack,
		javaStack);
}

static int uncaughtExceptionCounter = 0;

void V8Util::fatalException(Isolate* isolate, TryCatch &tryCatch)
{
	HandleScope scope(isolate);

	// Check if uncaught_exception_counter indicates a recursion
	if (uncaughtExceptionCounter > 0) {
		reportException(isolate, tryCatch, true);
		LOGF(TAG, "Double exception fault");
	}
	reportException(isolate, tryCatch, true);
}

Local<String> V8Util::jsonStringify(Isolate* isolate, Local<Value> value)
{
	EscapableHandleScope scope(isolate);
	Local<Context> context = isolate->GetCurrentContext();

	TryCatch tryCatch(isolate);

	MaybeLocal<Value> jsonGlobal = context->Global()->Get(context, STRING_NEW(isolate, "JSON"));
	if (jsonGlobal.IsEmpty()) {
		LOGE(TAG, "!!!! JSON global not found/accessible !!!");
		return scope.Escape(STRING_NEW(isolate, "ERROR"));
	}

	Local<Object> jsonObject = jsonGlobal.ToLocalChecked().As<Object>();
	MaybeLocal<Value> stringifyValue = jsonObject->Get(context, STRING_NEW(isolate, "stringify"));
	if (stringifyValue.IsEmpty()) {
		LOGE(TAG, "!!!! JSON.stringifyValue not found/accessible !!!");
		return scope.Escape(STRING_NEW(isolate, "ERROR"));
	}

	Local<Function> stringify = stringifyValue.ToLocalChecked().As<Function>();
	Local<Value> args[] = { value };
	MaybeLocal<Value> result = stringify->Call(context, jsonObject, 1, args);
	if (result.IsEmpty()) {
		LOGE(TAG, "!!!! JSON.stringify() result is null/undefined.!!!");
		return scope.Escape(STRING_NEW(isolate, "ERROR"));
	}

	return scope.Escape(result.ToLocalChecked().As<String>());
}

bool V8Util::constructorNameMatches(Isolate* isolate, Local<Object> object, const char* name)
{
	HandleScope scope(isolate);
	Local<String> constructorName = object->GetConstructorName();
	return strcmp(*String::Utf8Value(isolate, constructorName), name) == 0;
}

static Persistent<Function> isNaNFunction;

bool V8Util::isNaN(Isolate* isolate, Local<Value> value)
{
	HandleScope scope(isolate);
	Local<Context> context = isolate->GetCurrentContext();
	Local<Object> global = context->Global();

	if (isNaNFunction.IsEmpty()) {
		MaybeLocal<Value> isNaNValue = global->Get(context, NEW_SYMBOL(isolate, "isNaN"));
		if (isNaNValue.IsEmpty()) {
			LOGE(TAG, "!!!! global isNaN function not found/inaccessible. !!!");
			return false;
		}
		isNaNFunction.Reset(isolate, isNaNValue.ToLocalChecked().As<Function>());
	}

	Local<Value> args[] = { value };
	MaybeLocal<Value> result = isNaNFunction.Get(isolate)->Call(context, global, 1, args);
	return result.FromMaybe(False(isolate).As<Value>())->BooleanValue(isolate);
}

void V8Util::dispose()
{
	pendingRejections.clear();
	reportingRejections = false;

	isNaNFunction.Reset();
}

std::string V8Util::stackTraceString(Isolate* isolate, Local<StackTrace> frames, int maxCount) {
	if (frames.IsEmpty()) {
		return std::string();
	}

	std::stringstream stack;

	for (int i = 0, count = frames->GetFrameCount() < maxCount ? frames->GetFrameCount() : maxCount; i < count; i++) {
		v8::Local<v8::StackFrame> frame = frames->GetFrame(isolate, i);

		v8::String::Utf8Value jsFunctionName(isolate, frame->GetFunctionName());
		std::string functionName = std::string(*jsFunctionName, jsFunctionName.length());

		v8::String::Utf8Value jsScriptName(isolate, frame->GetScriptName());
		std::string scriptName = std::string(*jsScriptName, jsScriptName.length());

		stack << "    at " << functionName << "(" << scriptName << ":" << frame->GetLineNumber() << ":" << frame->GetColumn() << ")" << std::endl;
	}

	return stack.str();
}

}

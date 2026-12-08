/* Titanium SDK — Apache-2.0. Run as Resources/app.js with the patched SDK. */
'use strict';
const window = Ti.UI.createWindow({ backgroundColor: '#F2F2F7', title: 'SDK Notifications', orientationModes: [Ti.UI.PORTRAIT, Ti.UI.LANDSCAPE_LEFT, Ti.UI.LANDSCAPE_RIGHT] });
const scroll = Ti.UI.createScrollView({ layout: 'vertical', contentHeight: Ti.UI.SIZE,
	contentWidth: Ti.UI.FILL, top: 0, bottom: 0 });
window.add(scroll);
let position = 'bottom';
let sequence = 0;
let active = [];
let closed = false;
let appearance = 0;
const originalAppearance = Ti.UI.overrideUserInterfaceStyle;
const messages = [
	{ title: 'Connection Failed', message: 'Please try again.', symbol: 'exclamationmark.triangle.fill', tintColor: '#FF3B30' },
	{ title: 'Pending Action', message: 'Review your changes.', symbol: 'arrowshape.bounce.right.fill', tintColor: '#FFCC00' },
	{ title: 'Success', message: 'Your changes have been saved.', symbol: 'checkmark.circle.fill', tintColor: '#34C759' }
];
const intro = Ti.UI.createLabel({ text: 'Ti.UI.createNotification()\nLiquid Glass toasts, managed by the SDK.', top: 50, height: 80, left: 24, right: 24, color: '#000000', textAlign: 'center' });
scroll.add(intro);
const events = Ti.UI.createLabel({ text: 'Events appear here.', height: 150, left: 24, right: 24, top: 18, color: '#666666', font: { fontSize: 12 } });
const lines = [];
/** Record a lifecycle event in the bounded on-screen log. */
function record(event) {
	if (closed) return;
	lines.unshift(event.type + (event.reason ? ' · ' + event.reason : '') + ' · ' + event.id.slice(0, 8));
	events.text = lines.slice(0, 8).join('\n');
}
function completed(event) {
	record(event);
	active = active.filter(item => item !== event.notification);
	event.notification.removeEventListener('click', record);
	event.notification.removeEventListener('completed', completed);
}
/** Present one of the original samples with optional overrides. */
function show(options) {
	if (active.length >= 3) return;
	const toast = Ti.UI.createNotification(Object.assign({}, messages[sequence++ % messages.length], {
		window, position, bottomOffset: 12, keyboardOffset: 24, duration: Ti.UI.NOTIFICATION_DURATION_LONG
	}, options));
	toast.addEventListener('click', record);
	toast.addEventListener('completed', completed);
	active.push(toast);
	toast.show();
}
/** Add one demo action. */
function button(title, action) {
	const view = Ti.UI.createButton({ title, height: 52, left: 20, right: 20, top: 10, color: '#007AFF', backgroundColor: '#FFFFFF', borderRadius: 20 });
	view.addEventListener('click', action);
	scroll.add(view);
}
button('Core API · message + SHORT duration', () => show({ title: '', message: 'Please stand by', duration: Ti.UI.NOTIFICATION_DURATION_SHORT }));
button('Add original Ti.Toasts sample', () => show({ timeout: 0 }));
button('Thin symbol / bold action', () => show({ timeout: 0, symbolWeight: 'thin', actionSymbolWeight: 'bold' }));
button('Blue/yellow trash action', () => show({ timeout: 0, actionSymbol: 'trash', actionBackgroundColor: '#007AFF', actionSymbolColor: '#FFD60A' }));
button('Top / bottom · move stack', event => {
	position = position === 'bottom' ? 'top' : 'bottom';
	active.forEach(item => { item.position = position; });
	event.source.title = 'Position: ' + position;
});
button('Slight entrance bounce', () => show({ timeout: 0, entranceBounce: 0.5 }));
button('Dismiss on tap', () => show({ timeout: 0, dismissOnClick: true }));
button('Dismiss all', () => active.slice().forEach(item => item.hide()));
button('Appearance · system / light / dark', () => {
	appearance = (appearance + 1) % 3;
	Ti.UI.overrideUserInterfaceStyle = [Ti.UI.USER_INTERFACE_STYLE_UNSPECIFIED, Ti.UI.USER_INTERFACE_STYLE_LIGHT, Ti.UI.USER_INTERFACE_STYLE_DARK][appearance];
	applyAppearance();
});
scroll.add(Ti.UI.createTextField({ hintText: 'Show keyboard to test bottom avoidance', height: 50, top: 15, left: 24, right: 24, color: '#000000', backgroundColor: '#FFFFFF' }));
scroll.add(events);
scroll.add(Ti.UI.createView({ height: 130 }));
window.addEventListener('close', function () {
	closed = true;
	active.forEach(item => {
		item.removeEventListener('click', record);
		item.removeEventListener('completed', completed);
	});
	active = [];
	Ti.UI.removeEventListener('userinterfacestyle', applyAppearance);
	Ti.UI.overrideUserInterfaceStyle = originalAppearance;
});
function applyAppearance() {
	const dark = appearance === 2 || (appearance === 0 && Ti.UI.userInterfaceStyle === Ti.UI.USER_INTERFACE_STYLE_DARK);
	window.backgroundColor = dark ? '#000000' : '#F2F2F7';
	intro.color = dark ? '#FFFFFF' : '#000000';
	events.color = dark ? '#AAAAAA' : '#666666';
	scroll.children.forEach(view => {
		if (view.apiName === 'Ti.UI.Button' || view.apiName === 'Ti.UI.TextField') {
			view.backgroundColor = dark ? '#1C1C1E' : '#FFFFFF';
		}
		if (view.apiName === 'Ti.UI.TextField') view.color = dark ? '#FFFFFF' : '#000000';
	});
}
Ti.UI.addEventListener('userinterfacestyle', applyAppearance);
applyAppearance();
window.open();

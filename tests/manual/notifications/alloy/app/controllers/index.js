$.window.orientationModes = [Ti.UI.PORTRAIT, Ti.UI.LANDSCAPE_LEFT, Ti.UI.LANDSCAPE_RIGHT];
$.toast.window = $.window;
$.toast.title = 'Success';
$.toast.symbol = 'checkmark.circle.fill';
$.toast.symbolWeight = 'thin';
$.toast.actionSymbolWeight = 'bold';
$.toast.actionSymbol = 'trash';
$.toast.actionBackgroundColor = '#007AFF';
$.toast.actionSymbolColor = '#FFD60A';
var position = 'bottom';
function record(event) {
	$.events.text = event.type + (event.reason ? ' · ' + event.reason : '');
}
function showNotification() { $.toast.show(); }
function moveNotification() {
	position = position === 'bottom' ? 'top' : 'bottom';
	$.toast.position = position;
}
function hideNotification() { $.toast.hide(); }
function cleanup() {
	$.toast.removeEventListener('click', record);
	$.toast.removeEventListener('completed', record);
	$.destroy();
}
$.toast.addEventListener('click', record);
$.toast.addEventListener('completed', record);
$.window.open();

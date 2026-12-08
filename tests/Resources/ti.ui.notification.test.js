/* Titanium SDK — Apache-2.0 */
/* eslint-env mocha */
/* eslint no-unused-expressions: off */
'use strict';
const should = require('should');
const ios = Ti.Platform.osname === 'iphone' || Ti.Platform.osname === 'ipad';

describe('Titanium.UI.Notification', function () {
	this.timeout(10000);
	let window;
	let notification;

	afterEach(async function () {
		if (ios && notification) notification.hide();
		if (window) await window.close();
		window = null;
		notification = null;
	});

	it('exposes the factory, API name, message and duration constants', function () {
		notification = Ti.UI.createNotification({ message: 'Hello world' });
		should(notification.apiName).equal('Ti.UI.Notification');
		should(notification.message).equal('Hello world');
		should(notification.show).be.a.Function();
		should(Ti.UI.NOTIFICATION_DURATION_SHORT).equal(0);
		should(Ti.UI.NOTIFICATION_DURATION_LONG).equal(1);
	});

	it('shows without throwing in an open window', async function () {
		if (!window) { window = Ti.UI.createWindow(); await window.open(); }
		notification = Ti.UI.createNotification({ message: 'Hello world', duration: Ti.UI.NOTIFICATION_DURATION_SHORT });
		notification.show();
	});

	if (ios) {
		function complete(proxy) {
			return new Promise(resolve => {
				function listener(event) {
					proxy.removeEventListener('completed', listener);
					resolve(event);
				}
				proxy.addEventListener('completed', listener);
			});
		}

		beforeEach(async function () {
			window = Ti.UI.createWindow();
			await window.open();
		});

		it('defaults to SHORT and treats zero as a duration category', async function () {
			notification = Ti.UI.createNotification({ window, message: 'Short duration' });
			should(notification.duration).equal(Ti.UI.NOTIFICATION_DURATION_SHORT);
			const done = complete(notification);
			const start = Date.now();
			notification.show();
			const event = await done;
			should(event.reason).equal('timeout');
			should(Date.now() - start).be.aboveOrEqual(1900);
			should(event.notification).equal(notification);
			should(event.source).equal(notification);
		});

		it('maps LONG to a longer automatic dismissal', async function () {
			notification = Ti.UI.createNotification({ window, message: 'Long duration', duration: Ti.UI.NOTIFICATION_DURATION_LONG });
			const done = complete(notification);
			const start = Date.now();
			notification.show();
			await done;
			should(Date.now() - start).be.aboveOrEqual(3400);
		});

		it('reuses a proxy, generates new ids, and ignores duplicate show/hide', async function () {
			notification = Ti.UI.createNotification({ window, message: 'First', timeout: 0 });
			const firstDone = complete(notification);
			notification.show();
			notification.show();
			notification.message = 'Updated while visible';
			notification.hide();
			notification.hide();
			const first = await firstDone;
			should(first.reason).equal('programmatic');
			const secondDone = complete(notification);
			notification.message = 'Second';
			notification.timeout = 50;
			notification.show();
			const second = await secondDone;
			should(second.reason).equal('timeout');
			should(second.id).not.equal(first.id);
		});

		it('emits one completion after interrupted entrance and timer deadline', async function () {
			notification = Ti.UI.createNotification({ window, message: 'Interrupted', timeout: 100, entranceDuration: 900 });
			let count = 0;
			function listener() { count++; }
			notification.addEventListener('completed', listener);
			const done = complete(notification);
			notification.show();
			notification.hide();
			should((await done).reason).equal('programmatic');
			await new Promise(resolve => setTimeout(resolve, 250));
			should(count).equal(1);
			notification.removeEventListener('completed', listener);
		});

		it('completes top and bottom stacks when their host closes', async function () {
			const top = Ti.UI.createNotification({ window, message: 'Top', position: 'top', timeout: 0 });
			notification = Ti.UI.createNotification({ window, message: 'Bottom', timeout: 0 });
			const completions = Promise.all([complete(top), complete(notification)]);
			top.show();
			notification.show();
			await window.close();
			window = null;
			for (const event of await completions) should(event.reason).equal('windowClosed');
		});

		it('changes position and geometry live without completing or restarting', async function () {
			notification = Ti.UI.createNotification({ window, message: 'Relocate', timeout: 0 });
			let count = 0;
			function listener() { count++; }
			notification.addEventListener('completed', listener);
			notification.show();
			notification.position = 'top';
			notification.xOffset = 12;
			notification.yOffset = 8;
			notification.bottomOffset = 12;
			notification.keyboardOffset = 24;
			should(notification.bottomOffset).equal(12);
			should(notification.keyboardOffset).equal(24);
			notification.glassTintOpacity = 0.25;
			await new Promise(resolve => setTimeout(resolve, 200));
			should(count).equal(0);
			const done = complete(notification);
			notification.hide();
			should((await done).reason).equal('programmatic');
			notification.removeEventListener('completed', listener);
		});

		it('can show again directly from a completed listener', async function () {
			notification = Ti.UI.createNotification({ window, message: 'Reentrant', timeout: 50 });
			const ids = [];
			await new Promise(resolve => {
				function listener(event) {
					ids.push(event.id);
					if (ids.length === 1) notification.show();
					else { notification.removeEventListener('completed', listener); resolve(); }
				}
				notification.addEventListener('completed', listener);
				notification.show();
			});
			should(ids[0]).not.equal(ids[1]);
		});

		it('cleans up the automatic host when a modal closes', async function () {
			const modal = Ti.UI.createWindow();
			await modal.open({ modal: true, animated: false });
			notification = Ti.UI.createNotification({ message: 'Modal owner', timeout: 0 });
			const done = complete(notification);
			notification.show();
			await modal.close({ animated: false });
			should((await done).reason).equal('windowClosed');
		});

		it('cleans up the automatic host when a navigation detail closes', async function () {
			const navigation = Ti.UI.createNavigationWindow({ window: Ti.UI.createWindow() });
			await navigation.open({ animated: false });
			try {
				const detail = Ti.UI.createWindow();
				await navigation.openWindow(detail, { animated: false });
				notification = Ti.UI.createNotification({ message: 'Detail owner', timeout: 0 });
				const done = complete(notification);
				notification.show();
				await navigation.closeWindow(detail, { animated: false });
				should((await done).reason).equal('windowClosed');
			} finally { await navigation.close({ animated: false }); }
		});

		it('retains independent symbol weights and reuses the proxy with new weights', async function () {
			notification = Ti.UI.createNotification({ window, message: 'Weights', timeout: 50,
				symbolWeight: 'ultraLight', actionSymbolWeight: 'black', entranceDuration: 0 });
			should(notification.symbolWeight).equal('ultraLight');
			should(notification.actionSymbolWeight).equal('black');
			let done = complete(notification);
			notification.show();
			const first = await done;
			notification.symbolWeight = 'BOLD';
			notification.actionSymbolWeight = 'invalid.weight';
			done = complete(notification);
			notification.show();
			const second = await done;
			should(second.id).not.equal(first.id);
			should(second.reason).equal('timeout');
		});

		it('captures iOS action styling and supports no entrance animation', async function () {
			notification = Ti.UI.createNotification({ window, message: 'Custom', timeout: 50,
				actionSymbol: 'not.a.real.symbol', actionBackgroundColor: '#007AFF',
				actionSymbolColor: '#FFD60A', entranceDuration: 0 });
			const done = complete(notification);
			notification.show();
			should((await done).reason).equal('timeout');
		});
	}
});

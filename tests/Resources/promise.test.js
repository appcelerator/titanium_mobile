/*
 * Titanium SDK
 * Copyright TiDev, Inc. 04/07/2022-Present. All Rights Reserved.
 * Licensed under the terms of the Apache Public License
 * Please see the LICENSE included with this distribution for details.
 */
/* eslint-env node, titanium, mocha */
/* eslint no-unused-expressions: "off" */
'use strict';
const should = require('./utilities/assertions');

describe('Promise', () => {
	describe('unhandled rejections', () => {
		// V8 notifies the runtime as soon as a promise is rejected, before a .catch()
		// attached in the same turn is seen. Reporting is deferred until the microtask
		// queue drains, so rejections that end up handled must never be reported.
		it.android('does not report rejections that are handled in the same turn', finish => {
			const reports = [];
			const onUncaughtException = e => {
				// Only track the rejections created by this test, not stray errors
				// reported by other tests running in the same app instance.
				if (e.title === 'Rejected Promise' && typeof e.message === 'string' && e.message.includes('handled')) {
					reports.push(e);
				}
			};

			Ti.App.addEventListener('uncaughtException', onUncaughtException);

			Promise.reject(new Error('handled synchronously')).catch(() => {});
			const handledInSameTurn = Promise.reject(new Error('handled in the same turn'));
			handledInSameTurn.catch(() => {});
			const handledInMicrotask = Promise.reject(new Error('handled in a microtask'));
			Promise.resolve().then(() => handledInMicrotask.catch(() => {}));

			setTimeout(() => {
				Ti.App.removeEventListener('uncaughtException', onUncaughtException);
				try {
					should(reports.length).be.eql(0);
					finish();
				} catch (err) {
					finish(err);
				}
			}, 250);
		});

		it.android('reports an unhandled rejection', finish => {
			let report = null;
			const onUncaughtException = e => {
				if (e.title === 'Rejected Promise') {
					report = e;
				}
			};

			Ti.App.addEventListener('uncaughtException', onUncaughtException);
			Promise.reject(new Error('unhandled-rejection-test'));

			setTimeout(() => {
				Ti.App.removeEventListener('uncaughtException', onUncaughtException);
				try {
					should(report).be.ok();
					report.message.should.containEql('unhandled-rejection-test');
					finish();
				} catch (err) {
					finish(err);
				}
			}, 250);
		});

		it.android('reports non-Error rejection reasons', finish => {
			const reports = [];
			const onUncaughtException = e => {
				if (e.title === 'Rejected Promise') {
					reports.push(e);
				}
			};

			Ti.App.addEventListener('uncaughtException', onUncaughtException);
			Promise.reject('text-reason');
			Promise.reject();

			setTimeout(() => {
				Ti.App.removeEventListener('uncaughtException', onUncaughtException);
				try {
					should(reports.length).be.eql(2);
					should(reports.some(r => typeof r.message === 'string' && r.message.includes('text-reason'))).be.true();
					should(reports.some(r => r.message === 'Unhandled promise rejection')).be.true();
					finish();
				} catch (err) {
					finish(err);
				}
			}, 250);
		});

		// A listener that rejects must not feed itself into the reporter again.
		it.android('does not recurse when an uncaughtException listener rejects', finish => {
			const reports = [];
			let listenerRejected = false;
			const onUncaughtException = e => {
				if (e.title !== 'Rejected Promise') {
					return;
				}

				reports.push(e);
				if (!listenerRejected) {
					listenerRejected = true;
					Promise.reject(new Error('rejection-from-uncaughtException-listener'));
				}
			};

			Ti.App.addEventListener('uncaughtException', onUncaughtException);
			Promise.reject(new Error('first-rejection'));

			setTimeout(() => {
				Ti.App.removeEventListener('uncaughtException', onUncaughtException);
				try {
					should(reports.length).be.eql(1);
					finish();
				} catch (err) {
					finish(err);
				}
			}, 500);
		});

		// Several reports are queued at the same time here. The guard must stay active
		// until the last queued event was delivered.
		it.android('does not recurse when a listener rejects for several rejections', finish => {
			const reports = [];
			const onUncaughtException = e => {
				if (e.title !== 'Rejected Promise') {
					return;
				}

				reports.push(e);
				if (reports.length < 10) {
					Promise.reject(new Error('rejection-from-uncaughtException-listener'));
				}
			};

			Ti.App.addEventListener('uncaughtException', onUncaughtException);
			Promise.reject(new Error('first-rejection'));
			Promise.reject(new Error('second-rejection'));

			setTimeout(() => {
				Ti.App.removeEventListener('uncaughtException', onUncaughtException);
				try {
					should(reports.length).be.eql(2);
					finish();
				} catch (err) {
					finish(err);
				}
			}, 500);
		});
	});
});

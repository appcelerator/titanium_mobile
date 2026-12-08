/*
 * Titanium SDK
 * Copyright TiDev, Inc. 04/07/2022-Present. All Rights Reserved.
 * Licensed under the terms of the Apache Public License
 * Please see the LICENSE included with this distribution for details.
 */
/* eslint-env mocha */
/* eslint no-unused-expressions: "off" */
'use strict';
const should = require('./utilities/assertions');
const utilities = require('./utilities/utilities');

describe('Titanium.UI.Label', function () {
	let win;
	afterEach(done => { // fires after every test in sub-suites too...
		if (win && !win.closed) {
			win.addEventListener('close', function listener () {
				win.removeEventListener('close', listener);
				win = null;
				done();
			});
			win.close();
		} else {
			win = null;
			done();
		}
	});

	it('.apiName', () => {
		const label = Ti.UI.createLabel({
			text: 'this is some text'
		});
		should(label).have.readOnlyProperty('apiName').which.is.a.String();
		should(label.apiName).be.eql('Ti.UI.Label');
	});

	it.ios('renders nine system font weights and treats normal as regular', function (finish) {
		const weights = [ 'ultralight', 'thin', 'light', 'regular', 'medium', 'semibold', 'bold', 'heavy', 'black', 'normal' ];
		const labels = weights.map(fontWeight => Ti.UI.createLabel({
			text: 'Hamburgefonts',
			font: { fontSize: 24, fontWeight },
			width: 220,
			height: 36,
			color: 'black',
			backgroundColor: 'white'
		}));
		win = Ti.UI.createWindow({ layout: 'vertical', extendSafeArea: false });
		win.add(labels);
		win.addEventListener('postlayout', function listener () {
			win.removeEventListener('postlayout', listener);
			try {
				const images = labels.map(label => Ti.Utils.base64encode(label.toImage()).text);
				should(new Set(images.slice(0, -1)).size).eql(9);
				should(images[9]).eql(images[3]);
			} catch (error) {
				return finish(error);
			}
			finish();
		});
		win.open();
	});

	describe('.maxLines', () => {
		it('is a Number', () => {
			const label = Ti.UI.createLabel({
				text: 'This is a label with propably more than three lines of text. The quick brown fox jumps over the lazy dog. The quick brown fox jumps over the lazy dog.',
				maxLines: 2
			});
			should(label.maxLines).be.a.Number();
			should(label.maxLines).eql(2);
			label.maxLines = 1;
			should(label.maxLines).eql(1);
		});

		it('has no accessors', () => {
			const label = Ti.UI.createLabel({
				text: 'This is a label with propably more than three lines of text. The quick brown fox jumps over the lazy dog. The quick brown fox jumps over the lazy dog.',
				maxLines: 2
			});
			should(label).not.have.accessors('maxLines');
		});

		// Tests if "maxLines" correctly truncates strings with '\n' characters.
		it('truncates strings with newline characters', function (finish) {
			this.slow(1000);
			this.timeout(5000);

			win = Ti.UI.createWindow({
				layout: 'vertical',
			});
			const label1 = Ti.UI.createLabel({
				// This label is 1 line tall.
				text: 'Line 1',
			});
			win.add(label1);
			const label2 = Ti.UI.createLabel({
				// The label should be 1 line tall since 'maxLines' is set to 1.
				text: 'Line 1\nLine2',
				maxLines: 1,
			});
			win.add(label2);
			win.addEventListener('postlayout', function listener() {
				win.removeEventListener('postlayout', listener);

				try {
					// Both labels are expected to be 1 line tall.
					should(label1.size.height).be.approximately(label2.size.height, 1);
				} catch (err) {
					return finish(err);
				}
				finish();
			});
			win.open();
		});
	});

	describe('.text', () => {
		it('is a String', () => {
			const label = Ti.UI.createLabel({
				text: 'this is some text'
			});
			should(label.text).be.a.String();
			should(label.text).eql('this is some text');
			label.text = 'other text';
			should(label.text).eql('other text');
		});

		it('has no accessors', () => {
			const label = Ti.UI.createLabel({
				text: 'this is some text'
			});
			should(label).not.have.accessors('text');
		});
	});

	describe('.textid', () => {
		it('is a String', () => {
			const label = Ti.UI.createLabel({
				textid: 'this_is_my_key'
			});
			should(label.textid).be.a.String();
			should(label.textid).eql('this_is_my_key');
			should(label.text).eql('this is my value');
			label.textid = 'other text';
			should(label.textid).eql('other text');
			should(label.text).eql('this is my value'); // Windows issue
		});

		it('has no accessors', () => {
			const label = Ti.UI.createLabel({
				textid: 'this_is_my_key'
			});
			should(label).not.have.accessors('textid');
		});
	});

	describe('.textAlign', () => {
		it('is a String/Number', () => {
			const label = Ti.UI.createLabel({
				text: 'this is some text',
				textAlign: Ti.UI.TEXT_ALIGNMENT_CENTER
			});
			if (utilities.isAndroid()) {
				should(label.textAlign).be.a.String();
			} else {
				should(label.textAlign).be.a.Number();
			}
			should(label.textAlign).eql(Ti.UI.TEXT_ALIGNMENT_CENTER);
			label.textAlign = Ti.UI.TEXT_ALIGNMENT_RIGHT;
			should(label.textAlign).eql(Ti.UI.TEXT_ALIGNMENT_RIGHT);

			// TIMOB-3408
			label.textAlign = Ti.UI.TEXT_ALIGNMENT_JUSTIFY;
			should(label.textAlign).eql(Ti.UI.TEXT_ALIGNMENT_JUSTIFY);
		});

		it('has no accessors', () => {
			const label = Ti.UI.createLabel({
				text: 'this is some text',
				textAlign: Ti.UI.TEXT_ALIGNMENT_CENTER
			});
			should(label).not.have.accessors('textAlign');
		});
	});

	describe('.verticalAlign', () => {
		it('is a String/Number', () => {
			const label = Ti.UI.createLabel({
				text: 'this is some text',
				verticalAlign: Ti.UI.TEXT_VERTICAL_ALIGNMENT_BOTTOM
			});
			// The internal structure is managed differently (string vs NSInteger enum)
			if (utilities.isAndroid()) {
				should(label.verticalAlign).be.a.String();
			} else {
				should(label.verticalAlign).be.a.Number();
			}
			should(label.verticalAlign).eql(Ti.UI.TEXT_VERTICAL_ALIGNMENT_BOTTOM);
			label.verticalAlign = Ti.UI.TEXT_VERTICAL_ALIGNMENT_TOP;
			should(label.verticalAlign).eql(Ti.UI.TEXT_VERTICAL_ALIGNMENT_TOP);
		});

		it('has no accessors', () => {
			const label = Ti.UI.createLabel({
				text: 'this is some text',
				verticalAlign: Ti.UI.TEXT_VERTICAL_ALIGNMENT_BOTTOM
			});
			should(label).not.have.accessors('verticalAlign');
		});
	});

	describe('.ellipsize', () => {
		// set ellipsize in the label
		// Default: Ti.UI.TEXT_ELLIPSIZE_TRUNCATE_END
		it('is a Number', () => {
			const label = Ti.UI.createLabel({
				text: 'this is some text'
			});
			should(label.ellipsize).be.a.Number(); // Windows gives false!
			should(label.ellipsize).eql(Ti.UI.TEXT_ELLIPSIZE_TRUNCATE_END);
			label.ellipsize = Ti.UI.TEXT_ELLIPSIZE_TRUNCATE_MIDDLE;
			should(label.ellipsize).eql(Ti.UI.TEXT_ELLIPSIZE_TRUNCATE_MIDDLE);
		});

		it('has no accessors', () => {
			const label = Ti.UI.createLabel({
				text: 'this is some text'
			});
			should(label).not.have.accessors('ellipsize');
		});
	});

	// FIXME Can't rely on Ti.UI.Window.postlayout event firing because neither platform fires it for that type (only maybe bubbles up from label)
	// Can we place the label inside a view?
	it.androidAndIosBroken('width', function (finish) {
		this.slow(1000);
		this.timeout(10000);

		win = Ti.UI.createWindow({ backgroundColor: '#ddd' });

		const label = Ti.UI.createLabel({
			text: 'Lorem ipsum dolor sit amet, consectetur adipiscing elit. Donec nec ullamcorper massa, eget tempor sapien. Phasellus nisi metus, tempus a magna nec, ultricies rutrum lacus. Aliquam sit amet augue suscipit, dignissim tellus eu, consectetur elit. Praesent ligula velit, blandit vel urna sit amet, suscipit euismod nunc.',
			width: Ti.UI.SIZE
		});
		win.add(label);
		win.addEventListener('postlayout', function listener () {
			win.removeEventListener('postlayout', listener);

			try {
				should(label.size.width).not.be.greaterThan(win.size.width);
			} catch (err) {
				return finish(err);
			}
			finish();
		});
		win.open();
	});

	// FIXME Can't rely on Ti.UI.Window.postlayout event firing because neither platform fires it for that type (only maybe bubbles up from label)
	// Can we listen to it on bgView?
	it.androidAndIosBroken('height', function (finish) {
		this.slow(1000);
		this.timeout(10000);

		win = Ti.UI.createWindow({ backgroundColor: '#eee' });

		const label = Ti.UI.createLabel({
			text: 'Lorem ipsum dolor sit amet, consectetur adipiscing elit. Donec nec ullamcorper massa, eget tempor sapien. Phasellus nisi metus, tempus a magna nec, ultricies rutrum lacus. Aliquam sit amet augue suscipit, dignissim tellus eu, consectetur elit. Praesent ligula velit, blandit vel urna sit amet, suscipit euismod nunc.',
			width: Ti.UI.SIZE,
			height: Ti.UI.SIZE,
			color: 'black'
		});
		const bgView = Ti.UI.createView({
			width: 200, height: 100,
			backgroundColor: 'red'
		});
		bgView.add(label);
		win.add(bgView);

		win.addEventListener('postlayout', function listener () {
			win.removeEventListener('postlayout', listener);

			try {
				should(bgView.size.height).be.eql(100);

				// Uncomment below because it should be ok for label to have height greater than parent view
				// parent view should be able to handle which areas should be shown in that case.
				// should(label.size.height).not.be.greaterThan(100);
			} catch (err) {
				return finish(err);
			}
			finish();
		});
		win.open();
	});

	// Intermittent timeout on Android. FIXME Shoudl be using postlayout event, not open
	it.androidBroken('border (without width/height)', function (finish) {
		win = Ti.UI.createWindow();
		const label = Ti.UI.createLabel({
			borderWidth: 5,
			borderColor: 'yellow',
			borderRadius: 5,
			text: 'this is some text'
		});
		win.addEventListener('open', function () {
			setTimeout(function () {
				try {
					should(label.size.width).be.greaterThan(0);
					should(label.size.height).be.greaterThan(0);
				} catch (err) {
					return finish(err);
				}
				finish();
			}, 200);
		});
		win.add(label);
		win.open();
	});

	it.ios('does not deadlock when a window opens while setting HTML', function (finish) {
		this.timeout(5000);

		win = Ti.UI.createWindow();
		const label = Ti.UI.createLabel({
			text: 'This is a Label'
		});
		const button = Ti.UI.createButton();
		const nextWindow = Ti.UI.createWindow();

		button.addEventListener('click', function () {
			nextWindow.open();
			label.html = '<b>Dummy HTML</b><br/>The label was updated.';
		});
		nextWindow.addEventListener('open', function () {
			nextWindow.close();
		});
		nextWindow.addEventListener('close', function () {
			finish();
		});
		win.addEventListener('open', function listener() {
			win.removeEventListener('open', listener);
			setTimeout(() => button.fireEvent('click'), 100);
		});
		win.add([ label, button ]);
		win.open();
	});

	describe('.padding', () => {
		it('is an Object', () => {
			const label = Ti.UI.createLabel({
				text: 'this is some text',
				padding: { left: 10, right: 20 }
			});
			should(label.padding).be.an.Object();
			should(label.padding.left).eql(10);
			should(label.padding.right).eql(20);
			label.padding = { left: 5, right: 5, top: 2, bottom: 2 };
			should(label.padding.top).eql(2);
			should(label.padding.bottom).eql(2);
		});

		it('has no accessors', () => {
			const label = Ti.UI.createLabel({
				text: 'this is some text',
				padding: { left: 10, right: 10 }
			});
			should(label).not.have.accessors('padding');
		});

		it('grows an auto-sized label', function (finish) {
			this.slow(1000);
			this.timeout(5000);

			win = Ti.UI.createWindow({
				layout: 'vertical',
			});
			const plainLabel = Ti.UI.createLabel({
				text: 'Padded label',
			});
			win.add(plainLabel);
			const paddedLabel = Ti.UI.createLabel({
				text: 'Padded label',
				padding: { left: 20, right: 30, top: 5, bottom: 15 }
			});
			win.add(paddedLabel);
			win.addEventListener('postlayout', function listener() {
				win.removeEventListener('postlayout', listener);

				try {
					should(paddedLabel.size.width).be.approximately(plainLabel.size.width + 50, 2);
					should(paddedLabel.size.height).be.approximately(plainLabel.size.height + 20, 2);
				} catch (err) {
					return finish(err);
				}
				finish();
			});
			win.open();
		});
	});

	describe.ios('.minimumFontSize', () => {
		it('is a Number', () => {
			const label = Ti.UI.createLabel({
				text: 'this is some text',
				textAlign: 'left',
				font: {
					fontSize: 36
				},
				color: 'black',
				wordWrap: false,
				ellipsize: false,
				minimumFontSize: 28,
				height: 50
			});
			should(label.minimumFontSize).be.a.Number();
			should(label.minimumFontSize).eql(28);
			label.minimumFontSize = 22;
			should(label.minimumFontSize).eql(22);
		});

		it('has no accessors', () => {
			const label = Ti.UI.createLabel({
				text: 'this is some text',
				textAlign: 'left',
				font: {
					fontSize: 36
				},
				color: 'black',
				wordWrap: false,
				ellipsize: false,
				minimumFontSize: 28,
				height: 50
			});
			should(label).not.have.accessors('minimumFontSize');
		});
	});

	it('animate font color', function (finish) {
		this.slow(2000);
		this.timeout(5000);
		win = Ti.UI.createWindow();

		const label = Ti.UI.createLabel({
			text: 'this is some text',
			color: '#f00',
		});
		const animation = Ti.UI.createAnimation({
			color: '#fff',
			duration: 1000
		});
		animation.addEventListener('complete', function () {
			// FIXME: iOS fires right away because text color doesn't transition over time, it just changes immediately.
			// See https://stackoverflow.com/questions/2426614/how-to-animate-the-textcolor-property-of-an-uilabel
			try {
				should(label.color).be.eql('#fff');
			} catch (err) {
				return finish(err);
			}
			finish();
		});
		win.addEventListener('open', function () {
			setTimeout(() => label.animate(animation), 200);
		});
		win.add(label);
		win.open();
	});
});

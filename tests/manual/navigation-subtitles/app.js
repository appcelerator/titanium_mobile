/*
 * Titanium SDK
 * Copyright TiDev, Inc. 04/07/2022-Present. All Rights Reserved.
 * Licensed under the terms of the Apache Public License
 * Please see the LICENSE included with this distribution for details.
 */
'use strict';

if (Ti.Platform.osname !== 'iphone' && Ti.Platform.osname !== 'ipad') {
	throw new Error('This demo requires iOS 26 or later.');
}

let unread = 1;
const win = Ti.UI.createWindow({
	title: 'All Inboxes',
	subtitle: 'All Mail · 1 Unread',
	largeSubtitle: '1 Unread',
	largeTitleEnabled: true,
	largeTitleDisplayMode: Ti.UI.iOS.LARGE_TITLE_DISPLAY_MODE_ALWAYS,
	extendEdges: [Ti.UI.EXTEND_EDGE_ALL],
	autoAdjustScrollViewInsets: true,
	backgroundColor: 'systemBackgroundColor'
});
const updateButton = Ti.UI.createButton({ title: 'Update' });
win.rightNavButton = updateButton;
const nav = Ti.UI.createNavigationWindow({ window: win });
const rows = [
	{ title: 'Use separate expanded / collapsed subtitles' },
	{ title: 'Use subtitle for both sizes (largeSubtitle = null)' },
	{ title: 'Hide expanded subtitle (largeSubtitle = "")' },
	{ title: 'Clear both subtitles' },
	{ title: 'Open message without a subtitle', hasChild: true }
];
for (let i = 1; i <= 60; i++) {
	rows.push({ title: 'Message ' + i, hasChild: true });
}
const table = Ti.UI.createTableView({ data: rows });
win.add(table);

function restoreSubtitles() {
	win.subtitle = 'All Mail · ' + unread + ' Unread';
	win.largeSubtitle = unread + ' Unread';
}

function updateSubtitles() {
	unread++;
	restoreSubtitles();
}

function openMessage() {
	const detail = Ti.UI.createWindow({
		title: 'Message',
		largeTitleEnabled: true,
		largeTitleDisplayMode: Ti.UI.iOS.LARGE_TITLE_DISPLAY_MODE_NEVER,
		backgroundColor: 'systemBackgroundColor'
	});
	const button = Ti.UI.createButton({ title: 'Update inbox subtitles, then go back' });
	button.addEventListener('click', updateSubtitles);
	detail.add(button);
	detail.addEventListener('close', function cleanup() {
		detail.removeEventListener('close', cleanup);
		button.removeEventListener('click', updateSubtitles);
	});
	nav.openWindow(detail);
}

/** @param {Object} event TableView click event. */
function selectRow(event) {
	switch (event.index) {
		case 0:
			restoreSubtitles();
			break;
		case 1:
			win.subtitle = 'Shared subtitle · ' + unread + ' Unread';
			win.largeSubtitle = null;
			break;
		case 2:
			win.subtitle = 'Collapsed subtitle only';
			win.largeSubtitle = '';
			break;
		case 3:
			win.subtitle = null;
			win.largeSubtitle = null;
			break;
		default:
			openMessage();
	}
}

updateButton.addEventListener('click', updateSubtitles);
table.addEventListener('click', selectRow);
nav.addEventListener('close', function cleanup() {
	nav.removeEventListener('close', cleanup);
	updateButton.removeEventListener('click', updateSubtitles);
	table.removeEventListener('click', selectRow);
});
nav.open();

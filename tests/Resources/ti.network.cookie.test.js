/*
 * Titanium SDK
 * Copyright TiDev, Inc. 04/07/2022-Present. All Rights Reserved.
 * Licensed under the terms of the Apache Public License
 * Please see the LICENSE included with this distribution for details.
 */
/* eslint-env mocha */
/* eslint no-unused-expressions: "off" */
'use strict';
var should = require('./utilities/assertions');

describe('Titanium.Network.Cookie', function () {
	it('apiName', function () {
		var client = Ti.Network.createHTTPClient();
		should(client).have.a.readOnlyProperty('apiName').which.is.a.String();
		should(client.apiName).be.eql('Ti.Network.HTTPClient');
	});

	it('#isValid()', function () {
		var cookie1 = Ti.Network.createCookie({
			domain: 'example.com',
			name: 'test_cookie',
			value: '12',
			path: '/'
		});

		var cookie2 = Ti.Network.createCookie({
			name: 'test_cookie',
			value: '12',
			path: '/'
		});

		should(cookie1.isValid()).be.true();
		should(cookie2.isValid()).be.false();
	});
});

describe('Titanium.Network cookie storage', function () {
	var domainA = 'titanium.test';
	var domainB = 'example.org';
	var path = '/';

	function getCookies(domain) {
		return Ti.Network.getHTTPCookiesForDomain(domain) || [];
	}

	function addCookie(name, value, domain, cookiePath) {
		Ti.Network.addHTTPCookie(Ti.Network.createCookie({
			domain: domain || domainA,
			path: cookiePath || path,
			name: name,
			value: value,
			expiryDate: new Date(Date.now() + 86400000)
		}));
	}

	before(function () {
		Ti.Network.removeAllHTTPCookies();
	});

	after(function () {
		Ti.Network.removeAllHTTPCookies();
	});

	it('addHTTPCookie() stores the cookie', function () {
		addCookie('test_cookie', '1');

		var cookies = getCookies(domainA);
		should(cookies.length).be.eql(1);
		should(cookies[0].name).be.eql('test_cookie');
		should(cookies[0].value).be.eql('1');
	});

	it('addHTTPCookie() replaces a cookie with the same name, domain and path', function () {
		addCookie('test_cookie', '2');

		var cookies = getCookies(domainA).filter(function (cookie) {
			return cookie.name === 'test_cookie';
		});
		should(cookies.length).be.eql(1);
		should(cookies[0].value).be.eql('2');
	});

	it('removeHTTPCookie() removes the cookie', function () {
		Ti.Network.removeHTTPCookie(domainA, path, 'test_cookie');

		should(getCookies(domainA)).be.empty();
	});

	it('removeHTTPCookiesForDomain() removes only the cookies of that domain', function () {
		addCookie('cookie_a', '1');
		addCookie('cookie_b', '2', domainB);

		Ti.Network.removeHTTPCookiesForDomain(domainA);

		should(getCookies(domainA)).be.empty();
		should(getCookies(domainB).length).be.eql(1);
	});

	it('removeAllHTTPCookies() removes all cookies', function () {
		addCookie('cookie_a', '1');
		addCookie('cookie_b', '2', domainB);

		Ti.Network.removeAllHTTPCookies();

		should(getCookies(domainA)).be.empty();
		should(getCookies(domainB)).be.empty();
	});

	it('returns cookies that are not stored at the root path', function () {
		addCookie('path_cookie', '1', domainA, '/sub');

		var cookies = getCookies(domainA).filter(function (cookie) {
			return cookie.name === 'path_cookie';
		});
		should(cookies.length).be.eql(1);
		should((Ti.Network.getHTTPCookies(domainA, '/sub', 'path_cookie') || []).length).be.eql(1);

		Ti.Network.removeHTTPCookie(domainA, '/sub', 'path_cookie');

		should(getCookies(domainA).filter(function (cookie) {
			return cookie.name === 'path_cookie';
		}).length).be.eql(0);
	});

	it('removeHTTPCookie() does not remove cookies of a parent domain', function () {
		addCookie('session', 'parent', domainA);
		addCookie('session', 'child', 'shop.' + domainA);

		Ti.Network.removeHTTPCookie('shop.' + domainA, path, 'session');

		var remainingDomains = getCookies('shop.' + domainA).map(function (cookie) {
			return cookie.domain;
		});
		should(remainingDomains.indexOf('shop.' + domainA)).be.eql(-1);
		should(getCookies(domainA).map(function (cookie) {
			return cookie.domain;
		}).indexOf(domainA)).be.above(-1);
	});

});


describe('Titanium.Network cookie storage with a WebView', function () {
	var utilities = require('./utilities/utilities');

	// Android's web view uses the system cookie manager, which is not shared
	// with the Titanium.Network cookie storage.
	var itIf = (utilities.isIOS() || utilities.isMacOS()) ? it : it.skip;

	function findWebViewCookie() {
		var cookies = Ti.Network.getHTTPCookiesForDomain('httpbin.org') || [];
		for (var i = 0; i < cookies.length; i++) {
			if (cookies[i].name === 'titanium_webview_cookie') {
				return cookies[i];
			}
		}
		return null;
	}

	after(function () {
		Ti.Network.removeAllHTTPCookies();
	});

	itIf('cookies set by a page are visible and can be removed', function (finish) {
		this.timeout(60000);

		Ti.Network.removeAllHTTPCookies();

		var window = Ti.UI.createWindow();
		var webView = Ti.UI.createWebView({
			url: 'https://httpbin.org/cookies/set?titanium_webview_cookie=1'
		});

		webView.addEventListener('load', function () {
			window.close();

			try {
				should(findWebViewCookie()).not.be.null();

				Ti.Network.removeAllHTTPCookies();

				should(findWebViewCookie()).be.null();
			} catch (error) {
				return finish(error);
			}

			finish();
		});

		window.add(webView);
		window.open();
	});
});

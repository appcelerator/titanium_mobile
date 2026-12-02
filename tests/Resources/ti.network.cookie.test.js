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

	function addCookie(name, value, domain) {
		Ti.Network.addHTTPCookie(Ti.Network.createCookie({
			domain: domain || domainA,
			path: path,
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
});

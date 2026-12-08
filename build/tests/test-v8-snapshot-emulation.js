/*
 * Titanium SDK
 * Copyright TiDev, Inc. 04/07/2022-Present
 * Licensed under the terms of the Apache Public License
 * Please see the LICENSE included with this distribution for details.
 */

import { expect } from 'chai';
import crypto from 'node:crypto';
import zlib from 'node:zlib';
import {
	createCpioArchive,
	elfClassOf,
	guestScript,
	isEmulationSupported,
	mksnapshotArgs,
	SerialProtocol
} from '../lib/v8-snapshot-emulation.js';

describe('v8-snapshot-emulation', () => {
	describe('elfClassOf', () => {
		it('detects 32-bit and 64-bit ELF headers', () => {
			expect(elfClassOf(Buffer.from([ 0x7f, 0x45, 0x4c, 0x46, 1 ]))).to.equal(32);
			expect(elfClassOf(Buffer.from([ 0x7f, 0x45, 0x4c, 0x46, 2 ]))).to.equal(64);
		});

		it('rejects non-ELF files', () => {
			expect(() => elfClassOf(Buffer.from('#!/bin/sh\n'))).to.throw(/Not an ELF/);
			expect(() => elfClassOf(Buffer.from([ 0x7f, 0x45, 0x4c, 0x46, 9 ]))).to.throw(/Unknown ELF class/);
		});
	});

	describe('isEmulationSupported', () => {
		it('is true wherever Node.js has WebAssembly', () => {
			expect(isEmulationSupported()).to.equal(true);
		});
	});

	describe('mksnapshotArgs', () => {
		it('matches the flags V8 uses for the embedded blob and ends with the script', () => {
			const args = mksnapshotArgs('/out/embedded.S', '/out/blob.bin', '/ti/startup.js');
			expect(args).to.deep.equal([
				'--turbo_instruction_scheduling',
				'--embedded_src=/out/embedded.S',
				'--embedded_variant=Default',
				'--no-native-code-counters',
				'--startup_blob=/out/blob.bin',
				'/ti/startup.js'
			]);
		});
	});

	describe('createCpioArchive', () => {
		/**
		 * Minimal reader for the "newc" format, enough to verify what we wrote.
		 * @param {Buffer} archive the archive
		 * @returns {Array<{name: string, mode: number, data: Buffer}>} the entries, trailer included
		 */
		function readNewc(archive) {
			const entries = [];
			let offset = 0;
			const align = () => {
				offset = (offset + 3) & ~3;
			};
			while (offset < archive.length) {
				expect(archive.toString('ascii', offset, offset + 6)).to.equal('070701');
				const field = index => parseInt(archive.toString('ascii', offset + 6 + index * 8, offset + 14 + index * 8), 16);
				const mode = field(1);
				const fileSize = field(6);
				const nameSize = field(11);
				const name = archive.toString('utf8', offset + 110, offset + 110 + nameSize - 1);
				offset += 110 + nameSize;
				align();
				const data = archive.subarray(offset, offset + fileSize);
				offset += fileSize;
				align();
				entries.push({ name, mode, data });
			}
			expect(offset).to.equal(archive.length);
			return entries;
		}

		it('writes 4-byte aligned newc entries followed by a trailer', () => {
			const archive = createCpioArchive([
				{ name: 'ti', mode: 0o040755 },
				{ name: 'ti/run.sh', mode: 0o100755, data: Buffer.from('#!/bin/sh\necho hi\n') },
				{ name: 'ti/odd', mode: 0o100644, data: Buffer.from('abc') }
			]);
			expect(archive.length % 4).to.equal(0);
			const entries = readNewc(archive);
			expect(entries.map(entry => entry.name)).to.deep.equal([ 'ti', 'ti/run.sh', 'ti/odd', 'TRAILER!!!' ]);
			expect(entries[0].mode).to.equal(0o040755);
			expect(entries[0].data.length).to.equal(0);
			expect(entries[1].mode).to.equal(0o100755);
			expect(entries[1].data.toString()).to.equal('#!/bin/sh\necho hi\n');
			expect(entries[2].data.toString()).to.equal('abc');
			expect(entries[3].data.length).to.equal(0);
		});
	});

	describe('guestScript', () => {
		it('runs every mksnapshot through the loader of its ELF class and streams each output file between markers', () => {
			const script = guestScript([
				{ arch: 'arm', bits: 32, args: [ '--startup_blob=/out/arm/blob.bin', '/ti/startup.js' ] },
				{ arch: 'arm64', bits: 64, args: [ '--startup_blob=/out/arm64/blob.bin', '/ti/startup.js' ] }
			], [ 'embedded.S', 'blob.bin' ]);
			expect(script).to.match(/^#!\/bin\/sh\n/);
			expect(script).to.include('echo TI_BOOTED');
			expect(script).to.include('/ti/lib/i386/ld-linux.so.2 --library-path /ti/lib/i386 /ti/arm/mksnapshot \'--startup_blob=/out/arm/blob.bin\' \'/ti/startup.js\'');
			expect(script).to.include('/ti/lib/x86_64/ld-linux-x86-64.so.2 --library-path /ti/lib/x86_64 /ti/arm64/mksnapshot \'--startup_blob=/out/arm64/blob.bin\' \'/ti/startup.js\'');
			expect(script).to.include('echo "TI_RESULT arm rc=$RC"');
			expect(script).to.include('echo "TI_RESULT arm64 rc=$RC"');
			expect(script).to.include('echo "TI_FILE arm/embedded.S $(');
			expect(script).to.include('echo "TI_FILE arm/blob.bin $(');
			expect(script).to.include('echo "TI_FILE arm64/embedded.S $(');
			expect(script).to.include('| $B base64');
			expect(script).to.include('echo TI_EOF');
			// The 32-bit run must finish before the 64-bit one starts.
			expect(script.indexOf('TI_RESULT arm ')).to.be.below(script.indexOf('/ti/arm64/mksnapshot'));
			expect(script).to.include('echo TI_DONE');
			expect(script.trimEnd().split('\n').pop()).to.equal('$B poweroff -f');
		});
	});

	describe('SerialProtocol', () => {
		/**
		 * Encodes a file the way the guest script does.
		 * @param {string} name file name
		 * @param {Buffer} data contents
		 * @param {string} [md5] override the reported checksum
		 * @returns {string[]} serial lines
		 */
		function encode(name, data, md5) {
			const base64 = zlib.gzipSync(data).toString('base64');
			const lines = base64.match(/.{1,76}/g) || [];
			return [
				`TI_FILE ${name} ${md5 || crypto.createHash('md5').update(data).digest('hex')}`,
				...lines,
				'TI_EOF'
			];
		}

		function collect() {
			const events = { files: new Map(), lines: [], results: [], done: 0 };
			const protocol = new SerialProtocol({
				onFile: (name, data) => events.files.set(name, data),
				onResult: (arch, rc) => events.results.push([ arch, rc ]),
				onDone: () => events.done++,
				onLine: line => events.lines.push(line)
			});
			return { events, protocol };
		}

		it('decodes the gzip/base64 transfer and verifies the checksum', () => {
			const payload = crypto.randomBytes(5000);
			const { events, protocol } = collect();
			const lines = [
				'TI_BOOTED',
				'Loading script for embedding: /ti/startup.js',
				'TI_RESULT arm rc=0',
				...encode('arm/embedded.S', Buffer.from('.byte 0x00\n'.repeat(1000))),
				...encode('arm/blob.bin', payload),
				'TI_RESULT arm64 rc=0',
				...encode('arm64/blob.bin', Buffer.from('x')),
				'TI_DONE'
			];
			// Feed it byte by byte with CRLF line endings, as a tty would.
			for (const byte of Buffer.from(lines.join('\r\n') + '\r\n')) {
				protocol.feedByte(byte);
			}
			expect(events.results).to.deep.equal([ [ 'arm', 0 ], [ 'arm64', 0 ] ]);
			expect(events.done).to.equal(1);
			expect(events.lines).to.deep.equal([ 'TI_BOOTED', 'Loading script for embedding: /ti/startup.js' ]);
			expect(events.files.get('arm/embedded.S').toString()).to.equal('.byte 0x00\n'.repeat(1000));
			expect(Buffer.compare(events.files.get('arm/blob.bin'), payload)).to.equal(0);
			expect(events.files.get('arm64/blob.bin').toString()).to.equal('x');
		});

		it('reports a non-zero exit code', () => {
			const { events, protocol } = collect();
			protocol.feedLine('TI_RESULT x86 rc=139');
			expect(events.results).to.deep.equal([ [ 'x86', 139 ] ]);
		});

		it('throws when the transfer is corrupt', () => {
			const { events, protocol } = collect();
			const lines = encode('x86/blob.bin', Buffer.from('hello'), 'd41d8cd98f00b204e9800998ecf8427e');
			expect(() => lines.forEach(line => protocol.feedLine(line))).to.throw(/corrupt/);
			expect(events.files.size).to.equal(0);
		});
	});
});

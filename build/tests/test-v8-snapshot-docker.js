/*
 * Titanium SDK
 * Copyright TiDev, Inc. 04/07/2022-Present
 * Licensed under the terms of the Apache Public License
 * Please see the LICENSE included with this distribution for details.
 */

import { expect } from 'chai';
import {
	dockerCommand,
	dockerRunArgs,
	elfClassOf,
	interpretDockerVersion,
	mksnapshotArgs,
	platformFor
} from '../lib/v8-snapshot-docker.js';

describe('v8-snapshot-docker', () => {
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

	describe('platformFor', () => {
		it('maps the ELF class to the container platform', () => {
			expect(platformFor(32)).to.equal('linux/386');
			expect(platformFor(64)).to.equal('linux/amd64');
		});
	});

	describe('dockerCommand', () => {
		afterEach(() => {
			delete process.env.TI_DOCKER;
		});

		it('defaults to docker and honours TI_DOCKER', () => {
			expect(dockerCommand()).to.equal('docker');
			process.env.TI_DOCKER = 'podman';
			expect(dockerCommand()).to.equal('podman');
		});
	});

	describe('interpretDockerVersion', () => {
		it('accepts a running daemon with Linux containers', () => {
			expect(interpretDockerVersion(0, 'linux\n')).to.deep.equal({ available: true, reason: '' });
		});

		it('rejects Windows containers', () => {
			const verdict = interpretDockerVersion(0, 'windows\n');
			expect(verdict.available).to.equal(false);
			expect(verdict.reason).to.match(/Windows containers/i);
		});

		it('rejects a missing command or stopped daemon', () => {
			expect(interpretDockerVersion(null, '').available).to.equal(false);
			expect(interpretDockerVersion(1, '').available).to.equal(false);
			expect(interpretDockerVersion(1, '').reason).to.match(/not running|missing/);
		});
	});

	describe('mksnapshotArgs', () => {
		it('matches the flags V8 uses for the embedded blob and ends with the script', () => {
			expect(mksnapshotArgs('/work/arm64/embedded.S', '/work/arm64/blob.bin', '/work/startup.js')).to.deep.equal([
				'--turbo_instruction_scheduling',
				'--embedded_src=/work/arm64/embedded.S',
				'--embedded_variant=Default',
				'--no-native-code-counters',
				'--startup_blob=/work/arm64/blob.bin',
				'/work/startup.js'
			]);
		});
	});

	describe('dockerRunArgs', () => {
		it('mounts the V8 library read-only and the scratch directory writable, then runs mksnapshot', () => {
			const args = dockerRunArgs({
				image: 'debian:bookworm-slim@sha256:abc',
				platform: 'linux/386',
				v8LibDirectory: '/Users/me/titanium-sdk/dist/android/libv8/8.8.278.17/release/libs',
				workDirectory: '/Users/me/titanium-sdk/dist/tmp/snapshot',
				arch: 'x86'
			});
			expect(args).to.deep.equal([
				'run', '--rm',
				'--platform', 'linux/386',
				'--volume', '/Users/me/titanium-sdk/dist/android/libv8/8.8.278.17/release/libs:/libv8:ro',
				'--volume', '/Users/me/titanium-sdk/dist/tmp/snapshot:/work',
				'--workdir', '/work/x86',
				'debian:bookworm-slim@sha256:abc',
				'/libv8/x86/mksnapshot',
				'--turbo_instruction_scheduling',
				'--embedded_src=/work/x86/embedded.S',
				'--embedded_variant=Default',
				'--no-native-code-counters',
				'--startup_blob=/work/x86/blob.bin',
				'/work/startup.js'
			]);
		});
	});
});

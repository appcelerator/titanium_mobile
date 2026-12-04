/**
 * Titanium SDK
 * Copyright TiDev, Inc. 04/07/2022-Present
 * Licensed under the terms of the Apache Public License.
 * Please see the LICENSE included with this distribution for details.
 */

/**
 * Runs V8's Linux "mksnapshot" executables on a non-Linux host without installing anything on it.
 *
 * The V8 library archive ships one Linux "mksnapshot" per Android ABI. The ones targeting arm and x86 are
 * 32-bit (i386) Linux executables, the ones targeting arm64 and x86_64 are 64-bit (x86-64) Linux executables.
 * A startup snapshot can only be produced by the "mksnapshot" of the exact same V8 build, so on macOS we emulate:
 *
 * - i386 "mksnapshot" boots a tiny Alpine Linux inside the "v86" emulator (pure JS/wasm from npm) and streams
 *   the results back over the emulated serial port.
 * - x86-64 "mksnapshot" runs under "blink", a userspace x86-64 Linux emulator. Prebuilt binaries with a few x86
 *   floating point fidelity fixes are checked in under "support/android/blink".
 *
 * The kernel, BIOS images and glibc libraries come from the "v8SnapshotTools" bundle referenced by
 * "android/package.json". The generated "embedded.S" must be byte-identical to the one in the V8 library archive,
 * which the caller checks: it proves the emulation ran the compiler faithfully.
 */

import * as BuildUtils from './utils.js';
import child_process from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'fs-extra';
import os from 'node:os';
import path from 'node:path';
import zlib from 'node:zlib';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const ROOT_DIR = path.join(path.dirname(__filename), '..', '..');

/** Prebuilt "blink" binaries checked into the repository, one directory per host (see the README there). */
const BLINK_DIR = path.join(ROOT_DIR, 'support', 'android', 'blink');

/** Guest RAM for the v86 virtual machine. "mksnapshot" peaks well below this; the kernel and initramfs need ~100 MB. */
const V86_MEMORY_MB = 1024;

/** Give up on an emulated "mksnapshot" run after this long. Runs take 30-120 seconds on current Macs. */
const RUN_TIMEOUT_MS = 30 * 60 * 1000;

/** Serial protocol markers printed by the guest script. */
const MARKER = {
	booted: 'TI_BOOTED',
	result: 'TI_RESULT',
	file: 'TI_FILE',
	eof: 'TI_EOF',
	done: 'TI_DONE'
};

/**
 * @returns {string} "<platform>-<arch>" identifier for the current host, as used by the tools bundle's "blink" directory.
 */
export function hostId() {
	return `${process.platform}-${process.arch}`;
}

/**
 * @returns {string} path of the prebuilt "blink" binary for this host (which may not exist)
 */
export function blinkPath() {
	return path.join(BLINK_DIR, hostId(), 'blink');
}

/**
 * @returns {boolean} true if this host can run the Linux "mksnapshot" executables through emulation.
 */
export function isEmulationSupported() {
	return fs.existsSync(blinkPath());
}

/**
 * How many emulated "mksnapshot" runs to do at the same time. Each v86 guest reserves 1 GB of RAM and every
 * emulator keeps one core busy, so scale with the machine; too many at once make the host swap and everything
 * takes several times longer. Override with the TI_V8_SNAPSHOT_JOBS environment variable.
 * @returns {number} the job limit, at least 1
 */
export function concurrencyLimit() {
	const override = parseInt(process.env.TI_V8_SNAPSHOT_JOBS, 10);
	if (override >= 1) {
		return override;
	}
	const byMemory = Math.floor(os.totalmem() / (4 * 1024 * 1024 * 1024)); // one job per 4 GB
	const byCpu = Math.floor(os.cpus().length / 2);
	return Math.max(1, Math.min(byMemory, byCpu, 4));
}

/**
 * Runs an async function over items with at most "limit" of them in flight.
 * @param {Array} items the items
 * @param {number} limit maximum number of concurrent calls
 * @param {function(*):Promise} fn called with each item
 * @returns {Promise<Array>} results in item order
 */
export async function mapLimit(items, limit, fn) {
	const results = new Array(items.length);
	let next = 0;
	const worker = async () => {
		while (next < items.length) {
			const index = next++;
			results[index] = await fn(items[index]);
		}
	};
	await Promise.all(Array.from({ length: Math.min(limit, items.length) }, worker));
	return results;
}

/**
 * Reads the ELF class of an executable.
 * @param {string} filePath path to the ELF file
 * @returns {Promise<32|64>} 32 for ELFCLASS32 (i386 mksnapshot), 64 for ELFCLASS64 (x86-64 mksnapshot)
 */
export async function elfClass(filePath) {
	const fd = await fs.open(filePath, 'r');
	try {
		const header = Buffer.alloc(5);
		await fs.read(fd, header, 0, 5, 0);
		return elfClassOf(header);
	} finally {
		await fs.close(fd);
	}
}

/**
 * @param {Buffer} header first bytes of an ELF file (at least 5)
 * @returns {32|64} the ELF class
 */
export function elfClassOf(header) {
	if (header.length < 5 || header.readUInt32BE(0) !== 0x7f454c46) {
		throw new Error('Not an ELF executable');
	}
	switch (header[4]) {
		case 1: return 32;
		case 2: return 64;
		default: throw new Error(`Unknown ELF class ${header[4]}`);
	}
}

/**
 * Downloads and extracts the snapshot tools bundle, unless already done.
 * @param {object} toolsInfo the "v8SnapshotTools" object from "android/package.json"
 * @param {string} toolsInfo.version bundle version, used for the install directory
 * @param {string} toolsInfo.url download URL of the zip file
 * @param {string} toolsInfo.integrity ssri integrity hash of the zip file
 * @returns {Promise<string>} path to the extracted bundle
 */
export async function installSnapshotTools(toolsInfo) {
	// Developer override: point at an already extracted bundle.
	const overrideDir = process.env.TI_V8_SNAPSHOT_TOOLS_DIR;
	if (overrideDir) {
		if (!await fs.pathExists(path.join(overrideDir, 'NOTICE.md'))) {
			throw new Error(`TI_V8_SNAPSHOT_TOOLS_DIR does not point at an extracted snapshot tools bundle: ${overrideDir}`);
		}
		return overrideDir;
	}

	// Developer override: download/copy the bundle from somewhere else (a file:// URL works too).
	let url = toolsInfo.url;
	let integrity = toolsInfo.integrity;
	if (process.env.TI_V8_SNAPSHOT_TOOLS_URL) {
		url = process.env.TI_V8_SNAPSHOT_TOOLS_URL;
		integrity = process.env.TI_V8_SNAPSHOT_TOOLS_INTEGRITY || (await BuildUtils.generateSSRIHashFromURL(url)).toString();
	}

	const installDir = path.join(ROOT_DIR, 'dist', 'android', 'v8-snapshot-tools', toolsInfo.version);
	const zipFile = await BuildUtils.downloadURL(url, integrity, { progress: false });
	await BuildUtils.cacheUnzip(zipFile, integrity, installDir);
	return installDir;
}

/**
 * Builds the "mksnapshot" command line arguments. Same flags as V8's own build uses for the embedded blob.
 * @param {string} embeddedSrcPath output path of "embedded.S"
 * @param {string} blobPath output path of the startup blob
 * @param {string} startupJsPath script to embed in the snapshot
 * @returns {string[]} arguments
 */
export function mksnapshotArgs(embeddedSrcPath, blobPath, startupJsPath) {
	return [
		'--turbo_instruction_scheduling',
		'--embedded_src=' + embeddedSrcPath,
		'--embedded_variant=Default',
		'--no-native-code-counters',
		'--startup_blob=' + blobPath,
		startupJsPath
	];
}

/**
 * Runs a Linux "mksnapshot" through the emulator matching its ELF class.
 * @param {object} options options
 * @param {string} options.toolsDir extracted snapshot tools bundle (see installSnapshotTools)
 * @param {string} options.mksnapshotPath the Linux "mksnapshot" executable from the V8 library archive
 * @param {string} options.startupJsPath script to embed in the snapshot
 * @param {string} options.outputDir directory receiving "embedded.S" and "blob.bin"; created/emptied
 * @param {function(string):void} [options.log] progress logger
 * @returns {Promise<{embeddedSrcPath: string, blobPath: string}>} the generated files
 */
export async function runMksnapshot(options) {
	const log = options.log || (() => {});
	await fs.emptyDir(options.outputDir);
	const outputs = {
		embeddedSrcPath: path.join(options.outputDir, 'embedded.S'),
		blobPath: path.join(options.outputDir, 'blob.bin')
	};
	const bits = await elfClass(options.mksnapshotPath);
	if (bits === 64) {
		log('Running x86-64 mksnapshot under blink...');
		await runWithBlink(options, outputs);
	} else {
		log('Running i386 mksnapshot under v86...');
		await runWithV86(options, outputs);
	}
	for (const filePath of Object.values(outputs)) {
		if (!await fs.pathExists(filePath)) {
			throw new Error(`Emulated mksnapshot did not produce ${filePath}`);
		}
	}
	return outputs;
}

/**
 * Runs an x86-64 "mksnapshot" under blink. Blink is a plain host process, so it reads and writes the host filesystem directly.
 * @param {object} options see runMksnapshot
 * @param {{embeddedSrcPath: string, blobPath: string}} outputs output paths
 */
async function runWithBlink(options, outputs) {
	const blink = blinkPath();
	if (!await fs.pathExists(blink)) {
		throw new Error(`No prebuilt blink binary for ${hostId()} under ${BLINK_DIR}`);
	}
	await fs.chmod(blink, 0o755);
	const libDir = path.join(options.toolsDir, 'lib', 'x86_64');
	const args = [
		// Memory-safety mode: the Linux executables assume 4 KB pages, Apple Silicon has 16 KB pages.
		'-m',
		// Start the glibc dynamic loader explicitly so no files outside the bundle are needed.
		path.join(libDir, 'ld-linux-x86-64.so.2'),
		'--library-path', libDir,
		options.mksnapshotPath,
		...mksnapshotArgs(outputs.embeddedSrcPath, outputs.blobPath, options.startupJsPath)
	];
	await spawnLogged(blink, args, { cwd: options.outputDir }, options.log);
}

/**
 * Runs an i386 "mksnapshot" inside a v86 virtual machine. The VM runs in a child Node process so that several
 * ABIs can be emulated at the same time and so a crash cannot take the build down.
 * @param {object} options see runMksnapshot
 * @param {{embeddedSrcPath: string, blobPath: string}} outputs output paths
 */
async function runWithV86(options, outputs) {
	const config = {
		toolsDir: options.toolsDir,
		mksnapshotPath: options.mksnapshotPath,
		startupJsPath: options.startupJsPath,
		outputDir: options.outputDir,
		expectedFiles: [ path.basename(outputs.embeddedSrcPath), path.basename(outputs.blobPath) ]
	};
	await spawnLogged(process.execPath, [ __filename, 'v86-worker', JSON.stringify(config) ], {}, options.log);
}

/**
 * Spawns a process, forwards its output line by line to the logger, and rejects if it fails or times out.
 * @param {string} command executable
 * @param {string[]} args arguments
 * @param {object} spawnOptions child_process.spawn options
 * @param {function(string):void} [log] logger
 */
function spawnLogged(command, args, spawnOptions, log) {
	return new Promise((resolve, reject) => {
		const child = child_process.spawn(command, args, { ...spawnOptions, stdio: [ 'ignore', 'pipe', 'pipe' ] });
		const tail = [];
		const forward = (stream) => {
			let pending = '';
			stream.setEncoding('utf8');
			stream.on('data', chunk => {
				pending += chunk;
				const lines = pending.split('\n');
				pending = lines.pop();
				for (const line of lines) {
					tail.push(line);
					if (tail.length > 40) {
						tail.shift();
					}
					if (log) {
						log(line);
					}
				}
			});
		};
		forward(child.stdout);
		forward(child.stderr);
		const timer = setTimeout(() => {
			child.kill('SIGKILL');
			reject(new Error(`${path.basename(command)} timed out after ${RUN_TIMEOUT_MS / 1000} seconds`));
		}, RUN_TIMEOUT_MS);
		child.on('error', err => {
			clearTimeout(timer);
			reject(err);
		});
		child.on('exit', (code, signal) => {
			clearTimeout(timer);
			if (code === 0) {
				resolve();
			} else {
				reject(new Error(`${path.basename(command)} exited with ${signal || code}:\n${tail.join('\n')}`));
			}
		});
	});
}

/**
 * Creates a cpio archive in the "newc" format, which the Linux kernel accepts as an initramfs.
 * @param {Array<{name: string, mode: number, data?: Buffer}>} entries files and directories. Directory entries have a
 *   mode of 0o040000 | permissions and no data; parents must come before their children.
 * @returns {Buffer} the archive
 */
export function createCpioArchive(entries) {
	const hex8 = value => value.toString(16).padStart(8, '0');
	const pad4 = buffer => {
		const padding = (4 - (buffer.length % 4)) % 4;
		return padding ? Buffer.concat([ buffer, Buffer.alloc(padding) ]) : buffer;
	};
	const chunks = [];
	let inode = 1;
	const push = (name, mode, data) => {
		const nameBuffer = Buffer.from(name + '\0', 'utf8');
		const header = '070701'
			+ hex8(inode++)        // c_ino
			+ hex8(mode)           // c_mode
			+ hex8(0)              // c_uid
			+ hex8(0)              // c_gid
			+ hex8(1)              // c_nlink
			+ hex8(0)              // c_mtime
			+ hex8(data.length)    // c_filesize
			+ hex8(0)              // c_devmajor
			+ hex8(0)              // c_devminor
			+ hex8(0)              // c_rdevmajor
			+ hex8(0)              // c_rdevminor
			+ hex8(nameBuffer.length) // c_namesize (including NUL)
			+ hex8(0);             // c_check
		chunks.push(pad4(Buffer.concat([ Buffer.from(header, 'ascii'), nameBuffer ])));
		if (data.length) {
			chunks.push(pad4(data));
		}
	};
	for (const entry of entries) {
		push(entry.name, entry.mode, entry.data || Buffer.alloc(0));
	}
	push('TRAILER!!!', 0, Buffer.alloc(0));
	return Buffer.concat(chunks);
}

/**
 * The shell script the guest runs as init. It executes "mksnapshot" and streams the output files back over
 * the serial console as gzip'd base64 between markers, with an md5 for the host to verify.
 * @param {string[]} args "mksnapshot" arguments, with the guest side output paths
 * @param {string[]} outputFiles file names under /out to send back
 * @returns {string} the script
 */
export function guestScript(args, outputFiles) {
	const quote = value => `'${value.replace(/'/g, '\'\\\'\'')}'`;
	return [
		'#!/bin/sh',
		// The Alpine initramfs has no applet symlinks, so call every applet through the busybox binary.
		'B=/bin/busybox',
		'$B mount -t proc proc /proc 2>/dev/null',
		'$B mkdir -p /out',
		`echo ${MARKER.booted}`,
		`/ti/lib/ld-linux.so.2 --library-path /ti/lib /ti/mksnapshot ${args.map(quote).join(' ')} > /out/mksnapshot.log 2>&1`,
		'RC=$?',
		'$B cat /out/mksnapshot.log',
		`echo "${MARKER.result} rc=$RC"`,
		...outputFiles.flatMap(fileName => [
			`if [ -f ${quote('/out/' + fileName)} ]; then`,
			`  echo "${MARKER.file} ${fileName} $($B md5sum ${quote('/out/' + fileName)} | $B cut -d' ' -f1)"`,
			`  $B gzip -1 -c ${quote('/out/' + fileName)} | $B base64`,
			`  echo ${MARKER.eof}`,
			'fi'
		]),
		`echo ${MARKER.done}`,
		'$B poweroff -f',
		''
	].join('\n');
}

/**
 * Parses the guest's serial console output and extracts the files it sends back.
 */
export class SerialProtocol {
	/**
	 * @param {object} handlers callbacks
	 * @param {function(string, Buffer):void} handlers.onFile called with the file name and verified contents
	 * @param {function(number):void} handlers.onResult called with the "mksnapshot" exit code
	 * @param {function():void} handlers.onDone called when the guest is finished
	 * @param {function(string):void} [handlers.onLine] called with every other line (guest logging)
	 */
	constructor(handlers) {
		this.handlers = handlers;
		this.line = '';
		this.file = null;
	}

	/**
	 * @param {number} byte a byte received from the serial port
	 */
	feedByte(byte) {
		if (byte === 0x0a) {
			this.feedLine(this.line);
			this.line = '';
		} else if (byte !== 0x0d) {
			this.line += String.fromCharCode(byte);
		}
	}

	/**
	 * @param {string} line a complete line from the serial port, without line ending
	 */
	feedLine(line) {
		if (this.file) {
			if (line === MARKER.eof) {
				const { name, md5, chunks } = this.file;
				this.file = null;
				const data = zlib.gunzipSync(Buffer.from(chunks.join(''), 'base64'));
				const actualMd5 = crypto.createHash('md5').update(data).digest('hex');
				if (actualMd5 !== md5) {
					throw new Error(`Serial transfer of ${name} is corrupt: md5 ${actualMd5}, guest reported ${md5}`);
				}
				this.handlers.onFile(name, data);
			} else {
				this.file.chunks.push(line);
			}
			return;
		}
		if (line.startsWith(MARKER.file + ' ')) {
			const [ , name, md5 ] = line.split(' ');
			this.file = { name, md5, chunks: [] };
		} else if (line.startsWith(MARKER.result + ' ')) {
			const match = line.match(/rc=(\d+)/);
			this.handlers.onResult(match ? parseInt(match[1], 10) : -1);
		} else if (line === MARKER.done) {
			this.handlers.onDone();
		} else if (this.handlers.onLine) {
			this.handlers.onLine(line);
		}
	}
}

/**
 * Child process entry point: boots the VM, runs "mksnapshot", writes the returned files to the output directory.
 * @param {object} config see runWithV86
 */
async function v86Worker(config) {
	const { V86 } = await import('v86');
	const v86Dir = path.dirname(fileURLToPath(import.meta.resolve('v86')));
	const toArrayBuffer = buffer => buffer.buffer.slice(buffer.byteOffset, buffer.byteOffset + buffer.byteLength);
	const log = message => console.log(`[v86] ${message}`);

	// Build an initramfs overlay holding mksnapshot, its glibc, the startup script and our init script.
	// The kernel accepts several concatenated (compressed) cpio archives, so we append ours to Alpine's.
	const libDir = path.join(config.toolsDir, 'lib', 'i386');
	const guestArgs = mksnapshotArgs('/out/' + config.expectedFiles[0], '/out/' + config.expectedFiles[1], '/ti/startup.js');
	const entries = [
		{ name: 'ti', mode: 0o040755 },
		{ name: 'ti/lib', mode: 0o040755 },
		{ name: 'ti/mksnapshot', mode: 0o100755, data: await fs.readFile(config.mksnapshotPath) },
		{ name: 'ti/startup.js', mode: 0o100644, data: await fs.readFile(config.startupJsPath) },
		{ name: 'ti/run.sh', mode: 0o100755, data: Buffer.from(guestScript(guestArgs, config.expectedFiles), 'utf8') }
	];
	for (const libName of (await fs.readdir(libDir)).sort()) {
		entries.push({ name: 'ti/lib/' + libName, mode: 0o100755, data: await fs.readFile(path.join(libDir, libName)) });
	}
	const v86AssetsDir = path.join(config.toolsDir, 'v86');
	const initrd = Buffer.concat([
		await fs.readFile(path.join(v86AssetsDir, 'initramfs-virt')),
		zlib.gzipSync(createCpioArchive(entries), { level: 1 })
	]);

	const vmImages = {
		wasm_path: path.join(v86Dir, 'v86.wasm'),
		bios: { buffer: toArrayBuffer(await fs.readFile(path.join(v86AssetsDir, 'seabios.bin'))) },
		vga_bios: { buffer: toArrayBuffer(await fs.readFile(path.join(v86AssetsDir, 'vgabios.bin'))) },
		bzimage: { buffer: toArrayBuffer(await fs.readFile(path.join(v86AssetsDir, 'vmlinuz-virt'))) },
		initrd: { buffer: toArrayBuffer(initrd) }
	};

	const startTime = Date.now();
	const elapsed = () => `${((Date.now() - startTime) / 1000).toFixed(1)}s`;
	let exitCode = -1;
	const received = new Map();
	let emulator;
	await new Promise((resolve, reject) => {
		const protocol = new SerialProtocol({
			onLine: line => log(line),
			onResult: rc => {
				exitCode = rc;
				log(`mksnapshot finished with exit code ${rc} after ${elapsed()}`);
			},
			onFile: (name, data) => {
				received.set(name, data);
				log(`received ${name} (${data.length} bytes) after ${elapsed()}`);
			},
			onDone: resolve
		});
		emulator = new V86({
			...vmImages,
			memory_size: V86_MEMORY_MB * 1024 * 1024,
			vga_memory_size: 2 * 1024 * 1024,
			// "quiet" keeps kernel messages from interleaving with the file transfer.
			cmdline: 'console=ttyS0 quiet rdinit=/ti/run.sh',
			autostart: true,
			disable_keyboard: true,
			disable_mouse: true,
			disable_speaker: true
		});
		emulator.add_listener('serial0-output-byte', byte => {
			try {
				protocol.feedByte(byte);
			} catch (err) {
				reject(err);
			}
		});
	});
	await emulator.destroy();

	if (exitCode !== 0) {
		throw new Error(`mksnapshot exited with code ${exitCode} inside the v86 guest`);
	}
	for (const fileName of config.expectedFiles) {
		if (!received.has(fileName)) {
			throw new Error(`The v86 guest did not send back ${fileName}`);
		}
		await fs.writeFile(path.join(config.outputDir, fileName), received.get(fileName));
	}
	log(`done after ${elapsed()}`);
}

if (import.meta.url.startsWith('file:') && process.argv[1] === __filename && process.argv[2] === 'v86-worker') {
	v86Worker(JSON.parse(process.argv[3])).then(
		() => process.exit(0),
		err => {
			console.error(err);
			process.exit(1);
		});
}

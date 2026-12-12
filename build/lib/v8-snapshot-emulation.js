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
 * A startup snapshot can only be produced by the "mksnapshot" of the exact same V8 build, so on macOS and
 * Windows we boot a tiny 64-bit Alpine Linux inside "v86_64", an x86-64 PC emulator written in JS/wasm, run all
 * of them in that one guest (the 32-bit ones in the CPU's compatibility mode) and stream the results back over
 * the emulated serial port.
 *
 * The emulator, kernel, BIOS images and glibc libraries come from the "v8SnapshotTools" bundle referenced by
 * "android/package.json". The generated "embedded.S" must be byte-identical to the one in the V8 library archive,
 * which the caller checks: it proves the emulation ran the compiler faithfully.
 */

import * as BuildUtils from './utils.js';
import child_process from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'fs-extra';
import path from 'node:path';
import zlib from 'node:zlib';
import { fileURLToPath, pathToFileURL } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const ROOT_DIR = path.join(path.dirname(__filename), '..', '..');

/**
 * Guest RAM. The initramfs lives in RAM twice while it unpacks (compressed image and tmpfs copy) and the tmpfs
 * root may use at most half of it; the four "mksnapshot" executables and their glibc copies are ~430 MB.
 */
const GUEST_MEMORY_MB = 2048;

/** Give up on the emulated run after this long. A full run of four ABIs takes 2-4 minutes on current Macs. */
const RUN_TIMEOUT_MS = 30 * 60 * 1000;

/** Serial protocol markers printed by the guest script. */
const MARKER = {
	booted: 'TI_BOOTED',
	result: 'TI_RESULT',
	file: 'TI_FILE',
	eof: 'TI_EOF',
	done: 'TI_DONE'
};

/** Where the guest finds the glibc dynamic loader for each ELF class, relative to the bundle's "lib" directory. */
const LOADERS = {
	32: { dir: 'i386', loader: 'ld-linux.so.2' },
	64: { dir: 'x86_64', loader: 'ld-linux-x86-64.so.2' }
};

/**
 * @returns {boolean} true if this host can run the Linux "mksnapshot" executables through emulation.
 *   The emulator is pure JS/wasm, so every host whose Node.js has WebAssembly qualifies.
 */
export function isEmulationSupported() {
	return typeof WebAssembly === 'object' && typeof WebAssembly.instantiate === 'function';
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
		if (!await fs.pathExists(path.join(overrideDir, 'v86_64', 'libv86.mjs'))) {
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
 * Runs several Linux "mksnapshot" executables inside one emulated Linux guest, one after the other.
 * The emulator runs in a child Node process so that a crash in it cannot take the build down.
 * @param {object} options options
 * @param {string} options.toolsDir extracted snapshot tools bundle (see installSnapshotTools)
 * @param {string} options.startupJsPath script to embed in the snapshots
 * @param {Array<{arch: string, mksnapshotPath: string, outputDir: string}>} options.jobs one entry per ABI: a name
 *   used in the guest and in log lines, the Linux "mksnapshot" executable from the V8 library archive, and the
 *   directory receiving "embedded.S" and "blob.bin" (created/emptied)
 * @param {function(string):void} [options.log] progress logger
 * @returns {Promise<Object<string, {embeddedSrcPath: string, blobPath: string}>>} the generated files by arch
 */
export async function runMksnapshots(options) {
	const log = options.log || (() => {});
	const results = {};
	const jobs = [];
	for (const job of options.jobs) {
		if (!/^[\w-]+$/.test(job.arch)) {
			throw new Error(`Unsupported architecture name "${job.arch}"`);
		}
		await fs.emptyDir(job.outputDir);
		results[job.arch] = {
			embeddedSrcPath: path.join(job.outputDir, 'embedded.S'),
			blobPath: path.join(job.outputDir, 'blob.bin')
		};
		jobs.push({ ...job, bits: await elfClass(job.mksnapshotPath) });
	}
	if (!jobs.length) {
		return results;
	}

	log(`Running ${jobs.map(job => `${job.arch} (${job.bits}-bit)`).join(', ')} mksnapshot in a v86_64 guest...`);
	const config = {
		toolsDir: options.toolsDir,
		startupJsPath: options.startupJsPath,
		jobs,
		expectedFiles: [ 'embedded.S', 'blob.bin' ]
	};
	await spawnLogged(process.execPath, [ __filename, 'v86-worker', JSON.stringify(config) ], {}, log);

	for (const outputs of Object.values(results)) {
		for (const filePath of Object.values(outputs)) {
			if (!await fs.pathExists(filePath)) {
				throw new Error(`Emulated mksnapshot did not produce ${filePath}`);
			}
		}
	}
	return results;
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
 * The shell script the guest runs as init. For every job it executes "mksnapshot" through the glibc loader
 * matching its ELF class and streams the output files back over the serial console as gzip'd base64 between
 * markers, with an md5 for the host to verify.
 * @param {Array<{arch: string, bits: 32|64, args: string[]}>} jobs the "mksnapshot" runs, with guest side paths in
 *   the arguments; the executable is expected at "/ti/<arch>/mksnapshot"
 * @param {string[]} outputFiles file names under "/out/<arch>" to send back
 * @returns {string} the script
 */
export function guestScript(jobs, outputFiles) {
	const quote = value => `'${value.replace(/'/g, '\'\\\'\'')}'`;
	const lines = [
		'#!/bin/sh',
		// The Alpine initramfs has no applet symlinks, so call every applet through the busybox binary.
		'B=/bin/busybox',
		'$B mount -t proc proc /proc 2>/dev/null',
		`echo ${MARKER.booted}`
	];
	for (const job of jobs) {
		const { dir, loader } = LOADERS[job.bits];
		const out = `/out/${job.arch}`;
		lines.push(
			`$B mkdir -p ${out}`,
			`/ti/lib/${dir}/${loader} --library-path /ti/lib/${dir} /ti/${job.arch}/mksnapshot ${job.args.map(quote).join(' ')} > ${out}/mksnapshot.log 2>&1`,
			'RC=$?',
			`$B cat ${out}/mksnapshot.log`,
			`echo "${MARKER.result} ${job.arch} rc=$RC"`,
			...outputFiles.flatMap(fileName => [
				`if [ -f ${quote(`${out}/${fileName}`)} ]; then`,
				`  echo "${MARKER.file} ${job.arch}/${fileName} $($B md5sum ${quote(`${out}/${fileName}`)} | $B cut -d' ' -f1)"`,
				`  $B gzip -1 -c ${quote(`${out}/${fileName}`)} | $B base64`,
				`  echo ${MARKER.eof}`,
				'fi'
			]),
			`$B rm -rf ${out}`
		);
	}
	lines.push(`echo ${MARKER.done}`, '$B poweroff -f', '');
	return lines.join('\n');
}

/**
 * Parses the guest's serial console output and extracts the files it sends back.
 */
export class SerialProtocol {
	/**
	 * @param {object} handlers callbacks
	 * @param {function(string, Buffer):void} handlers.onFile called with the file name ("<arch>/<file>") and verified contents
	 * @param {function(string, number):void} handlers.onResult called with the arch and the "mksnapshot" exit code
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
			const match = line.match(/^TI_RESULT (\S+) rc=(\d+)/);
			this.handlers.onResult(match ? match[1] : '?', match ? parseInt(match[2], 10) : -1);
		} else if (line === MARKER.done) {
			this.handlers.onDone();
		} else if (this.handlers.onLine) {
			this.handlers.onLine(line);
		}
	}
}

/**
 * Child process entry point: boots the VM, runs every "mksnapshot", writes the returned files to the output directories.
 * @param {object} config see runMksnapshots
 */
async function v86Worker(config) {
	const emulatorDir = path.join(config.toolsDir, 'v86_64');
	const guestDir = path.join(config.toolsDir, 'guest');
	const { V86 } = await import(pathToFileURL(path.join(emulatorDir, 'libv86.mjs')).href);
	const toArrayBuffer = buffer => buffer.buffer.slice(buffer.byteOffset, buffer.byteOffset + buffer.byteLength);
	const log = message => console.log(`[v86_64] ${message}`);

	// Build an initramfs overlay holding the mksnapshots, their glibc, the startup script and our init script.
	// The kernel accepts several concatenated (compressed) cpio archives, so we append ours to Alpine's.
	const entries = [
		{ name: 'ti', mode: 0o040755 },
		{ name: 'ti/lib', mode: 0o040755 },
		{ name: 'ti/startup.js', mode: 0o100644, data: await fs.readFile(config.startupJsPath) }
	];
	const guestJobs = [];
	for (const job of config.jobs) {
		entries.push(
			{ name: `ti/${job.arch}`, mode: 0o040755 },
			{ name: `ti/${job.arch}/mksnapshot`, mode: 0o100755, data: await fs.readFile(job.mksnapshotPath) }
		);
		const out = `/out/${job.arch}`;
		guestJobs.push({
			arch: job.arch,
			bits: job.bits,
			args: mksnapshotArgs(`${out}/${config.expectedFiles[0]}`, `${out}/${config.expectedFiles[1]}`, '/ti/startup.js')
		});
	}
	for (const bits of new Set(config.jobs.map(job => job.bits))) {
		const { dir } = LOADERS[bits];
		const libDir = path.join(config.toolsDir, 'lib', dir);
		entries.push({ name: `ti/lib/${dir}`, mode: 0o040755 });
		for (const libName of (await fs.readdir(libDir)).sort()) {
			entries.push({ name: `ti/lib/${dir}/${libName}`, mode: 0o100755, data: await fs.readFile(path.join(libDir, libName)) });
		}
	}
	entries.push({ name: 'ti/run.sh', mode: 0o100755, data: Buffer.from(guestScript(guestJobs, config.expectedFiles), 'utf8') });
	const initrd = Buffer.concat([
		await fs.readFile(path.join(guestDir, 'initramfs-virt')),
		zlib.gzipSync(createCpioArchive(entries), { level: 1 })
	]);

	const wasmBytes = await fs.readFile(path.join(emulatorDir, 'v86.wasm'));
	const vmImages = {
		wasm_fn: env => WebAssembly.instantiate(wasmBytes, env).then(({ instance }) => instance.exports),
		bios: { buffer: toArrayBuffer(await fs.readFile(path.join(guestDir, 'seabios.bin'))) },
		vga_bios: { buffer: toArrayBuffer(await fs.readFile(path.join(guestDir, 'vgabios.bin'))) },
		bzimage: { buffer: toArrayBuffer(await fs.readFile(path.join(guestDir, 'vmlinuz-virt'))) },
		initrd: { buffer: toArrayBuffer(initrd) }
	};

	const startTime = Date.now();
	const elapsed = () => `${((Date.now() - startTime) / 1000).toFixed(1)}s`;
	const exitCodes = {};
	const received = new Map();
	let emulator;
	await new Promise((resolve, reject) => {
		const protocol = new SerialProtocol({
			onLine: line => log(line),
			onResult: (arch, rc) => {
				exitCodes[arch] = rc;
				log(`${arch} mksnapshot finished with exit code ${rc} after ${elapsed()}`);
			},
			onFile: (name, data) => {
				received.set(name, data);
				log(`received ${name} (${data.length} bytes) after ${elapsed()}`);
			},
			onDone: resolve
		});
		emulator = new V86({
			...vmImages,
			memory_size: GUEST_MEMORY_MB * 1024 * 1024,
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

	for (const job of config.jobs) {
		if (exitCodes[job.arch] !== 0) {
			throw new Error(`${job.arch} mksnapshot exited with code ${exitCodes[job.arch]} inside the guest`);
		}
		for (const fileName of config.expectedFiles) {
			const name = `${job.arch}/${fileName}`;
			if (!received.has(name)) {
				throw new Error(`The guest did not send back ${name}`);
			}
			await fs.writeFile(path.join(job.outputDir, fileName), received.get(name));
		}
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

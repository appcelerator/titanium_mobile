/**
 * Titanium SDK
 * Copyright TiDev, Inc. 04/07/2022-Present
 * Licensed under the terms of the Apache Public License.
 * Please see the LICENSE included with this distribution for details.
 */

/**
 * Runs V8's Linux "mksnapshot" executables inside Docker containers on non-Linux hosts.
 *
 * The V8 library archive ships one Linux "mksnapshot" per Android ABI: 32-bit (i386) executables for the arm and
 * x86 targets, 64-bit (x86-64) ones for arm64 and x86_64. A startup snapshot can only be produced by the
 * "mksnapshot" of the exact same V8 build, so on macOS and Windows we run them in a stock Debian container
 * of the matching platform ("linux/386" or "linux/amd64"). Docker Desktop executes amd64 containers on Apple
 * Silicon through Rosetta and 386 containers through QEMU, so all four work, the 32-bit ones more slowly.
 *
 * The generated "embedded.S" must be byte-identical to the one in the V8 library archive, which the caller
 * checks: it proves the container ran the compiler faithfully.
 */

import child_process from 'node:child_process';
import fs from 'fs-extra';
import path from 'node:path';

/** Where the V8 library directory and the scratch directory are mounted inside the container. */
export const LIBV8_MOUNT = '/libv8';
export const WORK_MOUNT = '/work';

/** Give up on a container run after this long. QEMU-emulated 32-bit runs can take a few minutes. */
const RUN_TIMEOUT_MS = 30 * 60 * 1000;

/** How long to wait for the Docker daemon to answer "docker version". */
const DETECT_TIMEOUT_MS = 20 * 1000;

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
 * @param {32|64} bits the ELF class of the executable to run
 * @returns {string} the Docker platform to run it on
 */
export function platformFor(bits) {
	return bits === 64 ? 'linux/amd64' : 'linux/386';
}

/**
 * @returns {string} the Docker CLI to use. Override with TI_DOCKER, e.g. "podman".
 */
export function dockerCommand() {
	return process.env.TI_DOCKER || 'docker';
}

/**
 * Interprets the output of `docker version --format {{.Server.Os}}`.
 * @param {number|null} exitCode the command's exit code, null if it could not be started
 * @param {string} stdout what it printed
 * @returns {{available: boolean, reason: string}} whether Linux containers can be run, and why not
 */
export function interpretDockerVersion(exitCode, stdout) {
	const serverOs = (stdout || '').trim().toLowerCase();
	if (exitCode === 0 && serverOs === 'linux') {
		return { available: true, reason: '' };
	}
	if (exitCode === 0 && serverOs) {
		return { available: false, reason: `the Docker daemon runs ${serverOs} containers, Linux containers are needed` };
	}
	return { available: false, reason: 'the Docker daemon is not running or the docker command is missing' };
}

/**
 * Checks whether a Docker daemon that runs Linux containers is reachable.
 * @returns {Promise<{available: boolean, reason: string}>} the verdict
 */
export function detectDocker() {
	return new Promise(resolve => {
		child_process.execFile(dockerCommand(), [ 'version', '--format', '{{.Server.Os}}' ], { timeout: DETECT_TIMEOUT_MS }, (error, stdout) => {
			resolve(interpretDockerVersion(error ? (error.code ?? null) : 0, stdout));
		});
	});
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
 * Builds the `docker run` arguments for one "mksnapshot" run.
 * @param {object} options options
 * @param {string} options.image the image to run, ideally pinned by digest
 * @param {string} options.platform the container platform, see platformFor
 * @param {string} options.v8LibDirectory host directory holding one folder per architecture (mounted read-only)
 * @param {string} options.workDirectory host scratch directory holding "startup.js" and receiving the outputs
 * @param {string} options.arch the architecture folder inside v8LibDirectory
 * @returns {string[]} arguments for the Docker CLI
 */
export function dockerRunArgs(options) {
	const outDir = `${WORK_MOUNT}/${options.arch}`;
	return [
		'run', '--rm',
		'--platform', options.platform,
		'--volume', `${options.v8LibDirectory}:${LIBV8_MOUNT}:ro`,
		'--volume', `${options.workDirectory}:${WORK_MOUNT}`,
		'--workdir', outDir,
		options.image,
		`${LIBV8_MOUNT}/${options.arch}/mksnapshot`,
		...mksnapshotArgs(`${outDir}/embedded.S`, `${outDir}/blob.bin`, `${WORK_MOUNT}/startup.js`)
	];
}

/**
 * Runs the Linux "mksnapshot" of one architecture in a container.
 * @param {object} options options
 * @param {string} options.image the image to run, ideally pinned by digest
 * @param {string} options.v8LibDirectory host directory holding one folder per architecture
 * @param {string} options.arch the architecture folder inside v8LibDirectory
 * @param {string} options.workDirectory host scratch directory that already holds "startup.js"
 * @param {function(string):void} [options.log] progress logger
 * @returns {Promise<{embeddedSrcPath: string, blobPath: string}>} the generated files on the host
 */
export async function runMksnapshot(options) {
	const log = options.log || (() => {});
	const mksnapshotPath = path.join(options.v8LibDirectory, options.arch, 'mksnapshot');
	const outputDir = path.join(options.workDirectory, options.arch);
	await fs.emptyDir(outputDir);
	// The archive does not always preserve the executable bit; the bind mount shows the host's mode.
	await fs.chmod(mksnapshotPath, 0o755);

	const platform = platformFor(await elfClass(mksnapshotPath));
	const args = dockerRunArgs({
		image: options.image,
		platform,
		v8LibDirectory: options.v8LibDirectory,
		workDirectory: options.workDirectory,
		arch: options.arch
	});
	log(`Running mksnapshot in a ${platform} container...`);
	await spawnLogged(dockerCommand(), args, log);

	const outputs = {
		embeddedSrcPath: path.join(outputDir, 'embedded.S'),
		blobPath: path.join(outputDir, 'blob.bin')
	};
	for (const filePath of Object.values(outputs)) {
		if (!await fs.pathExists(filePath)) {
			throw new Error(`mksnapshot did not produce ${filePath}`);
		}
	}
	return outputs;
}

/**
 * Spawns a process, forwards its output line by line to the logger, and rejects if it fails or times out.
 * @param {string} command executable
 * @param {string[]} args arguments
 * @param {function(string):void} log logger
 */
function spawnLogged(command, args, log) {
	return new Promise((resolve, reject) => {
		const child = child_process.spawn(command, args, { stdio: [ 'ignore', 'pipe', 'pipe' ] });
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
					log(line);
				}
			});
		};
		forward(child.stdout);
		forward(child.stderr);
		const timer = setTimeout(() => {
			child.kill('SIGKILL');
			reject(new Error(`${command} timed out after ${RUN_TIMEOUT_MS / 1000} seconds`));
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
				reject(new Error(`${command} exited with ${signal || code}:\n${tail.join('\n')}`));
			}
		});
	});
}

/**
 * Titanium SDK
 * Copyright TiDev, Inc. 04/07/2022-Present
 * Licensed under the terms of the Apache Public License.
 * Please see the LICENSE included with this distribution for details.
 */

import { AndroidBuilder } from '../../build/lib/android.js';
import { Builder } from '../../build/lib/builder.js';
import * as BuildUtils from '../../build/lib/utils.js';
import util from 'node:util';
import ejs from 'ejs';
import child_process from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'fs-extra';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const exec = util.promisify(child_process.exec);
const execFile = util.promisify(child_process.execFile);

// Determine if we're running on a Windows machine.
const isWindows = process.platform === 'win32';
const isLinux = process.platform === 'linux';

// Set by the SDK build scripts in "build/". When '1', a build that ends up without a V8 snapshot fails.
const snapshotsRequired = process.env.TI_SDK_BUILD_REQUIRES_V8_SNAPSHOTS === '1';

// The template the 'V8Snapshots.h' C++ header is rendered from.
const SNAPSHOT_TEMPLATE_PATH = path.join(__dirname, 'V8Snapshots.h.ejs');

// Where Linux CI builds publish snapshot headers, for builds on macOS and Windows where V8's "mksnapshot" tool cannot run.
// Can be pointed elsewhere, such as at the release of a fork.
const SNAPSHOT_DOWNLOAD_URL = (process.env.TI_SDK_V8_SNAPSHOT_URL
	|| 'https://github.com/tidev/titanium-sdk/releases/download/android-v8-snapshots').replace(/\/+$/, '');

// A Linux build leaves its snapshot header here under its published name, for CI to publish.
const SNAPSHOT_PUBLISH_DIR = path.join(__dirname, '..', '..', 'dist', 'android', 'v8-snapshot');

/**
 * Double quotes given path and escapes double quote characters in file/directory names.
 * @param {String} filePath The path to be double quoted. Can be null/undefined.
 * @return {String} Returns the double quoted path. Will be null/undefined if given argument is null/undefined.
 */
function quotePath(filePath) {
	if (!filePath) {
		return '""';
	}
	if (!isWindows) {
		filePath = filePath.replace(/"/g, '\\"');
	}
	return `"${filePath}"`;
}

/**
 * Async loads the "titanium_mobile/android/package.json" file and returns it as a dictionary.
 * @returns {Promise<Object>} Dictionary of the parsed JSON file if loaded successfully.
 */
async function loadPackageJson() {
	return fs.readJson('../package.json');
}

/**
 * Returns the SHA-256 hash of the given data as a hex string.
 * @param {String|Buffer} data The data to hash.
 * @returns {String} The hash as a lowercase hex string.
 */
function sha256(data) {
	return crypto.createHash('sha256').update(data).digest('hex');
}

/**
 * Returns the file name a snapshot header is published under.
 * The name is derived from everything the header is generated from, so a header found under this name
 * was made with the same V8 version, header template and startup script as the current build.
 * @param {String} v8Version The V8 version being built with.
 * @param {String} startupScript The JavaScript stored in the snapshot.
 * @returns {Promise<String>} The header's published file name.
 */
async function getSnapshotFileName(v8Version, startupScript) {
	// Line endings are normalized so that a checkout with Windows line endings yields the same name.
	const template = (await fs.readFile(SNAPSHOT_TEMPLATE_PATH, 'utf8')).replace(/\r\n/g, '\n');
	const key = sha256(JSON.stringify([ v8Version, sha256(template), sha256(startupScript) ]));
	return `V8Snapshots-${v8Version}-${key}.h`;
}

/**
 * Determines if the given text is a snapshot header providing a snapshot for every architecture.
 * @param {String} header The content to check.
 * @returns {Boolean} True if the content is a complete snapshot header.
 */
function isCompleteSnapshotHeader(header) {
	return header.startsWith('#include <v8.h>')
		&& [ '__i386__', '__x86_64__', '__arm__', '__aarch64__' ].every(define => header.includes(`#ifdef ${define}\n`));
}

/**
 * Generates snapshot blobs with V8's "mksnapshot" tool. This is a Linux executable, so it only runs on Linux.
 * @param {String} startupScript The JavaScript to store in the snapshot.
 * @returns {Promise<Object>} Dictionary of snapshot blob buffers keyed by V8 architecture name.
 */
async function generateSnapshotBlobs(startupScript) {
	const distTmpPath = path.join(__dirname, '..', '..', 'dist', 'tmp');
	const startupPath = path.join(distTmpPath, 'startup.js');

	// Create startup.js
	await fs.ensureDir(distTmpPath);
	await fs.writeFile(startupPath, startupScript);

	const packageJsonData = await loadPackageJson();
	const v8TargetVersion = packageJsonData.v8.version;
	const v8TargetMode = packageJsonData.v8.mode;
	const v8LibDirectory = path.join(__dirname, '..', '..', 'dist', 'android', 'libv8', v8TargetVersion, v8TargetMode, 'libs');

	// Obtain V8 architectures.
	const archs = (await fs.readdir(v8LibDirectory, { withFileTypes: true }))
		.filter(entry => entry.isDirectory())
		.map(entry => entry.name);

	console.log(`Found architectures ${archs.join(', ')}`);

	let blobs = {};

	// Generate snapshots.
	for (const arch of archs) {
		const mksnapshotPath = path.join(v8LibDirectory, arch, 'mksnapshot');
		const blobPath = path.join(v8LibDirectory, arch, 'blob.bin');
		const emboddedPath = path.join(v8LibDirectory, arch, 'embedded.S');

		// Delete existing snapshot blob.
		try {
			await fs.unlink(blobPath);
		} catch (e) {
			// Do nothing...
		}

		const args = [
			'--startup_blob=' + blobPath,
			startupPath
		];

		console.log(`Generating snapshot blob for ${arch}...`);

		// Include embedded blob.
		if (await fs.exists(emboddedPath)) {
			args.unshift(
				'--turbo_instruction_scheduling',
				'--embedded_src=' + emboddedPath,
				'--embedded_variant=Default',
				'--no-native-code-counters',
			);
		}

		// Generate snapshot blob.
		try {
			await fs.chmod(mksnapshotPath, 0o755);
			await execFile(mksnapshotPath, args);
		} catch (e) {
			console.error(e);
		}

		// Load snapshot blob.
		if (await fs.exists(blobPath)) {
			blobs[arch] = await fs.readFile(blobPath);
			console.log(`Generated ${arch} snapshot blob.`);
		}

		// Delete snapshot blob.
		await fs.remove(blobPath);
	}

	// An architecture without a blob would ship without a snapshot, so fail if snapshots are required.
	const missingArchs = archs.filter(arch => !blobs[arch]);
	if (missingArchs.length > 0) {
		const message = `Failed to generate V8 snapshot blob for ${missingArchs.join(', ')}.`
			+ ' The "mksnapshot" tools are x86 Linux executables, and those for arm and x86 are 32-bit,'
			+ ' so they need an x86_64 host with the i386 libraries installed (libc6:i386, libstdc++6:i386, libatomic1:i386).';
		if (snapshotsRequired) {
			throw new Error(`${message} Set TI_SDK_BUILD_REQUIRES_V8_SNAPSHOTS=0 to build without them.`);
		}
		console.warn(`${message} Skipping...`);
	}

	return blobs;
}

/**
 * Fetches a snapshot header that a Linux build published, from the local download cache or else the network.
 * @param {String} fileName The header's published file name. See getSnapshotFileName().
 * @returns {Promise<Object>} Has a "header" string on success, or else a "reason" string saying why there is none.
 */
async function fetchPublishedSnapshot(fileName) {
	const url = `${SNAPSHOT_DOWNLOAD_URL}/${fileName}`;

	// The file name identifies the content, so a cached copy never goes out of date.
	const cachedPath = BuildUtils.cachedDownloadPath(url);
	if (await fs.exists(cachedPath)) {
		const header = await fs.readFile(cachedPath, 'utf8');
		if (isCompleteSnapshotHeader(header)) {
			console.log(`Using cached V8 snapshot: ${cachedPath}`);
			return { header };
		}
		await fs.remove(cachedPath);
	}

	console.log(`Downloading V8 snapshot: ${url}`);
	let header;
	try {
		const response = await fetch(url, { signal: AbortSignal.timeout(2 * 60 * 1000) });
		if (response.status === 404) {
			return {
				reason: 'No V8 snapshot has been published for the "ti.main.js" being built.'
					+ ' CI publishes one when a change to it reaches "main" or a release branch.'
			};
		}
		if (!response.ok) {
			return { reason: `Could not download the V8 snapshot from ${url}: HTTP ${response.status}.` };
		}
		header = await response.text();
	} catch (e) {
		return { reason: `Could not download the V8 snapshot from ${url}: ${e.cause?.message || e.message}.` };
	}
	if (!isCompleteSnapshotHeader(header)) {
		return { reason: `The file downloaded from ${url} is not a complete V8 snapshot header.` };
	}

	await fs.writeFile(cachedPath, header);
	return { header };
}

/**
 * Does a transpile/polyfill/rollup of our "common/Resources" JS files.
 * Will then generate a C++ header file providing a V8 snapshot of the rolled-up JS for fast startup times.
 *
 * Linux generates the snapshot with V8's "mksnapshot" tool. macOS and Windows cannot run that tool,
 * so they download the header a Linux CI build published for the same JS, and build without a snapshot if there is none.
 */
async function createSnapshot() {
	// Perform a transpile/polyfill/rollup of our common JS files.
	// This contains our "ti.main.js" which the app executes on startup before executing the "app.js" file.
	const rollupOutputDirPath = path.join(__dirname, 'build', 'outputs', 'ti-assets', 'Resources');
	const rollupOutputFilePath = path.join(rollupOutputDirPath, 'ti.main.js');
	await fs.ensureDir(rollupOutputDirPath);

	const options = { };
	const mainBuilder = new Builder(options, [ 'android' ]);
	await mainBuilder.ensureGitHash();
	const androidBuilder = new AndroidBuilder({
		sdkVersion: fs.readJsonSync(path.join(__dirname, '../../package.json')).version,
		gitHash: options.gitHash,
		timestamp: options.timestamp
	});
	await mainBuilder.generateTiMain('android', androidBuilder.babelOptions(), rollupOutputDirPath);
	const rollupFileContent = (await fs.readFile(rollupOutputFilePath)).toString();

	// The script stored in the snapshot. A snapshot contains this script, so it only fits the exact JS it was made from.
	// Line endings are normalized so that a checkout with Windows line endings yields the same script.
	const startupScript = `this._startSnapshot = global => { ${rollupFileContent.replace(/\r\n/g, '\n')} };`;
	const v8Version = (await loadPackageJson()).v8.version;
	const snapshotFileName = await getSnapshotFileName(v8Version, startupScript);

	// Create the C++ directory we'll be generating the snapshot header file to.
	const cppOutputDirPath = path.join(__dirname, '..', 'runtime', 'v8', 'generated');
	const v8SnapshotHeaderFilePath = path.join(cppOutputDirPath, 'V8Snapshots.h');
	await fs.ensureDir(cppOutputDirPath);

	if (isLinux) {
		// Generate snapshots locally.
		const blobs = await generateSnapshotBlobs(startupScript);
		const header = await util.promisify(ejs.renderFile)(SNAPSHOT_TEMPLATE_PATH, { blobs }, {});
		await fs.writeFile(v8SnapshotHeaderFilePath, header);
		console.log('Generated snapshot header.');

		// Leave a copy under its published name, for CI to publish to macOS and Windows builds.
		await fs.emptyDir(SNAPSHOT_PUBLISH_DIR);
		if (isCompleteSnapshotHeader(header)) {
			await fs.writeFile(path.join(SNAPSHOT_PUBLISH_DIR, snapshotFileName), header);
		}
		return;
	}

	// V8's "mksnapshot" tool only runs on Linux. Use the snapshot a Linux build published for this JS, if there is one.
	const published = await fetchPublishedSnapshot(snapshotFileName);
	if (published.header) {
		await fs.writeFile(v8SnapshotHeaderFilePath, published.header);
		console.log('Generated snapshot header from the published V8 snapshot.');
		return;
	}

	if (snapshotsRequired) {
		throw new Error(`${published.reason} Set TI_SDK_BUILD_REQUIRES_V8_SNAPSHOTS=0 to build without a snapshot.`);
	}

	// Generate an empty C++ header. Allows build to succeed and app will load "ti.main.js" normally instead.
	// Note: The C++ build will fail if file is missing. This is because it is #included in our code.
	console.warn(`${published.reason} Building without a V8 snapshot, so apps built with this SDK load "ti.main.js" at startup instead.`);
	await fs.writeFile(v8SnapshotHeaderFilePath, '// No V8 snapshot is available for this build. See build log.\n');
}

/**
 * Checks if the V8 library referenced by the "titanium_mobile/android/package.json" file is installed.
 * If not, then this function will automatically download/install it. Function will do nothing if already installed.
 */
async function updateLibrary() {
	// Fetch info about the V8 library we should be building with.
	// This info is stored in our "package.json" under "titanium_mobile/android" folder.
	const packageJsonData = await loadPackageJson();
	const v8TargetVersion = packageJsonData.v8.version;
	const v8TargetMode = packageJsonData.v8.mode;
	const integrity = packageJsonData.v8.integrity;
	const v8ArchiveFileName = `libv8-${v8TargetVersion}-${v8TargetMode}.tar.bz2`;
	const installedLibV8DirPath = path.join(
		__dirname, '../../dist/android/libv8', v8TargetVersion, v8TargetMode);

	// Download V8 archive (downloads to temp dir, which helps CI server avoid re-downloading between builds generally)
	const downloadUrl = `https://github.com/tidev/v8_titanium/releases/download/v${v8TargetVersion}/${v8ArchiveFileName}`;
	// FIXME: Can we skip the download if the ultimate destination exists?!
	const downloadedTarball = await BuildUtils.downloadURL(downloadUrl, integrity, { progress: false });
	let tmpExtractDir = BuildUtils.cachedDownloadPath(downloadUrl); // store alongside the place we store the tar.bz2, just drop the extension
	tmpExtractDir = tmpExtractDir.substring(0, tmpExtractDir.length - '.tar.bz2'.length); // drop .tar.bz2
	// Now extract to tmp dir and "cache" it for later builds
	await BuildUtils.cacheExtract(downloadedTarball, integrity, tmpExtractDir, async function (inFile, outDir) {
		// Extract the downloaded V8 archive's files.
		console.log(`Decompressing downloaded V8 file: ${inFile}`);
		const untarCommandLine
			= quotePath(path.join(__dirname, '..', isWindows ? 'gradlew.bat' : 'gradlew'))
			+ ' -p ' + quotePath(path.join(__dirname, '..'))
			+ ' -Pcompression=bzip2'
			+ ' -Psrc=' + quotePath(inFile)
			+ ' -Pdest=' + quotePath(outDir);
		return exec(untarCommandLine);
	});
	// Now copy from tmp dir to ultimate destination
	return fs.copy(tmpExtractDir, installedLibV8DirPath);
}

if (import.meta.url.startsWith('file:') && process.argv[1] === fileURLToPath(import.meta.url)) {
	if (process.argv[2] === 'create-snapshot') {
		/**
		 * Does a transpile/polyfill/rollup of our "titanium_mobile/common/Resources" JS files.
		 * Will then generate a C++ header file providing a V8 snapshot of the rolled-up JS for fast startup times.
		 *
		 * Will exit the process when the async operation ends. Intended to be called from the command line.
		 */
		createSnapshot().catch(err => {
			console.error(err);
			process.exit(1);
		});
	} else if (process.argv[2] === 'update-library') {
		/**
		* Checks if the V8 library referenced by the "titanium_mobile/android/package.json" file is installed.
		* If not, then this function will automatically download/install it. Function will do nothing if alredy installed.
		*
		* Will exit the process when the async operation ends. Intended to be called from the command line.
		*/
		updateLibrary().catch(err => {
			console.error(err);
			process.exit(1);
		});
	}
}

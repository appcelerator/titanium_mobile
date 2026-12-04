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
import fs from 'fs-extra';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const exec = util.promisify(child_process.exec);
const execFile = util.promisify(child_process.execFile);

// Determine if we're running on a Windows machine.
const isWindows = process.platform === 'win32';
const isLinux = process.platform === 'linux';

// Set by the SDK build scripts in "build/". When '1', a missing V8 snapshot fails the build.
const snapshotsRequired = process.env.TI_SDK_BUILD_REQUIRES_V8_SNAPSHOTS === '1';

// Generates snapshot headers for builds on macOS and Windows. Source: https://github.com/tidev/v8-snapshot-www
const SNAPSHOT_SERVER_URL = 'https://v8-snapshot.titaniumsdk.com/gen';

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
 * Async loads the "android/package.json" file and returns it as a dictionary.
 * @returns {Promise<Object>} Dictionary of the parsed JSON file if loaded successfully.
 */
async function loadPackageJson() {
	return fs.readJson('../package.json');
}

/**
 * Generate snapshots locally. V8's "mksnapshot" tool is a Linux executable, so this only runs on Linux.
 * @param {String} v8SnapshotHeaderFilePath The path to save generated snapshot header.
 * @param {String} rollupFileContent Javascript content to store in snapshot.
 */
async function generateSnapshot(v8SnapshotHeaderFilePath, rollupFileContent) {
	const distTmpPath = path.join(__dirname, '..', '..', 'dist', 'tmp');
	const startupPath = path.join(distTmpPath, 'startup.js');

	// Create startup.js
	await fs.ensureDir(distTmpPath);
	await fs.writeFile(startupPath, `this._startSnapshot = global => { ${rollupFileContent} };`);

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
			blobs[arch] = Buffer.from(await fs.readFile(blobPath, 'binary'), 'binary');
			console.log(`Generated ${arch} snapshot blob.`);
		}

		// Delete snapshot blob.
		await fs.remove(blobPath);
	}

	// An architecture without a blob would ship without a snapshot, so fail if snapshots are required.
	const missingArchs = archs.filter(arch => !blobs[arch]);
	if (missingArchs.length > 0) {
		const message = `Failed to generate V8 snapshot blob for ${missingArchs.join(', ')}`;
		if (snapshotsRequired) {
			throw new Error(message);
		}
		console.warn(`${message}, skipping...`);
	}

	// Generate 'V8Snapshots.h' from template
	const template = await util.promisify(ejs.renderFile)('V8Snapshots.h.ejs', { blobs }, {});
	await fs.writeFile(v8SnapshotHeaderFilePath, template);

	console.log('Generated snapshot header.');
}

/**
 * Does a transpile/polyfill/rollup of our "common/Resources" JS files.
 * Will then generate a C++ header file providing a V8 snapshot of the rolled-up JS for fast startup times.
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

	// Create the C++ directory we'll be generating the snapshot header file to.
	const cppOutputDirPath = path.join(__dirname, '..', 'runtime', 'v8', 'generated');
	const v8SnapshotHeaderFilePath = path.join(cppOutputDirPath, 'V8Snapshots.h');
	await fs.ensureDir(cppOutputDirPath);

	if (isLinux) {
		// Generate snapshots locally.
		await generateSnapshot(v8SnapshotHeaderFilePath, rollupFileContent);
		return;
	}

	// V8's "mksnapshot" tool only runs on Linux, so ask the snapshot server to generate the header.
	const header = await requestSnapshot(rollupFileContent);
	if (header) {
		await fs.writeFile(v8SnapshotHeaderFilePath, header);
		return;
	}

	if (snapshotsRequired) {
		throw new Error(`Could not get V8 snapshots from ${SNAPSHOT_SERVER_URL}. Build on Linux, or set TI_SDK_BUILD_REQUIRES_V8_SNAPSHOTS=0 to build without them.`);
	}

	// Generate an empty C++ header. Allows build to succeed and app will load "ti.main.js" normally instead.
	// Note: The C++ build will fail if file is missing. This is because it is #included in our code.
	console.warn('Building without V8 snapshots. The SDK works the same, and apps built with it load "ti.main.js" at startup instead.');
	await fs.writeFile(v8SnapshotHeaderFilePath, '// V8 snapshots were not generated. See build log.\n');
}

/**
 * Asks the snapshot server to generate a "V8Snapshots.h" header for the given startup script.
 * Used on macOS and Windows, where V8's "mksnapshot" tool can't run.
 * @param {String} rollupFileContent Javascript content to store in snapshot.
 * @returns {Promise<String|null>} The header's content, or null if the server could not provide one.
 */
async function requestSnapshot(rollupFileContent) {
	const packageJsonData = await loadPackageJson();
	const requestBody = JSON.stringify({
		v8: packageJsonData.v8.version,
		script: rollupFileContent
	});

	const MAX_ATTEMPTS = 20; // Gives up after about two minutes of the server reporting it's still busy.
	try {
		console.log(`Requesting V8 snapshot from ${SNAPSHOT_SERVER_URL}...`);
		for (let attempt = 1; attempt <= MAX_ATTEMPTS; attempt++) {
			const response = await fetch(SNAPSHOT_SERVER_URL, {
				method: 'POST',
				headers: { 'Content-Type': 'application/json' },
				body: requestBody,
				signal: AbortSignal.timeout(60 * 1000)
			});

			if (response.status === 200) {
				console.log('Received V8 snapshot.');
				return await response.text();
			}

			if (response.status !== 202) {
				console.warn(`Snapshot server responded with HTTP ${response.status}.`);
				return null;
			}

			// Snapshot server is still building. We need to retry later.
			console.log('Waiting for snapshot generation...');
			await new Promise(resolve => setTimeout(resolve, 6000));
		}
		console.warn('Snapshot server did not finish in time.');
	} catch (err) {
		console.warn(`Failed to request V8 snapshot: ${err.message}`);
	}
	return null;
}

/**
 * Checks if the V8 library referenced by the "android/package.json" file is installed.
 * If not, then this function will automatically download/install it. Function will do nothing if already installed.
 */
async function updateLibrary() {
	// Fetch info about the V8 library we should be building with.
	// This info is stored in our "package.json" under the "android" folder.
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
		 * Does a transpile/polyfill/rollup of our "common/Resources" JS files.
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
		* Checks if the V8 library referenced by the "android/package.json" file is installed.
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

/**
 * Titanium SDK
 * Copyright TiDev, Inc. 04/07/2022-Present
 * Licensed under the terms of the Apache Public License.
 * Please see the LICENSE included with this distribution for details.
 */

import { AndroidBuilder } from '../../build/lib/android.js';
import { Builder } from '../../build/lib/builder.js';
import * as BuildUtils from '../../build/lib/utils.js';
import { installSnapshotTools, isEmulationSupported, runMksnapshots } from '../../build/lib/v8-snapshot-emulation.js';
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
 * Runs the Linux "mksnapshot" executable of the given architecture natively. Linux hosts only.
 * @param {String} mksnapshotPath Path to the "mksnapshot" executable.
 * @param {String} embeddedPath Path to the V8 library's "embedded.S". Regenerated in place if it exists.
 * @param {String} startupPath Path to the script to embed in the snapshot.
 * @param {String} blobPath Where to write the snapshot blob. Deleted again afterwards.
 * @returns {Promise<Buffer|null>} The snapshot blob, or null if "mksnapshot" failed.
 */
async function generateNativeBlob(mksnapshotPath, embeddedPath, startupPath, blobPath) {
	// Delete existing snapshot blob.
	await fs.remove(blobPath);

	const args = [
		'--startup_blob=' + blobPath,
		startupPath
	];

	// Include embedded blob.
	if (await fs.exists(embeddedPath)) {
		args.unshift(
			'--turbo_instruction_scheduling',
			'--embedded_src=' + embeddedPath,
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
	let blob = null;
	if (await fs.exists(blobPath)) {
		blob = await fs.readFile(blobPath);
	}

	// Delete snapshot blob.
	await fs.remove(blobPath);
	return blob;
}

/**
 * Runs the Linux "mksnapshot" executables of the given architectures under emulation, all in one emulated Linux
 * guest. Used on non-Linux hosts.
 * @param {String} toolsDir Path to the extracted snapshot tools bundle.
 * @param {String[]} archs The V8 architectures, as named by the V8 library's "libs" sub-directories.
 * @param {String} v8LibDirectory Path to the V8 library's "libs" directory holding one directory per architecture.
 * @param {String} startupPath Path to the script to embed in the snapshots.
 * @param {String} outputDir Scratch directory for the emulator's output files. Deleted afterwards.
 * @returns {Promise<Object<String, Buffer>>} The snapshot blobs by architecture. Throws if emulation failed or
 *   produced an untrustworthy result for any of them.
 */
async function generateEmulatedBlobs(toolsDir, archs, v8LibDirectory, startupPath, outputDir) {
	const jobs = [];
	for (const arch of archs) {
		const embeddedPath = path.join(v8LibDirectory, arch, 'embedded.S');
		if (!await fs.exists(embeddedPath)) {
			throw new Error(`Cannot verify emulated snapshot for ${arch}: "${embeddedPath}" is missing from the V8 library.`);
		}
		jobs.push({
			arch,
			mksnapshotPath: path.join(v8LibDirectory, arch, 'mksnapshot'),
			outputDir: path.join(outputDir, arch),
			embeddedPath
		});
	}

	const outputs = await runMksnapshots({
		toolsDir,
		startupJsPath: startupPath,
		jobs,
		log: line => console.log(line)
	});

	// The embedded builtins do not depend on the startup script, so "mksnapshot" must reproduce the V8 library's
	// "embedded.S" byte for byte. Anything else means the emulator ran the compiler incorrectly, and V8 would load
	// such a blob without noticing, so refuse it.
	const blobs = {};
	for (const job of jobs) {
		const [ generated, shipped ] = await Promise.all([ fs.readFile(outputs[job.arch].embeddedSrcPath), fs.readFile(job.embeddedPath) ]);
		if (!generated.equals(shipped)) {
			throw new Error(`Emulated mksnapshot for ${job.arch} produced an "embedded.S" that differs from the V8 library's. Not using its snapshot.`);
		}
		blobs[job.arch] = await fs.readFile(outputs[job.arch].blobPath);
	}
	await fs.remove(outputDir);
	return blobs;
}

/**
 * Generate snapshots locally.
 * On Linux the V8 library's Linux "mksnapshot" executables run directly. On other supported hosts they run
 * under emulation (see "build/lib/v8-snapshot-emulation.js").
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

	// Fetch the emulator and its assets (kernel, glibc) when we cannot run the Linux executables directly.
	let toolsDir = null;
	if (!isLinux) {
		if (!packageJsonData.v8SnapshotTools) {
			throw new Error('"v8SnapshotTools" is missing from android/package.json; cannot emulate mksnapshot on this host.');
		}
		toolsDir = await installSnapshotTools(packageJsonData.v8SnapshotTools);
	}

	let blobs = {};
	if (toolsDir) {
		// One emulated guest runs all of them, one after the other.
		blobs = await generateEmulatedBlobs(toolsDir, archs, v8LibDirectory, startupPath, path.join(distTmpPath, 'snapshot'));
		for (const arch of archs) {
			console.log(`Generated ${arch} snapshot blob.`);
		}
	} else {
		for (const arch of archs) {
			console.log(`Generating snapshot blob for ${arch}...`);
			const mksnapshotPath = path.join(v8LibDirectory, arch, 'mksnapshot');
			const embeddedPath = path.join(v8LibDirectory, arch, 'embedded.S');
			const blob = await generateNativeBlob(mksnapshotPath, embeddedPath, startupPath, path.join(v8LibDirectory, arch, 'blob.bin'));
			if (blob) {
				blobs[arch] = blob;
				console.log(`Generated ${arch} snapshot blob.`);
			}
		}
	}

	// Generate 'V8Snapshots.h' from template
	const template = await util.promisify(ejs.renderFile)('V8Snapshots.h.ejs', { blobs }, {});
	await fs.writeFile(v8SnapshotHeaderFilePath, template);

	console.log('Generated snapshot header.');
}

/**
 * Does a transpile/polyfill/rollup of our "titanium_mobile/common/Resources" JS files.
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

	let wasSuccessful = false;
	if (isLinux || isEmulationSupported()) {

		// Generate snapshots locally.
		try {
			await generateSnapshot(v8SnapshotHeaderFilePath, rollupFileContent);
			wasSuccessful = true;
		} catch (err) {
			console.error(`Failed to generate snapshot: ${err}`);
		}
	} else {

		// Hosts we cannot emulate on: request our server to create the snapshot header file.
		console.warn('Local V8 snapshot generation is not supported on this host, requesting it from the snapshot server...');
		try {
			// Post rolled-up "ti.main" script to server and obtain the V8Snapshot.h as a response.
			console.log('Attempting to request snapshot...');
			const snapshotUrl = 'https://v8-snapshot.titaniumsdk.com/gen';
			const packageJsonData = await loadPackageJson();
			const requestBody = JSON.stringify({
				v8: packageJsonData.v8.version,
				script: rollupFileContent
			});

			const MAX_ATTEMPTS = 20; // Time-out after two minutes.
			let attempts;
			for (attempts = 1; attempts <= MAX_ATTEMPTS; attempts++) {
				const response = await fetch(snapshotUrl, {
					method: 'POST',
					headers: { 'Content-Type': 'application/json' },
					body: requestBody,
					signal: AbortSignal.timeout(60 * 1000 * 5)
				});

				if (response.status === 200) {
					console.log('Writing snapshot...');
					await fs.writeFile(v8SnapshotHeaderFilePath, await response.text());
					wasSuccessful = true;
					break;
				} else if (response.status === 202) {

					// Snapshot server is still building. We need to retry later.
					console.log('Waiting for snapshot generation...');
					await new Promise(resolve => setTimeout(resolve, 6000));
				} else {
					// Give up if received an unexpected response.
					console.error('Could not generate snapshot, skipping...');
					break;
				}
			}
			if (attempts > MAX_ATTEMPTS) {
				console.error('Max retries exceeded fetching snapshot from server, skipping...');
			}
		} catch (err) {
			console.error(`Failed to request snapshot: ${err}`);
		}
	}

	// Do the following if we've failed to generate snapshot header file above.
	// Note: The C++ build will fail if file is missing. This is because it is #included in our code.
	if (!wasSuccessful) {

		// Trigger a build failure if snapshots are required. The "titanium_mobile/build" SDK build scripts set this.
		if (process.env.TI_SDK_BUILD_REQUIRES_V8_SNAPSHOTS === '1') {
			process.exit(1);
		}

		// Generate an empty C++ header. Allows build to succeed and app will load "ti.main.js" normally instead.
		await fs.writeFile(v8SnapshotHeaderFilePath, '// Failed to generate V8 snapshots. See build log.');
	}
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

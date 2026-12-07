/**
 * Titanium SDK
 * Copyright TiDev, Inc. 04/07/2022-Present
 * Licensed under the terms of the Apache Public License.
 * Please see the LICENSE included with this distribution for details.
 */

import { AndroidBuilder } from '../../build/lib/android.js';
import { Builder } from '../../build/lib/builder.js';
import * as BuildUtils from '../../build/lib/utils.js';
import { detectDocker, runMksnapshot as runMksnapshotInDocker } from '../../build/lib/v8-snapshot-docker.js';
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
 * Runs the Linux "mksnapshot" executable of the given architecture in a Docker container. Used on non-Linux hosts.
 * @param {String} image The Docker image to run it in.
 * @param {String} arch The V8 architecture, which is also the folder name under v8LibDirectory.
 * @param {String} v8LibDirectory The V8 library's "libs" directory.
 * @param {String} workDirectory Scratch directory holding "startup.js"; receives the container's output files.
 * @returns {Promise<Buffer>} The snapshot blob. Throws if the run failed or produced an untrustworthy result.
 */
async function generateDockerBlob(image, arch, v8LibDirectory, workDirectory) {
	const embeddedPath = path.join(v8LibDirectory, arch, 'embedded.S');
	if (!await fs.exists(embeddedPath)) {
		throw new Error(`Cannot verify the snapshot for ${arch}: "${embeddedPath}" is missing from the V8 library.`);
	}

	const outputs = await runMksnapshotInDocker({
		image,
		arch,
		v8LibDirectory,
		workDirectory,
		log: line => console.log(`[${arch}] ${line}`)
	});

	// The embedded builtins do not depend on the startup script, so "mksnapshot" must reproduce the V8 library's
	// "embedded.S" byte for byte. Anything else means the container ran the compiler incorrectly (an emulation
	// bug, for instance), and V8 would load such a blob without noticing, so refuse it.
	const [ generated, shipped ] = await Promise.all([ fs.readFile(outputs.embeddedSrcPath), fs.readFile(embeddedPath) ]);
	if (!generated.equals(shipped)) {
		throw new Error(`mksnapshot for ${arch} produced an "embedded.S" that differs from the V8 library's. Not using its snapshot.`);
	}

	const blob = await fs.readFile(outputs.blobPath);
	await fs.remove(path.join(workDirectory, arch));
	return blob;
}

/**
 * Generate snapshots locally.
 * On Linux the V8 library's Linux "mksnapshot" executables run directly. On other hosts they run in Docker
 * containers (see "build/lib/v8-snapshot-docker.js"); the caller has checked that Docker is available.
 * @param {String} v8SnapshotHeaderFilePath The path to save generated snapshot header.
 * @param {String} rollupFileContent Javascript content to store in snapshot.
 */
async function generateSnapshot(v8SnapshotHeaderFilePath, rollupFileContent) {
	const distTmpPath = path.join(__dirname, '..', '..', 'dist', 'tmp');
	const workDirectory = path.join(distTmpPath, 'snapshot');
	const startupPath = path.join(isLinux ? distTmpPath : workDirectory, 'startup.js');

	// Create startup.js
	await fs.ensureDir(path.dirname(startupPath));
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

	const blobs = {};
	const generateBlob = async (arch) => {
		console.log(`Generating snapshot blob for ${arch}...`);
		const blob = isLinux
			? await generateNativeBlob(
				path.join(v8LibDirectory, arch, 'mksnapshot'),
				path.join(v8LibDirectory, arch, 'embedded.S'),
				startupPath,
				path.join(v8LibDirectory, arch, 'blob.bin'))
			: await generateDockerBlob(dockerImage(packageJsonData), arch, v8LibDirectory, workDirectory);
		if (blob) {
			blobs[arch] = blob;
			console.log(`Generated ${arch} snapshot blob.`);
		}
	};

	// Generate snapshots. Containers run side by side; the native path keeps the original one-at-a-time order.
	if (isLinux) {
		for (const arch of archs) {
			await generateBlob(arch);
		}
	} else {
		await Promise.all(archs.map(generateBlob));
	}

	// Generate 'V8Snapshots.h' from template
	const template = await util.promisify(ejs.renderFile)('V8Snapshots.h.ejs', { blobs }, {});
	await fs.writeFile(v8SnapshotHeaderFilePath, template);

	console.log('Generated snapshot header.');
}

/**
 * @param {Object} packageJsonData The parsed "titanium_mobile/android/package.json".
 * @returns {String} The Docker image to run "mksnapshot" in. Override with TI_V8_SNAPSHOT_DOCKER_IMAGE.
 */
function dockerImage(packageJsonData) {
	const image = process.env.TI_V8_SNAPSHOT_DOCKER_IMAGE || (packageJsonData.v8SnapshotDocker && packageJsonData.v8SnapshotDocker.image);
	if (!image) {
		throw new Error('"v8SnapshotDocker.image" is missing from android/package.json.');
	}
	return image;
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

	// Linux runs the V8 library's Linux "mksnapshot" executables directly. Every other host needs Docker for them.
	// Without Docker the SDK is still built, but its apps load "ti.main.js" from the assets on every launch
	// instead of starting from the snapshot, so say so loudly.
	if (!isLinux) {
		const docker = await detectDocker();
		if (!docker.available) {
			const line = '='.repeat(100);
			console.warn([
				line,
				'WARNING: V8 snapshots are not generated on this machine because ' + docker.reason + '.',
				'The SDK is built without snapshot support, which makes apps start noticeably slower.',
				'Install Docker (Docker Desktop, Colima or Podman) and build again to get snapshot support on ' + process.platform + '.',
				line
			].join('\n'));
			await fs.writeFile(v8SnapshotHeaderFilePath, '// No V8 snapshot is available for this build: Docker was not available. See build log.');
			return;
		}
	}

	// Generate snapshots locally.
	let wasSuccessful = false;
	try {
		await generateSnapshot(v8SnapshotHeaderFilePath, rollupFileContent);
		wasSuccessful = true;
	} catch (err) {
		console.error(`Failed to generate snapshot: ${err}`);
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

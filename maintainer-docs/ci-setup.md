# CI Setup

Titanium uses GitHub Actions as its CI solution. The different workflows can be found under the `./github/workflows` folder.

## CI Workflows

### Backport

This workflow is to backport pull requests onto specific branches at the request of a contributor.

To use this workflow:

1. Label the pull request with required label, for example if requesting a backport to `10_0_X`, then label with `backport 10_0_X`. This can be done before or after merging
2. Once the pull request has been merged (or on applying the label if already merged), the action will run automatically.
3. If the backport is successful then a PR will be created and the label removed. If the backport fails, then the `backport <branch> failed` label will be applied and a comment added with a link to the failed run and the steps to perform the backport yourself.

This workflow requires a user that has a copy of the repository and ability to create a PR to the repo. This requirement could probably be removed.

It also requires that an admin has created the required `backport <branch>` label.

### Build

This is the main workflow, it will run for branches and pull requests. It will use the common `build-android` and `build-ios` actions to build the SDK, and then the common `package` action to package up the SDK.

This is ran automatically on pull requests and on pushes to branches. There is no way to (and no need to) trigger this outside of those actions.

On pushes it also publishes the Android V8 snapshot, see below.

This has no requirements.

#### Android V8 snapshot

The Android runtime embeds a V8 snapshot of the SDK's startup JavaScript (`ti.main.js`, rolled up from `common/Resources`). V8's `mksnapshot` tool, which creates it, only runs on Linux, so SDK builds on macOS and Windows cannot generate one.

Instead, the `android` job uploads the `V8Snapshots.h` header it generated as the `v8-snapshot` artifact, and on pushes the `publish-v8-snapshot` job adds it to the [`android-v8-snapshots`](https://github.com/tidev/titanium-sdk/releases/tag/android-v8-snapshots) release. That release is not an SDK release, it only holds these headers. The job creates it if it does not exist.

The header's file name contains the V8 version and a hash of the header template and the startup script. A build on macOS or Windows computes the same name and downloads that file (`android/titanium/libv8-services.js`). If there is none, because the JS was changed locally or the change has not reached `main` or a release branch yet, the build prints a warning and produces an SDK without a snapshot, which loads `ti.main.js` normally. Set `TI_SDK_BUILD_REQUIRES_V8_SNAPSHOTS=1` to fail the build instead.

For the name to stay the same between builds, the rolled-up `ti.main.js` must not contain values that differ per build. That is why `Ti.version`, `Ti.buildHash` and `Ti.buildDate` are not inlined into it (`babelOptions()` in `build/lib/android.js`).

A fork can publish to its own release and point its builds at it with `TI_SDK_V8_SNAPSHOT_URL`, the URL of the directory the headers are downloaded from.

### Docs

This validates the documentation contained in `apidoc` using the `tdoc` tooling.

This is ran automatically on pull requests and on pushes to branches. There is no way to (and no need to) trigger this outside of those actions.

On pushes it also publishes the Android V8 snapshot, see below.

This has no requirements.

#### Android V8 snapshot

The Android runtime embeds a V8 snapshot of the SDK's startup JavaScript (`ti.main.js`, rolled up from `common/Resources`). V8's `mksnapshot` tool, which creates it, only runs on Linux, so SDK builds on macOS and Windows cannot generate one.

Instead, the `android` job uploads the `V8Snapshots.h` header it generated as the `v8-snapshot` artifact, and on pushes the `publish-v8-snapshot` job adds it to the [`android-v8-snapshots`](https://github.com/tidev/titanium-sdk/releases/tag/android-v8-snapshots) release. That release is not an SDK release, it only holds these headers. The job creates it if it does not exist.

The header's file name contains the V8 version and a hash of the header template and the startup script. A build on macOS or Windows computes the same name and downloads that file (`android/titanium/libv8-services.js`). If there is none, because the JS was changed locally or the change has not reached `main` or a release branch yet, the build prints a warning and produces an SDK without a snapshot, which loads `ti.main.js` normally. Set `TI_SDK_BUILD_REQUIRES_V8_SNAPSHOTS=1` to fail the build instead.

For the name to stay the same between builds, the rolled-up `ti.main.js` must not contain values that differ per build. That is why `Ti.version`, `Ti.buildHash` and `Ti.buildDate` are not inlined into it (`babelOptions()` in `build/lib/android.js`).

A fork can publish to its own release and point its builds at it with `TI_SDK_V8_SNAPSHOT_URL`, the URL of the directory the headers are downloaded from.

### Release

This is the release workflow that will automatically build and create a new release on the repository. Before running this step you have completed all the required steps in the [release guide](./releasing-the-sdk.md)

1. Navigate to the [workflow page](https://github.com/tidev/titanium-sdk/actions/workflows/release.yml)
2. Click `Run workflow`
   * Leave `Use workflow from` as the default
   * Enter the branch to release from
   * Enter the release type
3. Wait for the build to run to the `Release` step
4. Ask someone else to approve the release on the run page

The job will perform the following:

1. Validate that the requested release does not exist
2. Build the Android and iOS portions of the SDK
3. Package the Android and iOS artifacts into a SDK zip for Linux, MacOS, and Windows
4. Create a tag, create a release with the SDK zips, bump the patch version and push back to the repository.

This requires a GitHub token to perform the required actions, this token is automatically provided to the workflow however so it does not need setting up.

It also requires a [environment](https://docs.github.com/en/actions/deployment/targeting-different-environments/using-environments-for-deployment) to be created named `Release`, this environment should have `Required Reviewers` set with the release team.

## Shared Actions

To avoid repeating the same steps, the workflows uses [composite actions](https://docs.github.com/en/actions/creating-actions/creating-a-composite-action) for the SDK build and packaging steps. To use these, you must first checkout the repository.

### Build Android

This installs all dependencies, lints the Java source, runs the Android build, and uploads the output as an artifact to be used later.

To use this action you must provide a `node-version` and `java-version` input.

For example:

```yml
      - name: Android build
        uses: ./.github/actions/build-android
        with:
          node-version: '24'
          java-version: '11'
```

### Build iOS

This installs all dependencies, lints the Java source, runs the Android build, and uploads the output as an artifact to be used later.

To use this action you must provide a `node-version` input.

For example:

```yml
      - name: iOS build
        uses: ./.github/actions/build-ios
        with:
          node-version: '24'
```

### Package

This retrieves the artifacts produced by the `build-android` and `build-ios` actions and then produces SDK zips for Linux, MacOS, and Windows.

To use this action you must provide `node-version`, `java-version`, and `vtag` inputs.

For example:

```yml
    - name: Package
      uses: ./.github/actions/package
      with:
        node-version: '24'
        java-version: '11'
        vtag: ${{ env.vtag }}
```

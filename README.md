# FloatPrompter

A native macOS teleprompter that sits under the camera. Click the chevron to fold it into a pill or expand it while reading. The script and pace are saved on your Mac.

## Start a take

1. On an Apple silicon Mac running macOS 15 or later, unzip the download, move FloatPrompter.app to Applications, and open it. The prebuilt app is ad-hoc signed. If macOS blocks it, you can build the included source locally with the commands below.
2. Click the pencil, paste your script, and set your reading speed. Enable the microphone here if you want narration. Click Done.
3. Click the record circle to capture the primary display. Grant screen recording access when macOS asks. If macOS requests a relaunch, reopen the app and start the take again. Wait for the red indicator, then press Play. Use the arrows to move between cues.
4. Click Stop. Once the MP4 finishes writing, Finder selects it in ~/Movies/FloatPrompter.

The built-in recorder uses a ScreenCaptureKit display filter that excludes FloatPrompter's application windows, including the editor. Recording stops at setup if the app cannot identify itself for exclusion. Other recorders control their own filters. For those, capture a specific presentation window or configure an app exclusion and verify a short take.

## Build from source

On macOS 15 or later, install Xcode Command Line Tools with a macOS 15 or newer SDK. From this folder run:

```sh
bash build.sh
open "build/FloatPrompter.app"
```

The build targets your Mac's CPU architecture. It produces a local ad-hoc signed app and build/FloatPrompter-macOS.zip. For GitHub, upload the contents of this source folder to the repository and attach the generated zip to a release. For broad public distribution, use Developer ID signing and Apple notarization before releasing.

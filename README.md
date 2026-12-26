# StitchCap

StitchCap is an iOS screenshot stitching app. It finds the newest nearby batch of
screenshots with matching dimensions, aligns their overlapping content, and
exports one full-resolution image. Manual multi-selection is available when a
batch needs correction. Batch thumbnails and completed stitches open a full-screen
zoomable preview. Completed stitches stay in the app's local history.

## Requirements

- iOS 26 or later
- XcodeGen (`xcodegen generate`) to create the Xcode project

All screenshot matching and stitching runs on device. Photo library access is
used to detect recent screenshots and to save an exported image when requested.

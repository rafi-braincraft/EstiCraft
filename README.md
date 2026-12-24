# EstiCraft

A photo and video editor for iPhone. Edits are stored as recipes beside the original, so nothing is ever overwritten, and all processing runs on the phone.

- **Photos**: 30 looks, 12 cameras, 9 relighting scenes, effects, adjustments, face retouching, captions, crop and heal
- **Collages**: templates, cut-outs, stickers and seamless carousels of up to 20 slides
- **Video**: trim, split, speed, looks, moving photos, stacked and photobooth layouts, music, export up to 4K at 60 frames a second
- **Studio**: copy and paste edits, presets, saving many at once, and Best shots, which picks the keepers among similar photos

iOS 17 or later, iPhone, portrait. There are no third-party packages.

## Run it

Open `EstiCraft.xcodeproj` in Xcode and run the `EstiCraft` scheme. The scheme uses `Config/EstiCraft.storekit`, so subscriptions work in the simulator. Debug builds also have an "Unlock Pro" switch in Settings.

## Before you ship

| What | Where |
| --- | --- |
| Bundle identifier (still Xcode's placeholder) | Target settings |
| Privacy policy address and support email | `EstiCraft/App/AppConfig.swift` |
| Product ids, prices and trial | `AppConfig.swift`, App Store Connect, `Config/EstiCraft.storekit` |
| Optional server for new looks and templates | `AppConfig.contentURL` |

## How it is built

| Folder | Holds |
| --- | --- |
| `Engine` | Rendering with Core Image and Metal, Vision analysis, heal, the video compositor. No UI. |
| `Data` | SwiftData projects, files, saving, StoreKit, settings |
| `Features` | Screens, one folder each |
| `Resources` | Tools, looks, templates, onboarding and news as JSON |

A new look, tool option or template is an entry in a JSON file. If `AppConfig.contentURL` points to a folder with newer copies of those files, the app picks them up at the next launch.

Three rules for anyone changing the rendering: give a kernel the full image and crop its result afterwards, declare kernel inputs as `float`, never `half`, and make wide blurs with `soft` or `reduced`, because a full-size blur of a 48-megapixel photo runs out of GPU memory.

## Tests

```sh
xcodebuild test -project EstiCraft.xcodeproj -scheme EstiCraft -destination 'platform=iOS Simulator,name=iPhone 16e'
```

`ContactSheets` and `TemplateSheets` draw every look, tool and template for checking by eye. They run when `TEST_RUNNER_SHEETS` names a folder. The UI tests keep their screenshots in the test report.

`DeviceTests` run only on a real iPhone. They check face and subject detection, a 48-megapixel save, a repair and a 4K export at 60 frames per second. For meaningful times, run them in the Release configuration with `ENABLE_TESTABILITY=YES`.

All pictures in the app are drawn in code (`Engine/SampleArt.swift`), and every font ships with iOS.

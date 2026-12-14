# ServeScope — 網球發球練習室

An offline iPhone/iPad serve coach, extending [AI-serve-feedback](https://github.com/ChristianCadisch/AI-serve-feedback) with evidence rules and serve checkpoints from [Rate My Tennis](https://github.com/dukesky/rate-my-tennis-skill).

Import a video from Photos or Files, or record up to three minutes. Choose the racket hand and camera angle, then scroll through each readable serve with its notes, four evidence frames and bounded original-video replay at normal, half or quarter speed. Compare past sessions when the hand, camera angle and evidence quality match. The offline HTML report groups observations and timestamps by serve. The interface is Traditional Chinese. No account or analysis server is needed.

Open 真人對照 on a serve card to compare its phase with Jessica Pegula's serve video or Guillaume Rufin's available stills. Each side displays its camera view and racket hand. The phase guidance describes what to try in practice. The reference media plays offline and is distributed under CC BY-SA 4.0. See [source and attribution details](Resources/AthleteReferences/Attribution.txt).

## Analysis and limits

The original sample treated any raised right wrist as a serve and measured forearm inclination as an elbow angle. The active app now requires a temporal preparation → trophy → fast upward reach → follow-through cycle. Shoulder–elbow–wrist angles restore image aspect ratio before calculation. Missing/low-confidence joints and multi-person frames are unavailable, never zero-filled.

Reported measurements use the exact retained evidence frame. Side views allow approximate elbow/knee guidance; rear views omit those angles. Fewer than three readable serves produce individual observations, without recurring-fault claims. There is **no skill score, NTRP estimate, ball speed, placement or serve-in percentage**. Estimated contact is a reach heuristic, not observed ball/racket contact. No benchmark accuracy percentage is claimed.

The on-device heuristic adapts the upstream coaching method, not its Python/MediaPipe runtime or LLM report generation. Source: `dukesky/rate-my-tennis-skill` at `bc77498022dde6d7a3b1d42ffb4bf4f699884b54`, especially `SKILL.md`, `references/checkpoints.md` and `references/scoring.md`. Attribution is bundled in `Resources/ThirdPartyNotices.txt`. No MediaPipe weights are redistributed.

## Build

Requires Xcode, an iOS 16+ SDK and [XcodeGen 2.46.0](https://github.com/yonaskolb/XcodeGen/releases/tag/2.46.0). CI verifies that generator's release digest; newer generators can change the serialized scheme. App Store archives must use Apple's currently required SDK. This release was built using Xcode 27.2.

```sh
xcodegen generate
open ActionAndVision.xcodeproj
```

Choose the `ActionAndVision` scheme; the product is `ServeScope.app`, bundle `com.zenora.servescope`. `project.yml` owns the generated Xcode project. The older sample controllers, storyboards, models and sports portraits remain as source history, but are excluded from the app target and distribution.

## Verification

```sh
swift test
xcodebuild -project ActionAndVision.xcodeproj -scheme ActionAndVision -destination 'platform=iOS Simulator,name=iPhone 17' -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO test
```

`swift test` exercises geometry, handedness, temporal false positives, evidence gaps, serialization and a real AVFoundation → Vision blank-video negative on macOS. iOS tests cover media errors, storage/deletion/privacy cleanup and UI flows. Explicitly labelled synthetic report fixtures exist only in Debug with `--uitesting`; they are never accuracy evidence or App Store content.

The local iOS 27.2 simulator returned Vision error 9, `Missing weights path cnn_human_pose.espresso.weights`. Its test verifies a clear unsupported-environment error; macOS runs the actual Vision negative. **Physical-device recording, iOS inference and annotated real-serve acceptance are release gates**, separate from simulator UI and Mac pipeline tests. See [the release procedure](AppStore/RELEASE.md).

To inspect a real video through the production pipeline on macOS:

```sh
swiftc -parse-as-library Sources/ServeAnalysisCore/ServeAnalysis.swift Sources/ServeAnalysisCore/VideoAnalyzer.swift scripts/analyze-video.swift -o /tmp/servescope-analyze
/tmp/servescope-analyze /path/to/video.mov /tmp/serve-evidence right side
```

## Data and support

Sessions stay in the app's private Application Support directory and are excluded from cloud backup. Deleting a session removes its original, evidence, report and any app-held export. Sharing explicitly exports a report containing images; the recipient's copy is controlled by the user. Interrupted sessions are reclaimed on next launch. The app contains no tracking, ads or third-party analytics.

[Privacy policy](docs/privacy.html) · [Support](docs/support.html) · [Upstream Apple sample license](LICENSE/LICENSE.txt)

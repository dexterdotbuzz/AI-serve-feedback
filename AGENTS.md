# ServeScope development

Use `project.yml` as the Xcode project source. `xcodegen generate` must produce no uncommitted generated drift after a clean checkout. The `ActionAndVision` scheme builds the ServeScope product; legacy sample controllers/models are intentionally not compiled.

- Run `swift test` for analysis geometry and the real macOS AVFoundation/Vision negative. Run the `ActionAndVision` Xcode test scheme for iOS persistence and UI flows. CI uses the same commands in `.github/workflows/ios.yml`.
- Never substitute `(0,0)` or a fabricated number for an unavailable joint. Preserve input aspect ratio for geometry and exact evidence-frame timestamps for measurements. Gate: `swift test`.
- Reproduced on the local iOS 27.2 simulator: `VNDetectHumanBodyPoseRequest` fails with Vision code 9 / missing `cnn_human_pose.espresso.weights`. The iOS test explicitly verifies a clear environment error; this is not a successful on-device inference test. Physical-device acceptance remains required before App Store upload. See `AppStore/RELEASE.md`.
- Clear session originals/evidence/reports and app-held exports on deletion; clear owned picker copies on success/failure/cancellation. Preserve other valid history if one report is corrupt. Gate: `ServeScopeVideoTests`.
- `--uitesting` fixtures must remain under `#if DEBUG`, labelled synthetic, and absent from Release/App Store screenshots. Do not claim measured accuracy or real-traffic verification from fixtures.
- Keep signing secrets and raw per-task receipts outside the repository. Source release instructions and store metadata live under `AppStore/`; privacy/support content lives under `docs/`.

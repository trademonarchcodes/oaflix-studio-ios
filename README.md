# OAFLIX Studio iOS

Native SwiftUI first implementation of the OAFLIX Studio publisher/admin companion. Requires iOS 16+, Xcode 16+ and XcodeGen. Run `bash scripts/generate-project.sh`. The simulator workflow builds, tests and packages the app.

Implemented: exact OAFLIX Android launcher asset; launch intro; secure password/refresh/Keychain auth; active Studio role verification; creator/admin dashboard, draft submissions and supported content categories including course; native file picker and foreground Storage uploads; draft review submission; assigned moderator read-only review queue; super-admin approve/reject/schedule and publish/unpublish; private signed previews; administrator download, local play and explicit export; library; metadata edits; notification inbox; read-only learning catalog and creator analytics.

No production schema, policy or Android/website changes. No service-role keys. Downloads are private temporary review copies; rejection does not automatically purge media. No claim of full Android parity: background/resumable transfers, advanced admin/learning management, compression and editing, remote push, AI handoff and physical-device acceptance still require work.

For Appetize, set the repository Actions secret `APPETIZE_API_TOKEN` directly in GitHub (never paste a token into chat or source). The upload workflow uses the successful simulator artifact. Hosted simulator preview is not an App Store build.

# Senpapera — implementation plan

## Product goal

Build an Android-first, offline-first Paperless-ngx companion. The app must remain useful without a configured server or network connection. Paperless operations are opt-in and happen only after the user connects a server and taps **Sync** (or explicitly opens a remote item).

## Implementation status (updated 2026-03-19)

### Done in the first implementation pass

- [x] Replaced the starter counter/screen with a local-only, offline-ready document list.
- [x] Added SQLite persistence for local document/page metadata and edit state.
- [x] Integrated `flutter_doc_scanner` 0.0.21 for image-page capture.
- [x] Added direct Android SAF storage: scanner page content URIs are copied straight into `Documents/Senpapera/<document-id>/originals/`; SQLite stores their content URIs.
- [x] Added local title editing, page reordering, and non-destructive 90-degree rotation metadata; source scan images are unchanged.
- [x] Confirmed `flutter analyze`, `flutter test`, and Android debug APK build pass.
- [x] Installed and launched the debug APK on the attached Android 16 device; no startup exception was observed.
- [x] Physical scan smoke test passed on the attached Android device after fixing the app-private path check; the user confirmed capture and local storage now work.
- [x] Made `Documents/Senpapera` the primary store for page originals and edits (not a backup mirror); the app-private database stores document metadata and SAF content URIs.
- [x] Added a mandatory first-run SAF folder grant and migration of legacy app-private originals into the selected external folder.
- [x] Verified via ADB that legacy originals were migrated, private originals removed, and public manifests point to the external files.
- [x] Added an SQLite migration for persisted crop bounds; crop editor always starts from the original external image and reopens with the last applied crop rectangle.
- [x] Updated the installed Android build to read/write document bytes through SAF content URIs; migrated existing image files into the external folder and verified old private image copies are empty.
- [x] Bundled Indra OCR's detector, script router, and base/CJK/RTL/world recognizers from the pinned 1.2.0 model revision (about 26 MB), plus the OpenRAIL-M model license/notice.
- [x] Added CPU inference with `flutter_onnxruntime`, on-device line detection/script routing/CTC recognition, per-page OCR persistence, and OCR progress UI.
- [x] Added PDF generation with page images and an invisible selectable text layer; saves `document.pdf` directly in the external document folder.
- [x] Confirmed on the attached device that OCR produced page text and a PDF. Extracting the older PDF with pypdf returned 855 characters versus 1,051 in the OCR manifest; this exposed clipping from per-line PDF text boxes.
- [x] Replaced clipped per-line text boxes with an invisible full-page OCR text block and changed font sanitization to drop only unsupported glyphs, not entire lines.
- [x] Verified with pypdf that a long OCR string with punctuation is fully extractable from the PDF test fixture.
- [x] Rebuilt and reinstalled the fixed build on the attached Android device.
- [x] Added a one-time, version-keyed Indra license acknowledgement; it is not shown on every OCR run.
- [x] Added SAF storage-channel/manifest tests and crop-bounds JSON round-trip coverage.

### Not done yet

- [ ] Device-test a new scan written directly into Documents, SAF image viewing, crop/apply/reopen rectangle persistence, reset-to-original, and manifest updates.
- [ ] Add SQLite repository persistence/migration tests beyond the starter-screen widget test.
- [ ] Re-run OCR/PDF on the attached Android device after the latest text-layer fix; verify the full manifest OCR text is extractable and the PDF opens. The existing external PDF predates this fix (pypdf extracted 2,307 of 2,797 OCR characters). Automated integration-test execution is blocked because the Nix Flutter SDK package lacks its `integration_test/android` project; a manual tap is needed.
- [ ] Add OCR preprocessing/recognition tests, ONNX resource/performance tests, and crop/storage regression tests.
- [ ] Paperless connection/authentication, previews, and explicit sync.

### Technical validation finding

- The exact package name `flutter_onnx_runner` returns 404 from pub.dev. The app uses `flutter_onnxruntime` 1.10.0, which loads the bundled Indra ONNX sessions on CPU. This first implementation uses greedy CTC decoding and script routing; it does not bundle Indra's n-gram language models, math/table models, or layout/reading-order model. Reading order is a simple top-to-bottom/left-to-right sort.
- Indra OCR's modified OpenRAIL-M license is bundled at `assets/ocr/LICENSE`; review its use restrictions/attribution obligations before publishing the app. The DejaVu Sans font used for PDF text embedding is bundled with its license.
- `flutter_doc_scanner` builds with the current Android toolchain. Scanner capture and legacy-file migration passed on device; a fresh direct-to-Documents scan still needs testing.

## Agreed requirements

- Focus on Android and the latest Paperless-ngx release.
- Show local documents offline; when connected, also show the remote document list.
- Prefetch remote document metadata and previews during sync. Do not fetch a remote PDF until the user opens it. Offer an explicit option to download all previews.
- Scan documents, retain the original page images, and allow all local document/page edits: page order, crop/rotation, title, and Paperless metadata.
- Run OCR locally with the bundled Indra ONNX model using `flutter_onnxruntime`; no network is used for inference.
- Generate PDFs from scanned pages and OCR results using the Dart `pdf` package, with an invisible searchable text layer when the bundled font supports those characters.
- Use user-accessible `Documents/Senpapera` as the primary location for original scans and page edits (not a separate backup folder). Require folder selection/persistent access during first-run setup; if revoked, require setup again before continuing. Keep only the database and transient processing state private to the app.
- Support ordinary authentication and a Bitwarden-friendly browser-assisted sign-in.
- Local edits to a document that exists remotely take precedence and are sent on the next explicit sync.

## UX and behavior

### Local documents

- The home view defaults to local documents and works without a server configured; its metadata index is local while page files live directly under `Documents/Senpapera`.
- A document can be scanned, OCRed, and edited while offline.
- Keep source images immutable in external storage. Page edits are stored as derived images and persistent crop bounds so originals remain recoverable and crops can be reopened at the same rectangle.
- Store generated PDFs and OCR text alongside the document's local data. Rebuild the PDF when page edits or OCR content change.
- Track local/remote association, pending uploads/updates, last sync result, and errors so pending work is visible and retryable.

### Scanning, OCR, and PDF creation

- Integrate `flutter_doc_scanner` for Android capture and page-boundary detection.
- Copy scanner outputs into the app's managed document directory immediately; do not rely on temporary scanner paths.
- Run Indra OCR on-device, page by page, and retain OCR text and page association locally. OCR must not call a cloud service.
- Generate PDFs with page images and a searchable text layer when supported by the selected PDF library. Preserve page order and image edits.
- Confirm the model's ONNX availability, input/output format, license, and Android runtime compatibility before committing to the packaged asset layout. Include all required model/tokenizer files and license notices in the app. Do not silently substitute a cloud OCR service.

### External document storage

- Use Android's Storage Access Framework to grant persistent access to `Documents` and create `Documents/Senpapera`. This avoids broad all-files access and works with scoped storage.
- Store original page images, edited page derivatives, future OCR/PDF artifacts, and each document's manifest directly in this folder. SQLite keeps metadata and content URIs; the app does not maintain a second private image mirror.
- If access is revoked, block document operations at startup and ask the user to grant the folder again. Do not silently fall back to private-only image storage.
- Keep the SQLite index private to the app. Use per-document subfolders with stable page IDs so ordering/cropping changes don't rename original files.

### Paperless connection, browsing, and sync

- The app has no background or automatic Paperless traffic. The user configures a server, authenticates, then explicitly starts sync.
- Sync fetches remote document metadata and thumbnails/previews, with pagination and retry support. A setting/action can fetch all previews; default behavior is limited to previews needed for the list.
- Remote PDFs are fetched only on demand when opened. Cache an opened PDF locally only if useful, and expose its cached/downloaded state to the user.
- The document list distinguishes local-only, remote, synced, and pending-update items; users can filter local and remote items.
- Sync uploads new local documents and updates documents already linked to Paperless. Local edits are authoritative: a pending local edit overwrites the corresponding remote document on the next sync. Preserve the last successful sync state and make failures retryable.
- Never delete a remote document just because a local copy is removed. Remote deletion behavior is out of scope until there is an explicit, confirmed delete action and a recovery policy.
- Handle offline requests without losing edits. Queue operations locally and process them only during a user-initiated sync.

### Authentication and security

- Provide a conventional server URL, username, and password form that obtains the Paperless API credential through the supported Paperless-ngx API flow. Keep secrets in Android secure storage; never write credentials or tokens into public document files or logs.
- Provide a browser-assisted mode that opens the configured Paperless server URL so Bitwarden can identify the site and autofill credentials. Prefer Android Custom Tabs/system browser if a secure, reliable way to complete API authentication is available; otherwise use a browser-backed in-app login/session approach that can safely authorize API calls.
- Treat browser authentication as a technical spike: verify the current Paperless-ngx login/session/API behavior and Bitwarden Autofill behavior on Android before selecting the handoff. Do not assume that logging in to an external browser automatically shares its cookies with the app, and do not weaken TLS or persist a browser password to work around that limitation. Keep the conventional API login as a fallback.
- Allow changing server and signing out. Signing out clears credentials/session state but does not remove local documents.

## Suggested architecture

Keep domain logic separated from screens so offline behavior and sync can be tested independently:

- `lib/models/` — document, page, OCR result, remote metadata, sync state.
- `lib/data/` — local database/repositories and document-file storage.
- `lib/services/scanner/` — scanner adapter and source-image import.
- `lib/services/ocr/` — model loading, preprocessing, inference, and OCR result normalization.
- `lib/services/pdf/` — searchable PDF generation and export.
- `lib/services/paperless/` — API client, authentication, remote metadata/previews, PDF-on-demand.
- `lib/services/sync/` — explicit sync orchestration, pending-operation queue, retry/conflict policy.
- `lib/screens/` and `lib/widgets/` — local/remote lists, document editor, scan/OCR progress, connection/auth, sync status.

Use a local database for document metadata, page order/crop/rotation state, OCR text, remote IDs, and pending operations. Keep image/PDF artifacts in the user-selected SAF folder and store their content URIs in the database. Keep API, scanner, OCR, PDF, and storage implementations behind interfaces for unit testing and future platform changes.

## Delivery phases

### 1. Technical validation

- [ ] Verify current Paperless-ngx authentication, document upload/update, metadata, thumbnail, and on-demand PDF endpoints against the latest release.
- [ ] Prototype Bitwarden-compatible browser sign-in on Android and choose the secure handoff described above.
- [x] Confirm the scanner plugin builds with the project's Android toolchain and exposes page-image results.
- [x] Scanner capture and private-stage import passed on device; the legacy original was migrated to external storage and verified through ADB.
- [x] Resolve the ONNX package-name mismatch by selecting `flutter_onnxruntime`; bundle the Indra model files and license.
- [x] Validate the `pdf` package can generate image pages with an extractable text layer (PDF unit test and pypdf extraction probe).
- [ ] Measure on-device OCR latency/memory and verify multilingual/searchable PDF output on representative scans.
- [x] Validate SAF folder selection, persistent permission, and direct external storage on Android 16.
- [ ] Verify a newly scanned document is stored directly under the granted external folder (not first copied to app-private storage).

### 2. Offline foundation

- [x] Replace the starter screen with a local document list and local document editor.
- [x] Add SQLite persistence for local metadata and local-only status.
- [x] Add mandatory SAF folder selection and direct external document storage with manifests.
- [x] Add scanner flow that stores original images directly in the external folder before recording their content URIs.
- [x] Add page reorder, non-destructive rotation, crop derivatives, reset-to-original, and persisted crop rectangle.
- [ ] Device-test crop rectangle persistence and direct storage after a new scan.
- [x] Add SAF scan-import/manifest and crop-bounds serialization tests; SQLite repository behavior and crop-editor interaction remain untested.

### 3. On-device processing

- [x] Package the selected Indra ONNX assets and model/font license notices.
- [x] Implement on-device OCR, progress reporting, and local OCR persistence.
- [x] Generate PDFs with scan images and hidden OCR text, stored in the external document folder.
- [ ] Add thorough OCR quality, supported-font, memory, and PDF text-extraction tests.

### 4. Paperless connection and remote browsing

- Implement server configuration, conventional API authentication, secure credential storage, and the Bitwarden-friendly browser-assisted flow.
- Implement remote list/metadata and thumbnail fetching, including an explicit download-all-previews action.
- Implement remote PDF fetch only when a user opens a document.

### 5. Explicit sync and hardening

- Add a user-triggered sync screen/status with pending local uploads/updates, progress, retry, and clear error messages.
- Upload new local documents and apply local edits to linked remote documents on the next sync.
- Test offline/online transitions, duplicate/retry behavior, interrupted uploads, authentication expiry, and local-wins updates.
- Test on real Android devices for scanning, external Documents access, crop editing, Bitwarden autofill, OCR performance, and large PDFs.

## Acceptance criteria

- The app can scan, OCR, and generate a PDF offline with no Paperless server configured.
- Original scan images in `Documents/Senpapera` remain available after page edits.
- Reopening the crop editor restores the last applied crop rectangle for that page.
- OCR text is stored per page and is searchable/extractable from the generated PDF for supported font characters.
- No Paperless request is made except after explicit connection/sync or an explicit remote-document open action.
- A sync fetches metadata and previews without fetching remote PDFs; opening a remote PDF is the action that fetches it.
- Users can choose to download all previews; the default is not to bulk-download them.
- A local edit to a linked document is retained offline and overrides the remote version on the next successful sync.
- The browser-assisted authentication path supports Bitwarden on Android, or the app clearly falls back to the conventional authentication flow without losing credentials or data.
- User-accessible files can be found under `Documents/Senpapera` after folder access is granted.

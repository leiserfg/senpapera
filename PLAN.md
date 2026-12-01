# Senpapera — implementation plan

## Product goal

Build an Android-first, offline-first Paperless-ngx companion. The app must remain useful without a configured server or network connection. Paperless operations are opt-in and happen only after the user connects a server and taps **Sync** (or explicitly opens a remote item).

## Implementation status (updated 2026-03-19)

### Done in the first implementation pass

- [x] Replaced the starter counter/screen with a local-only, offline-ready document list.
- [x] Added SQLite persistence for local document/page metadata and edit state.
- [x] Tried `flutter_doc_scanner`, then replaced its release-problematic path with the `Ideeri/doc_scan` Google scanner plugin (vendored and patched); CameraX remains a permission-aware fallback.
- [x] Added direct Android SAF storage: scanner page content URIs are copied straight into `Documents/Senpapera/<document-id>/originals/`; SQLite stores their content URIs.
- [x] Earlier builds added title, page-order, and rotation editing; those page-editing controls were later removed at the user's request.
- [x] Confirmed `flutter analyze`, `flutter test`, and Android debug APK build pass.
- [x] Installed and launched the debug APK on the attached Android 16 device; no startup exception was observed.
- [x] Physical scan smoke test passed on the attached Android device after fixing the app-private path check; the user confirmed capture and local storage now work.
- [x] Made `Documents/Senpapera` the primary store for page originals and edits (not a backup mirror); the app-private database stores document metadata and SAF content URIs.
- [x] Added a mandatory first-run SAF folder grant and migration of legacy app-private originals into the selected external folder.
- [x] Verified via ADB that legacy originals were migrated, private originals removed, and public manifests point to the external files.
- [x] Added legacy SQLite crop-bound migration. The crop and rotation editing controls were later removed at the user's request; document editing is now limited to title and tags.
- [x] Updated the installed Android build to read/write document bytes through SAF content URIs; migrated existing image files into the external folder and verified old private image copies are empty.
- [x] Bundled Indra OCR's detector, script router, and base/CJK/RTL/world recognizers from the pinned 1.2.0 model revision (about 26 MB), plus the OpenRAIL-M model license/notice.
- [x] Added CPU inference with `flutter_onnxruntime`, on-device line detection/script routing/CTC recognition, per-page OCR persistence, and OCR progress UI.
- [x] Added PDF generation with page images and an invisible selectable text layer; saves `document.pdf` directly in the external document folder.
- [x] Confirmed on the attached device that OCR produced page text and a PDF. Extracting the older PDF with pypdf returned 855 characters versus 1,051 in the OCR manifest; this exposed clipping from per-line PDF text boxes.
- [x] Replaced clipped per-line text boxes with an invisible full-page OCR text block and changed font sanitization to drop only unsupported glyphs, not entire lines.
- [x] Verified with pypdf that a long OCR string with punctuation is fully extractable from the PDF test fixture.
- [x] Rebuilt and reinstalled the fixed build on the attached Android device.
- [x] Added a one-time, version-keyed Indra license acknowledgement; it is not shown on every OCR run.
- [x] Added SAF storage-channel/manifest tests, crop-bounds JSON round-trip coverage, and SQLite CRUD/order/migration tests.
- [x] Fixed page reorder validation to reject duplicate page IDs; repository tests cover invalid order rejection and unchanged state.
- [x] Previously added crop-editor coverage; the crop editor, tests, and dependency were removed when the feature was deferred.
- [x] Automatically run local OCR and create a PDF after a scan; rebuild the PDF after title/tag changes, with retry UI on failure.
- [x] Added list-view PDF share actions and a confirmed delete flow that removes the SAF document folder and cascades SQLite metadata.
- [x] Kept the Google document-scanner UI as the primary capture flow using `doc_scan_flutter`; added a CameraX multi-page fallback with runtime permission handling.

### Not done yet

- [ ] Device-test a new scan written directly into Documents, SAF image viewing, tag persistence, and manifest updates.
- [ ] Revisit page crop, rotation, and reordering only if requested; these editing controls are currently removed.
- [ ] Add storage regression tests for original-image preservation, tag updates, and manifest updates.
- [x] Pulled two PDFs and manifests from the attached device and checked them with Poppler: both open and contain searchable OCR text; normalized manifest-to-PDF text matched 100% and 99.5% in order (remaining differences were whitespace/formatting).
- [ ] Device-test a fresh scan after the Paperless sync changes; automated integration-test execution remains blocked because the Nix Flutter SDK package lacks its `integration_test/android` project.
- [ ] Add OCR preprocessing/recognition tests, ONNX resource/performance tests, and storage regression tests.
- [ ] Live-server hardening, Bitwarden browser-assisted sign-in, and full remote-to-local import.

### Technical validation finding

- The exact package name `flutter_onnx_runner` returns 404 from pub.dev. The app uses `flutter_onnxruntime` 1.10.0, which loads the bundled Indra ONNX sessions on CPU. This first implementation uses greedy CTC decoding and script routing; it does not bundle Indra's n-gram language models, math/table models, or layout/reading-order model. Reading order is a simple top-to-bottom/left-to-right sort.
- Indra OCR's modified OpenRAIL-M license is bundled at `assets/ocr/LICENSE`; review its use restrictions/attribution obligations before publishing the app. The DejaVu Sans font used for PDF text embedding is bundled with its license.
- Primary scanning uses the vendored `doc_scan_flutter` plugin based on Google ML Kit Document Scanner; its Android request codes are constrained to 16 bits and scanned pages return content URIs for SAF import. CameraX fallback requests CAMERA permission at runtime and handles denials.

## Agreed requirements

- Focus on Android and the latest Paperless-ngx release.
- Show local documents offline; when connected, also show the remote document list.
- Fetch remote metadata page-by-page and thumbnails lazily as rows are built. Do not fetch a remote PDF until the user opens it.
- Capture one or more pages with the Android camera, retain original page images, and run OCR locally. Local metadata editing is limited to title and tags; crop, rotation, and reordering controls are deferred.
- Run OCR locally with the bundled Indra ONNX model using `flutter_onnxruntime`; no network is used for inference.
- Generate PDFs from scanned pages and OCR results using the Dart `pdf` package, with an invisible searchable text layer when the bundled font supports those characters.
- Use user-accessible `Documents/Senpapera` as the primary location for original scans and page edits (not a separate backup folder). Require folder selection/persistent access during first-run setup; if revoked, require setup again before continuing. Keep only the database and transient processing state private to the app.
- Support ordinary authentication and a Bitwarden-friendly browser-assisted sign-in.
- Local edits to a document that exists remotely take precedence and are sent on the next explicit sync.

## UX and behavior

### Local documents

- The home view defaults to local documents and works without a server configured; its metadata index is local while page files live directly under `Documents/Senpapera`.
- A document can be scanned and OCRed offline; local metadata editing is limited to title and tags.
- Keep source images immutable in external storage. Preserve legacy derived-page files and crop metadata for compatibility, but do not expose page editing controls for now.
- Store generated PDFs and OCR text alongside the document's local data. Rebuild the PDF after metadata changes or OCR updates.
- Track local/remote association, pending uploads/updates, last sync result, and errors so pending work is visible and retryable.

### Scanning, OCR, and PDF creation

- Prefer the Google scanner's page-detection UI; if its native activity fails, offer CameraX multi-page capture with runtime camera permission.
- Copy captured image bytes into the SAF-managed originals directory before recording SQLite metadata; do not retain temporary camera paths.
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
- Remote list refresh fetches paginated metadata; thumbnail requests are lazy for visible/list-cached rows. Remote PDFs are only fetched by explicit open.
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

Use a local database for document metadata including tags, legacy page edit state, OCR text, remote IDs, and pending operations. Keep image/PDF artifacts in the user-selected SAF folder and store their content URIs in the database. Keep API, scanner, OCR, PDF, and storage implementations behind interfaces for unit testing and future platform changes.

## Delivery phases

### 1. Technical validation

- [ ] Verify latest-release upload/task polling, metadata update, and update-version endpoints against a live Paperless server. Current client auth/list/thumb/download paths follow the published API docs.
- [ ] Prototype Bitwarden-compatible browser sign-in on Android and choose the secure handoff described above.
- [x] Validate the previous scanner plugin; replaced it with CameraX after release-mode lifecycle failures.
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
- [x] Add camera capture flow that stores original image bytes directly in the external folder before recording their content URIs.
- [x] Add SQLite persistence for document title and tags, plus legacy metadata migrations.
- [ ] Device-test direct storage after a new scan and tag persistence.
- [x] Add SAF scan-import/manifest and SQLite repository CRUD/order/migration tests.
- [ ] Defer crop, rotation, and page-order editing controls; current document editor only allows title and tag changes.

### 3. On-device processing

- [x] Package the selected Indra ONNX assets and model/font license notices.
- [x] Implement on-device OCR, progress reporting, and local OCR persistence.
- [x] Generate PDFs with scan images and hidden OCR text, stored in the external document folder.
- [ ] Add thorough OCR quality, supported-font, memory, and PDF text-extraction tests.

### 4. Paperless connection and remote browsing

- [x] Add HTTPS-only server configuration, `/api/token/` authentication, and secure token storage.
- [x] Add remote-list loading with pagination, search, lazy thumbnail fetching, and pull-to-refresh.
- [x] Remote rows open title/tag/content details and include explicit PDF-open and PDF-share actions.
- [x] Split Local and Paperless into home tabs; load remote metadata on tab entry and remove the bulk-preview checkbox and refresh button.
- [x] Fetch a remote PDF only after the user selects a document and confirms the download; cache it in Documents/Senpapera.
- [ ] Prototype the Bitwarden-compatible browser-assisted flow.
- [ ] Verify thumbnail/PDF opening and secure credential persistence on a real Android Paperless server.

### 5. Explicit sync and hardening

- [x] Split Local and Paperless views; show pending local documents and an explicit Push action in the Paperless view.
- [x] Refresh remote metadata/previews on pull-to-refresh; check each saved upload task once per refresh rather than polling continuously.
- [x] Persist server URL, API token, and reconnect username/password in Android secure storage; sign-out clears them.
- [x] Add Paperless diagnostics for request paths, status/duration, task polling, and sync stages without logging credentials, tokens, titles, or response bodies.
- [x] Upload generated local PDFs and apply local title/tag edits to linked Paperless documents only during explicit sync.
- [x] Persist upload task IDs for pull-to-refresh reconciliation; guard linked documents against syncing to a different configured server.
- [x] Reconcile a completed upload by its unique local-PDF filename if task status lags, and skip metadata PATCH when server title/tags already match.
- [ ] Test live Paperless behavior for interrupted uploads, duplicate/retry windows, auth expiry, tag permissions, and local-wins updates.
- [ ] Test on real Android devices for connection, previews, on-demand PDF opening, and sync behavior.

## Acceptance criteria

- The app can scan, OCR, and generate a PDF offline with no Paperless server configured.
- Original scan images in `Documents/Senpapera` remain available after title/tag changes.
- Local document editing is limited to title and tags; crop, rotation, and page reordering controls are not available.
- OCR text is stored per page and is searchable/extractable from the generated PDF for supported font characters.
- No Paperless request is made except after explicit connection/sync or an explicit remote-document open action.
- Entering/searching/refreshing the Paperless view fetches remote metadata page-by-page and thumbnails lazily; remote PDFs are fetched only after an explicit open action.
- A local edit to a linked document is retained offline and overrides the remote version on the next successful sync.
- The browser-assisted authentication path supports Bitwarden on Android, or the app clearly falls back to the conventional authentication flow without losing credentials or data.
- User-accessible files can be found under `Documents/Senpapera` after folder access is granted.

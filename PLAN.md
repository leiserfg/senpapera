# Senpapera — implementation plan

## Product goal

Build an Android-first, offline-first Paperless-ngx companion. The app must remain useful without a configured server or network connection. Paperless operations are opt-in and happen only after the user connects a server and taps **Sync** (or explicitly opens a remote item).

## Implementation status (updated 2026-03-19)

### Done in the first implementation pass

- [x] Replaced the starter counter/screen with a local-only, offline-ready document list.
- [x] Added SQLite persistence for local document/page metadata and edit state.
- [x] Integrated `flutter_doc_scanner` 0.0.21 for image-page capture.
- [x] Added an Android platform-channel importer that copies scanner content URIs into app-private `documents/<id>/originals/` files before recording them in SQLite.
- [x] Added local title editing, page reordering, and non-destructive 90-degree rotation metadata; source scan images are unchanged.
- [x] Confirmed `flutter analyze`, `flutter test`, and Android debug APK build pass.
- [x] Installed and launched the debug APK on the attached Android 16 device; no startup exception was observed.
- [ ] Physical scan/persistence smoke test is in progress. The first device attempt captured the scan but failed during storage; fixed the Android private-path check (`path_provider` uses `app_flutter` under the app data directory, not `filesDir`) and reinstalled the updated APK. Awaiting a retry.

### Not done yet

- [ ] Public `Documents/Senpapera` folder grant/export and exported manifest.
- [ ] Cropping and richer page editing.
- [ ] OCR, PDF generation, Paperless connection/authentication, previews, and explicit sync.
- [ ] Additional repository/storage tests beyond the starter-screen widget test.

### Technical validation finding

- The exact package name `flutter_onnx_runner` currently returns 404 from pub.dev. Pub.dev lists packages such as `onnxruntime` and `flutter_onnxruntime`; neither is selected or integrated yet. Validate which runner/model combination supports the Indra OCR model before packaging it.
- `flutter_doc_scanner` builds with the current Android toolchain. The attached-device scanner behavior still needs a hands-on test.

## Agreed requirements

- Focus on Android and the latest Paperless-ngx release.
- Show local documents offline; when connected, also show the remote document list.
- Prefetch remote document metadata and previews during sync. Do not fetch a remote PDF until the user opens it. Offer an explicit option to download all previews.
- Scan documents, retain the original page images, and allow all local document/page edits: page order, crop/rotation, title, and Paperless metadata.
- Run OCR locally with `flutter_onnx_runner` and the Indra OCR model from `datalab-to/indra-ocr`; bundle the model rather than requiring a runtime download.
- Generate PDFs from scanned pages and OCR results using the selected Flutter PDF library.
- Save document files in a user-accessible `Documents/Senpapera` folder so they can be backed up outside the app.
- Support ordinary authentication and a Bitwarden-friendly browser-assisted sign-in.
- Local edits to a document that exists remotely take precedence and are sent on the next explicit sync.

## UX and behavior

### Local documents

- The home view defaults to local documents and works without a server configured.
- A document can be scanned, OCRed, edited, and exported while offline.
- Keep source images immutable. Page edits are stored as edit metadata/derived images so the original scan remains recoverable and can be re-edited.
- Store generated PDFs and OCR text alongside the document's local data. Rebuild the PDF when page edits or OCR content change.
- Track local/remote association, pending uploads/updates, last sync result, and errors so pending work is visible and retryable.

### Scanning, OCR, and PDF creation

- Integrate `flutter_doc_scanner` for Android capture and page-boundary detection.
- Copy scanner outputs into the app's managed document directory immediately; do not rely on temporary scanner paths.
- Run Indra OCR on-device, page by page, and retain OCR text and page association locally. OCR must not call a cloud service.
- Generate PDFs with page images and a searchable text layer when supported by the selected PDF library. Preserve page order and image edits.
- Confirm the model's ONNX availability, input/output format, license, and Android runtime compatibility before committing to the packaged asset layout. Include all required model/tokenizer files and license notices in the app. Do not silently substitute a cloud OCR service.

### Public file storage and backup

- Use Android's Storage Access Framework to let the user grant access to `Documents/Senpapera` (or create/select it if absent). This avoids broad all-files access and works with Android scoped storage.
- Provide clear behavior when access is revoked: local editing continues in app-private storage, and the app asks the user to restore/select the public folder before exporting there.
- Keep original page images, editable document data, OCR output, and generated PDFs in a predictable per-document folder structure. Include a small manifest/metadata file so the exported files remain understandable outside the app.
- Do not use the public folder as the only working copy; maintain a database and app-managed copy so app operations remain reliable.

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

Use a local database for document metadata, page order/edit state, OCR text, remote IDs, and pending operations. Store image/PDF/model files in the filesystem and keep paths plus checksums in the database. Keep API, scanner, OCR, PDF, and storage implementations behind interfaces for unit testing and future platform changes.

## Delivery phases

### 1. Technical validation

- [ ] Verify current Paperless-ngx authentication, document upload/update, metadata, thumbnail, and on-demand PDF endpoints against the latest release.
- [ ] Prototype Bitwarden-compatible browser sign-in on Android and choose the secure handoff described above.
- [x] Confirm the scanner plugin builds with the project's Android toolchain and exposes page-image results.
- [ ] Retry scan on device after private-path validation fix, then verify copied original images survive app restart.
- [ ] Resolve the `flutter_onnx_runner` package-name mismatch; validate a supported Indra ONNX runner/model combination, including model size, memory use, language support, and licensing.
- [ ] Validate the selected PDF package supports the needed page/image layout and searchable text layer.
- [ ] Validate Storage Access Framework access to `Documents/Senpapera` on current Android versions.

### 2. Offline foundation

- [x] Replace the starter screen with a local document list and local document editor.
- [x] Add SQLite persistence, app-private document/original-image directories, and local-only status.
- [ ] Add public-folder selection/export and explicit local backup status.
- [x] Add scanner flow and copy originals into app-private storage before creating local document records.
- [ ] Add cropping; page reorder and non-destructive rotation are implemented.

### 3. On-device processing

- Package the Indra ONNX assets and license notices.
- Implement OCR, progress/error reporting, and local OCR persistence.
- Generate/rebuild PDFs from edited pages and OCR text.
- Add tests for source-image preservation and edit/PDF consistency.

### 4. Paperless connection and remote browsing

- Implement server configuration, conventional API authentication, secure credential storage, and the Bitwarden-friendly browser-assisted flow.
- Implement remote list/metadata and thumbnail fetching, including an explicit download-all-previews action.
- Implement remote PDF fetch only when a user opens a document.

### 5. Explicit sync and hardening

- Add a user-triggered sync screen/status with pending local uploads/updates, progress, retry, and clear error messages.
- Upload new local documents and apply local edits to linked remote documents on the next sync.
- Test offline/online transitions, duplicate/retry behavior, interrupted uploads, authentication expiry, and local-wins updates.
- Test on real Android devices for scanning, Bitwarden autofill, public Documents access, OCR performance, and large PDFs.

## Acceptance criteria

- The app can scan, edit, OCR, and create/export a PDF with airplane mode on and no Paperless server configured.
- Original scan images remain available after page edits and PDF regeneration.
- No Paperless request is made except after explicit connection/sync or an explicit remote-document open action.
- A sync fetches metadata and previews without fetching remote PDFs; opening a remote PDF is the action that fetches it.
- Users can choose to download all previews; the default is not to bulk-download them.
- A local edit to a linked document is retained offline and overrides the remote version on the next successful sync.
- The browser-assisted authentication path supports Bitwarden on Android, or the app clearly falls back to the conventional authentication flow without losing credentials or data.
- User-accessible files can be found under `Documents/Senpapera` after folder access is granted.

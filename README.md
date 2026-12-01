# Senpapera

An Android-first, offline-first Paperless-ngx client. The app requires a one-time Android folder grant and stores original scans and document files directly in `Documents/Senpapera`; only its metadata index remains app-private. Current features include Google-powered document scanning with a permission-aware CameraX fallback, local document listing and page previews, title/tag editing, automatic on-device Indra OCR and PDF generation after scans, PDF refresh after metadata changes, and list actions to share generated PDFs or delete a complete local document after confirmation. Page crop, rotation, and reordering controls have been removed; document editing is limited to title and tags. Paperless HTTPS connection with secure token/reconnect-credential storage, remote document browsing, preview fetching, and explicit on-demand remote PDF opening are implemented. The app has separate Local and Paperless views. The Paperless list loads on entry, searches and paginates remotely, and fetches thumbnails lazily. Tap a row for title, tags, and content; use its PDF/share buttons for explicit download/open or sharing. Pending local documents are called out with an explicit Push button; pulling down refreshes the remote list and checks upload tasks once. Paperless credentials are kept in Android secure storage; diagnostic logs exclude passwords and API tokens. Browser-assisted authentication, live-server hardening, and full bidirectional import remain outstanding in [`PLAN.md`](PLAN.md).

OCR uses `flutter_onnxruntime` with bundled Indra OCR model files; the license acknowledgement is shown once per model version. The model's modified OpenRAIL-M license and the PDF font license are included under `assets/`; review their terms before distributing the app.

## Development

```sh
devenv shell -- flutter pub get
devenv shell -- flutter run
devenv shell -- flutter test
devenv shell -- flutter build apk --debug
```

# Senpapera

An Android-first, offline-first Paperless-ngx client. The app requires a one-time Android folder grant and stores original scans and page edits directly in `Documents/Senpapera`; only its metadata index remains app-private. Current features include scanning, local document listing, title/order/rotation edits, non-destructive cropping with persistent crop rectangles, resetting pages to originals, on-device Indra OCR, and PDF generation with an OCR text layer. Paperless connection/authentication, previews, and explicit sync remain unimplemented; progress is tracked in [`PLAN.md`](PLAN.md).

OCR uses `flutter_onnxruntime` with bundled Indra OCR model files; the license acknowledgement is shown once per model version. The model's modified OpenRAIL-M license and the PDF font license are included under `assets/`; review their terms before distributing the app.

## Development

```sh
devenv shell -- flutter pub get
devenv shell -- flutter run
devenv shell -- flutter test
devenv shell -- flutter build apk --debug
```

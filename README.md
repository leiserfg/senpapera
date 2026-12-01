# Senpapera

An Android-first, offline-first Paperless-ngx companion. The app currently supports local scanned documents, retains original page images, and allows local title, order, and rotation edits. Paperless connection, OCR, PDF generation, and public-folder export are not implemented yet; progress is tracked in [`PLAN.md`](PLAN.md).

## Development

```sh
devenv shell -- flutter pub get
devenv shell -- flutter run
devenv shell -- flutter test
devenv shell -- flutter build apk --debug
```

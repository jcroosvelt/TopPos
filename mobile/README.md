# TopPos — application Flutter (Web + Android)

SDK : Flutter **3.50.3** (Dart 3.14). Identifiant Android provisoire : `app.toppos.pos`.

```bash
flutter pub get
dart format lib test && flutter analyze && flutter test

# Web
flutter run -d chrome --dart-define=API_BASE_URL=http://localhost:3000/api/v1
flutter build web --release --dart-define=API_BASE_URL=https://<api>/api/v1

# Android (émulateur : l'hôte local est 10.0.2.2)
flutter run --dart-define=API_BASE_URL=http://10.0.2.2:3000/api/v1
flutter build apk --debug --dart-define=API_BASE_URL=http://10.0.2.2:3000/api/v1
```

- `API_BASE_URL` est la **seule** configuration de build ; **HTTPS est obligatoire en release**.
- Aucun secret dans l'application : tout ce qui est compilé est lisible par l'utilisateur.
- Structure : `lib/app` (thème, routeur), `lib/core` (configuration), `lib/features/<feature>/{domain,data,presentation}`.

Voir [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md).

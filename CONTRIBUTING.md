# Contributing to Kunnash Blood

Thank you for your interest in contributing to **Kunnash Blood**!

## Development Workflow

1. Fork the repository and create a feature branch from `main`:
   ```bash
   git checkout -b feat/your-feature-name
   ```
2. Make focused, minimal changes following the existing project structure:
   - Flutter app: `android_app/lib/`
   - Native Blood core: `blood_core/`
   - Blood sync server: `blood_server/`
3. Keep all monetary math in minor integer units (`i64` piasters/halalas) and preserve parity between `blood_core/lib.blood` and the Dart fallback in `android_app/lib/core/blood_engine.dart`.

## Verification Before Opening a Pull Request

Run the Flutter checks:

```bash
cd android_app
flutter pub get
flutter analyze --no-fatal-infos
flutter test
```

If you modified `blood_core/` or `blood_server/` (in WSL Ubuntu with Blood v0.0.26 installed):

```bash
cd blood_core && blood check && blood lint && blood test
cd ../blood_server && blood check && blood test
```

## Commit Style

Please follow [Conventional Commits](https://www.conventionalcommits.org/):
- `feat:` new features
- `fix:` bug fixes
- `docs:` documentation updates
- `refactor:` code refactoring without behavioral changes
- `test:` adding or updating tests
- `ci:` workflow and build updates

## Pull Requests

- Describe the change and why it is needed.
- Attach screenshots for any Arabic RTL UI changes.
- Ensure CI passes on your branch.

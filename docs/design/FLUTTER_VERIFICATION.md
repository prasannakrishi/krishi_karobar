# Flutter verification (run locally)

The Flutter SDK was **not available** in the environment that authored these
changes, so none of the Flutter code below has been compiled, analyzed or
tested by the author. Run these before accepting the branch.

## Stage 2a / 2b: design tokens and localization

```bash
# 1. Resolve dependencies. flutter_localizations is now a direct dependency;
#    it was already in pubspec.lock as a transitive SDK package, so no new
#    package or intl version change is expected. `generate: true` makes this
#    step also generate lib/l10n/app_localizations.dart (git-ignored).
flutter pub get

# If you want to generate localizations on their own:
flutter gen-l10n

# 2. Static analysis (must be clean for the files touched by this branch)
flutter analyze

# 3. Tests added by this branch
flutter test test/design/design_tokens_test.dart test/l10n/app_locales_test.dart

# 4. Full existing suite (regression check)
flutter test

# 5. Smoke run: Android behaviour must be unchanged (English UI)
flutter run -d <android-device-id>

# 6. Smoke run: web
flutter run -d chrome
```

### Expected result

- `pubspec.lock` may be rewritten by `flutter pub get`; the only intended
  change is `flutter_localizations` moving from `transitive` to `direct main`.
  If `pub get` reports an `intl` conflict, **stop and report it** rather than
  changing `intl`.
- The app looks and behaves as before: the locale defaults to English and does
  not follow the device language.
- If `AppLocalizations` cannot be found, run `flutter gen-l10n` (check that
  `l10n.yaml` is at the repo root).

### Checks that do not need Flutter (already run by the author)

```bash
node design/generate.mjs --check
node --test design/tokens.test.mjs tool/l10n.test.mjs
```

## Known gap found during inspection

`UAppTheme` sets `fontFamily: 'Poppins'`, but `pubspec.yaml` has no `fonts:`
section, so Poppins is not bundled with the Flutter app. The website bundles
it (self-hosted). Bundling Poppins in Flutter (including its Devanagari
glyphs for Nepali) is a separate, visible change and is **not** done here;
decide before the portals are built.

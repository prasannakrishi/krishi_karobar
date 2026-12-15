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

## Fonts (resolved in Stage 4-5)

Poppins and Noto Sans Devanagari are now bundled and declared in
`pubspec.yaml`. Visible effect on Android: text now renders in real Poppins
(previously the theme named Poppins but it was not bundled, so the system
font was used). Check a few screens on a device, in English and (after
switching language) Nepali.

## Stage 4-5: web portals

```bash
flutter pub get
flutter gen-l10n
flutter analyze
flutter test test/portal test/l10n test/design

# Android regression: entry point and behaviour must be unchanged
flutter run -d <android-device-id>            # lib/main.dart
flutter build apk --debug

# User Portal (existing Firebase dev project, same as mobile)
flutter run -d chrome -t lib/main_user_portal.dart
flutter build web -t lib/main_user_portal.dart

# Admin Portal (Firebase Auth emulator; see docs/architecture/PORTAL_ARCHITECTURE.md)
flutter run -d chrome -t lib/main_admin_portal.dart
flutter build web -t lib/main_admin_portal.dart
```

What to look at on web: resize the window across 1100 px and 600 px (sidebar,
icon rail, drawer); sign in to the User Portal and open each section; open
the Admin Portal with a user that has no `platform` claim (access denied) and
with one provisioned in the emulator (dashboard + role-filtered sidebar).

# Як перевіряти й релізити

## Перевірка

- Після зміни `project.yml`: `xcodegen generate`.
- `xcodebuild -scheme DualPane -destination 'platform=macOS' build`, потім те саме з `test`.
- `swiftformat . && swiftlint --strict`
- `scripts/check-localizations.sh`

## Реліз

- Push у `main`; CI ганяє перевірки, а hook після merge сам збирає й встановлює застосунок локально.
- Публічна версія — лише на окреме прохання: версія в `project.yml`, `docs/releases/v<версія>.md`, тег `v<версія>`.

## Після релізу

- Перевірити, що CI зелений.
- Позначити зроблене в `docs/ROADMAP.md`.

# Фічі: що зробити

<!--
Кожна фіча — окремий заголовок "## ". Під ним що завгодно: опис, приклади, посилання, файли з materials/.
Запуск із workspace: /backlog <проєкт>. Спершу буде план на твоє ОК.
Після релізу зроблені розділи звідси зникають; історія лишається в git і в REPORT.md.
Файл комітиться: без паролів, ключів і особистих даних.
-->

## Виправити збірку на Xcode 27.3: FTPServer.swift не компілюється

Застосунок не збирається, тому в ньому не можна перевірити жодну зміну в запущеному вигляді. Помилка є на чистому `main`
(перевірено 2026-12-22, Xcode 27.3, SDK 27.3), `Packages/UI` при цьому збирається і його тести проходять.

Відтворення: `cd Packages/Providers && swift build`, або `xcodebuild -scheme DualPane -destination 'platform=macOS' build`.

```
Packages/Providers/Sources/Providers/FTP/FTPServer.swift:59:58: error: value of type 'Int' has no member 'rawValue'
    easy.set(CURLOPT_USE_SSL, Int(CURLUSESSL_ALL.rawValue))
```

Схоже, нові заголовки libcurl в SDK імпортують `CURLUSESSL_ALL` як `Int`, а не як значення enum. Сусідній рядок 53
(`CURLFTPMETHOD_NOCWD.rawValue`) компілюється, тож відрізняється саме цей випадок. Гіпотеза не перевірена: ймовірно, досить
прибрати `.rawValue` у цьому місці. Перевірити, чи інші виклики з `.rawValue` для констант libcurl (`FTPFailure.swift`,
рядки 15-34) не зламаються на старіших SDK, бо CI збирає на іншому Xcode.

Готово, коли: застосунок збирається на Xcode 27.3 і на тому, що в CI; тести `Packages/Providers` і FTP-інтеграційні
(`Tests/Integration/servers.sh`) проходять.

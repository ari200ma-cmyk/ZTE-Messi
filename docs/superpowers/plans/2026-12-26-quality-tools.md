# ZTE Messi quality-tools development plan

> خطة تاريخية (2026-12-26): لم يُنفذ بند CI الخاص بـSwiftLint/Actionlint؛ البوابات الحالية موثقة في README.


Goal: isolate quality checks and read-only MC801A diagnostics from the released v0.4.0.
- No change to router commands, security constraints, stored passwords, or released package.
- Add network path and task timing diagnostics without logging URLs, tokens, password, or payloads.
- Test path/timing presentation, diagnostic safety, disconnected UI flow, band toggles and existing simulated transport behaviors.
- Add CI SwiftLint and Actionlint plus an iPhone simulator XCTest smoke run, use internal unsigned build verification. Do not publish from the quality branch.
- Verify on GitHub macOS runner; a live physical MC801A check is still separate.

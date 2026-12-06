# Аудит репозиторію й архітектури Home Pi Infra

[English](../en/README.md)

Докази з HEAD `1ac4bde` та наявних змін робочого дерева, перевірено 2026-12-06. Виконання на Raspberry Pi 5 з Ubuntu Noble має статус UNVERIFIED. Посилання вказують на перевірене робоче дерево й історію, що можуть відрізнятися від чистого checkout. Аудит створює лише документацію.

- [Резюме](executive-summary.md)
- [Поточна архітектура й дев’ять схем](current-architecture.md)
- [Інвентар репозиторію](repository-inventory.md)
- [Стан реалізації](implementation-status.md)
- [Системний план](system-blueprint.md)
- [Інвентар файлової системи](filesystem-inventory.md)
- [Системний інвентар](system-inventory.md)
- [Керування конфігурацією](configuration-audit.md)
- [Інженерний аудит Ansible](ansible-audit.md)
- [Сховище й цілісність даних](storage-audit.md)
- [Контейнери й життєвий цикл](container-audit.md)
- [Безпека](security-audit.md)
- [Ланцюг постачання й походження](supply-chain-audit.md)
- [Досвід розробника й оператора](developer-experience-audit.md)
- [Валідація](validation-report.md)
- [Прогалини тестування](testing-gap-analysis.md)
- [Придатність для Edge і незалежний робочий простір](edge-platform-assessment.md)
- [Порівняння технологій](technology-comparison.md)
- [Оцінка міграції](migration-assessment.md)
- [Реєстр висновків](findings-register.md)
- [Рекомендована дорожня карта](recommended-roadmap.md)

Спільні редаговані [схеми Mermaid](../assets/diagrams/) і [інвентарі YAML](../inventory/). Кожен інвентар має schema_version, inventory, scope та records. Висновки за кодом і припущення про виконання позначено у відповідних розділах.

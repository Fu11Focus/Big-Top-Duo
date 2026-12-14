# Документація

| Документ | Що там |
|---|---|
| [vision.md](vision.md) | Задум гри, стовпи дизайну, для кого вона |
| [roadmap.md](roadmap.md) | Етапи розробки та їхній статус |
| [architecture.md](architecture.md) | Як влаштований код і чому |
| [ideas.md](ideas.md) | Банк ідей: усе, що спало на думку, навіть сире |
| [devlog.md](devlog.md) | Журнал розробки по сесіях |
| [design/story.md](design/story.md) | Сюжет: Цирк уночі |
| [design/abilities.md](design/abilities.md) | Вміння, реквізит, зони, головоломки послідовності |
| [design/controls.md](design/controls.md) | Керування та відчуття руху |
| [design/reach.md](design/reach.md) | Таблиця досяжності: висоти, уступи, прірви кожної дії й комбо, обхідні шляхи |
| [design/hard-rooms.md](design/hard-rooms.md) | Складні ручні кімнати 12–13, плейтести 10–11, рецепт складної кімнати |
| [design/level-generation.md](design/level-generation.md) | Генерація рівнів |
| [design/online-p6.md](design/online-p6.md) | Онлайн P6: lockstep, команди сесії, годинники, HUD |
| [design/online-p7.md](design/online-p7.md) | Онлайн P7: rollback, кроки, ризики |
| [design/playtest-build.md](design/playtest-build.md) | Етап «Збірка для зовнішнього плейтесту»: кроки, критерії, поза етапом |
| [design/concepts.md](design/concepts.md) | Архів концепцій, з яких обирали |
| [art/art-direction.md](art/art-direction.md) | Художній напрямок: теплий нічний цирк, палітра, читабельність |
| [Дизайн-система](https://claude.ai/artifact/ChAxoBypeLkoPXE2ShfwBH) | Claude Design: палітра, шрифти, компоненти інтерфейсу (HUD, меню, підказки кнопок, зони) |
| [art/icons-brief.md](art/icons-brief.md) | ТЗ на іконки дій і реквізиту для AI-генерації |
| [art/ai-pipeline.md](art/ai-pipeline.md) | Як генерувати й обробляти AI-арт, серії генерацій |
| [decisions/](decisions/) | Архітектурні та дизайнерські рішення (ADR) |

## Як вести

- **Ідея** → `ideas.md`. Коли її беруть у роботу, вона переїжджає в `design/` або `roadmap.md`.
- **Рішення з альтернативами** (рушій, підхід, механіка, від якої відмовились) → новий ADR у `decisions/` за шаблоном `0000-template.md`. Номери йдуть по порядку, прийняті ADR не редагуються: якщо рішення змінилося, пишемо новий ADR, а старий позначаємо «Замінено ADR-XXXX».
- **Механіка** → документ у `design/`, який описує, як вона відчувається для гравця, правила й числа.
- **Сесія роботи** → запис у `devlog.md`.

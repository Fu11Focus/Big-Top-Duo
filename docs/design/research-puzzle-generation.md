# Як генерують головоломки: огляд (2026-11-30)

Огляд зроблено після плейтесту генератора P5. Згенеровані кімнати вийшли однотипними: це ланцюжки атомів без переплетення. Дослідження робив агент; більшість наукових PDF він знає з анотацій і вторинних викладів, повністю прочитано лише Snellman і Boris the Brave.

## Підходи

| Підхід | Суть | Плюси для нас | Мінуси для нас |
|---|---|---|---|
| Граф місії → простір (Dormans) [1][2] | Граматика будує абстрактний граф завдань, друга граматика розкладає його в простір | Переплетення живе на рівні графа, окремо від геометрії | Правила пишуться вручну, розкладка складна |
| Кооперативні puzzle-platformer рівні (van Arkel et al. 2015) [3] | Патерни взаємодії двох гравців як правила Ludoscope | Найближча до нас робота | — |
| Циклічна генерація (Unexplored) [4][5] | Хребет — цикл; 24 типи циклів вкладаються один в один | Дає повернення назад і «бери тут — застосовуй там» | ~5000 правил; розрахована на навігацію |
| Кімнати-шаблони (Spelunky) [6] | Шлях по сітці + ручні шаблони з варіаціями | Ручна якість | Це наш нинішній коридор атомів: сам переплетення не дає |
| Зворотна генерація (Sokoban; Linjat) [7][8] | Від розв'язку назад; генератор і розв'язувач чергуються, потім hill-climbing | Складність закладено в саму будову | Потрібні оборотні дії; полиця й кидок необоротні |
| ASP / constraint solving (Smith; Quantifying over Play) [9][10][11] | Рівень = набір обмежень, наприклад «кожен розв'язок використовує X» | Точний контроль | Фізику руху закодувати важко; повільно |
| Wave Function Collapse | Локальні правила сусідства | Текстура простору | Не знає глобальних залежностей; хіба що як декор |
| Search-based PCG (Togelius; Ropossum) [12][13] | Еволюція чи локальний пошук із фітнесом від симуляції | Наш розв'язувач = функція оцінки | Не кращий за метрику |
| Графи залежностей (Ron Gilbert; Boris the Brave) [14][15][16] | Вузли — стани, ребра — «щоб B, потрібне A»; гарний граф широкий у середині | Найпряміша модель того, чого ми хочемо | Інструмент дизайну, не генератор |
| Ручний дизайн із машинною допомогою (The Witness; Snakebird) [17][18][19] | Людина дизайнить, машина варіює чи перевіряє | Якість | Менше процедурності |

## Уроки щодо однотипності

1. **Лінійність закладено в архітектуру.** Атоми, поставлені підряд, дають граф-ланцюжок. Метрика відбору не створить переплетення, якого генератор не вміє породжувати.
2. **Переплетення — це структурні патерни графа, і їх треба генерувати явно:**
   - один ресурс у двох замках, зокрема ящик, який треба повернути;
   - замок, що вимагає двох ключів від різних героїв;
   - цикл «бери тут — застосовуй там»;
   - «клапан», тобто незворотна дія.
3. **Цікавість ≠ складність.** Добре дерево розв'язку глибоке (довгий ланцюг залежних кроків) і вузьке (мало корисних ходів на кожному кроці). Оцінювати треба найдешевший шлях, а не найкоротший. Ентропійні метрики корелюють з оцінками гравців [21].
4. **Уява — з неочевидних ролей.** Дії одного героя мають розблоковувати іншого посеред задачі, а не по черзі.
5. **Ручні цеглинки мають бути вузлами графа, а не відрізками коридору.**

## Рекомендація для Duo

- **А. Граф залежностей замість черги атомів.**
  - Будувати граф подій кімнати від цілі назад за 10–20 патернами переплетення.
  - Атоми — способи втілити вузол чи ребро в просторі.
  - Розкладка — у 2D-кімнату, а не в лінію.
  - Розв'язувач перевіряє розв'язність, обходи й те, що розв'язок справді проходить через задумані патерни.
- **Б. Надбудова над А.** Hill-climbing мутує граф і розкладку з фітнесом по графу розв'язку:
  - глибина;
  - вузькість;
  - об'єкти, що беруть участь у ≥2 підцілях;
  - перемикання «хто діє».
- **Ручні кімнати** — джерело патернів і еталон метрики.

## Джерела

1. Dormans, Adventures in Level Design (PCG 2010): https://pcgworkshop.com/archive/dormans2010adventures.pdf
2. Dormans, Level Design as Model Transformation (2011): https://www.pcgworkshop.com/archive/dormans2011design.pdf
3. van Arkel, Karavolos, Bouwer, Procedural Generation of Collaborative Puzzle-Platform Game Levels (GAME-ON 2015): https://publinova.nl/product/procedural-generation-of-collaborative-puzzle-platform-game-levels
4. Boris the Brave, Dungeon Generation in Unexplored: https://www.boristhebrave.com/2021/04/10/dungeon-generation-in-unexplored/
5. Unexplored's secret: cyclic dungeon generation: https://gamedeveloper.com/design/unexplored-s-secret-cyclic-dungeon-generation-
6. Kazemi, Spelunky Generator Lessons: https://tinysubversions.com/spelunkyGen2/
7. Taylor & Parberry, Procedural Generation of Sokoban Levels (2011): https://ianparberry.com/techreports/LARC-2011-01.pdf
8. Snellman, Writing a procedural puzzle generator: https://snellman.net/blog/archive/2019-05-14-procedural-puzzle-generator
9. Smith & Mateas, Answer Set Programming for PCG: https://course.khoury.northeastern.edu/cs5150f14/readings/smith_asp4pcg.pdf
10. Smith et al., Refraction level design automation: https://homes.cs.washington.edu/~zoran/answer-set-level-design.pdf
11. Smith, Butler, Popović, Quantifying over Play (2013): https://grail.cs.washington.edu/wp-content/uploads/2015/08/smith2013qop.pdf
12. Togelius et al., Search-based PCG (2011): https://course.ccs.neu.edu/cs5150f13/readings/togelius_sbpcg.pdf
13. Shaker, Shaker, Togelius, Ropossum (AIIDE 2013): https://ojs.aaai.org/index.php/AIIDE/article/view/12611
14. Gilbert, Puzzle Dependency Charts: https://grumpygamer.com/puzzle_dependency_charts
15. Puzzle Dependency Graph Primer: https://gamedeveloper.com/design/puzzle-dependency-graph-primer
16. Boris the Brave, Lock and Key Dungeons: https://www.boristhebrave.com/2021/02/27/lock-and-key-dungeons
17. Jonathan Blow про ручний дизайн The Witness (Edge, 2016): https://www.pressreader.com/australia/edge/20160210/282170765186464
18. Sturtevant et al., Incremental variations of Snakebird levels (2020): https://webdocs.cs.ualberta.ca/~nathanst/papers/sturtevant2020incremental.pdf
19. Anhinga — mixed-initiative для Snakebird: https://webdocs.cs.ualberta.ca/~nathanst/papers/sturtevant2020anhinga.pdf
20. Mark Brown, Boss Keys (виклад): https://kotaku.com/a-look-at-how-zelda-dungeons-are-designed-1787085981
21. Shen & Sturtevant, Generalized Entropy for Puzzle Difficulty (AIIDE 2024): https://ojs.aaai.org/index.php/AIIDE/article/view/31872

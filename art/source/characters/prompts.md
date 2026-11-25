# Герої, серія 2

Інструмент: ChatGPT (генерація зображень). Серія 2 за `docs/art/ai-pipeline.md`.

## Як генерувати

- У кожен запит прикріплюй еталони `docs/art/references/style-frames/frame1-teeterboard.png` і `frame2-throw.png`.
- Генеруй у тому ж чаті, що й style frames.
- Якщо інструмент дає прозорий фон, обирай його. Інакше рівний сірий #808080 (скрипт прибере).
- Результат: `art/source/characters/heavy/` і `art/source/characters/light/`, назви `model-sheet.png`, `parts.png`.

## Статус

- Важкий, модельний аркуш (`heavy/model-sheet.png`): ✅. Персонаж збігається зі style frames. «Прозорий» фон — намальована шахівниця, для референсу не важливо. Пози стрибка й гирі майже анфас, для референсу ок.
- Важкий, аркуш частин v1 (`heavy/parts-v1.png`): ❌ на перегенерацію (промпт 3, v2). Проблеми: (1) вшите помаранчеве сяйво й темний градієнт навколо частин, не вирізати чисто; (2) немає гомілок, чоботи цілі від коліна, стопа не згинатиметься; (3) таз разом із верхом стегон плюс окремі стегна, задвоєння. Лишаємо: тулуб у три чверті з профільною головою (як у style frames), темніші дальні частини.
- Важкий, аркуш частин v2 (`heavy/parts.png`): ✅ прийнято користувачем. Рівний сірий фон без сяйва, сітка 4×4 (нарізка `--grid 4x4`), таз без стегон, окремі стопи, округлі з'єднання. Недоліки, які вирішуємо при збиранні скелета, без перегенерації: (1) гомілки намальовані як цілі чоботи зі стопою: зрізаємо по лінії щиколотки, шов перекриває верх окремої стопи; (2) голова ≈на третину завелика відносно тулуба (порівняно з model-sheet): масштабуємо при збиранні; (3) напульсник і на передпліччі, і на кисті: перекриваються. Промпт: «HEAVY, parts v2, фінальний» (розділ 3).
- Легкий: не генерувався. Стать і займенник не визначено (у промптах нейтрально «this acrobat»), відкрите питання до користувача (`docs/ideas.md`). Частини можна генерувати одразу за промптом 4 (5×4, з референсами style frames + `heavy/parts.png`), модельний аркуш — необов'язково, якщо дозволить ліміт.

## 1. HEAVY, model sheet

```
Use the attached images as the style and character reference. Draw the
HEAVY acrobat from these images as a clean character model sheet.

Character (keep exactly as in the reference): broad, sturdy strongman
with a round belly, black hair tied in a top bun, red-orange acrobat
costume with cream accents, dark belt with a round gold buckle, dark
boots. Same hand-painted style, soft painterly texture.

Layout, landscape 1536x1024, all figures the same scale, all facing
right, standing on one invisible baseline:
1. Neutral standing pose, full body, strict side view (the main
   reference).
2. Running pose, side view.
3. Jumping up, arms raised, side view.
4. Landing crouch, knees bent, side view.
5. Holding something heavy above the head with both arms, side view.
6. Belly bump: leaning back, round belly thrust forward, side view.

Flat even lighting, no cast shadows, no glow, no background scenery:
plain transparent background (or flat neutral grey #808080 if
transparency is not available). Clear silhouette that reads when
small. No text, no labels, no numbers.
```

## 2. LIGHT, model sheet

```
Use the attached images as the style and character reference. Draw the
LIGHT acrobat from these images as a clean character model sheet.

Character (keep exactly as in the reference): slim, agile aerialist,
white-silver short hair, teal-cyan fitted acrobat costume, a long teal
scarf. Same hand-painted style, soft painterly texture.

Layout, landscape 1536x1024, all figures the same scale, all facing
right, standing on one invisible baseline:
1. Neutral standing pose, full body, strict side view (the main
   reference).
2. Running pose, side view, scarf trailing behind.
3. Jumping up, arms spread, side view, scarf flowing.
4. Horizontal air dash, body stretched forward, scarf streaming behind.
5. Cracking a whip forward with one arm, side view.
6. Standing balanced with arms spread, as if on someone's shoulders.

Flat even lighting, no cast shadows, no glow, no background scenery:
plain transparent background (or flat neutral grey #808080 if
transparency is not available). Clear silhouette that reads when
small. No text, no labels, no numbers.
```

## 3. HEAVY, parts v2, фінальний (спрацював)

Прикріпити: (1) `heavy/model-sheet.png`, (2) попередній аркуш частин (`heavy/parts-v1.png`). Порядок клітинок (ряд за ряд): ряд 1 — голова, тулуб, таз, кисть відкрита; ряд 2 — плече ближнє, передпліччя ближнє, плече дальнє, передпліччя дальнє; ряд 3 — стегно ближнє, гомілка ближня (чобіт), стегно дальнє, гомілка дальня (чобіт); ряд 4 — стопа ближня, стопа дальня, кулак ближній, кулак дальній.

```
Attached: (1) the HEAVY acrobat model sheet, (2) a previous parts sheet
of the same character. Keep the exact character design from (1) and
the drawing style of the parts from (2).

Draw a NEW cut-out parts sheet for 2D skeletal animation (paper-puppet
rig), with these strict rules:

BACKGROUND AND LIGHT
- Perfectly flat, uniform background, solid grey #808080 everywhere,
  edge to edge.
- Matte flat stickers: NO glow, NO halo, NO rim light, NO outer light,
  NO vignette, NO gradient, NO shadow under or around any part.
- Flat even lighting on the parts themselves; keep the thin dark
  outline.

LAYOUT
- A tidy grid of 4 columns x 4 rows, one part per cell, each part
  centered in its cell with wide empty grey space around it. No part
  touches another or the image edge.
- All parts at exactly the same scale as the neutral standing pose on
  the model sheet. Side view, character facing right.

PARTS (16 cells, row by row)
Row 1: head in profile with the hair bun | torso in three-quarter view
       with the round belly and the belt with gold buckle | hips: ONLY
       the pelvis and the top of the trousers, short, no thighs |
       hand open
Row 2: upper arm near | forearm near (with wristband) | upper arm far |
       forearm far
Row 3: thigh near | shin near (knee to ankle, trousers tucked into the
       top of the boot) | thigh far | shin far
Row 4: foot near (boot from the ankle down) | foot far | hand fist near
       | hand fist far

JOINTS
- Every limb part has round, extended ends at its joints (shoulder,
  elbow, wrist, hip, knee, ankle), so neighbouring parts overlap when
  assembled and can rotate without gaps.
- Far-side parts are a little darker than near-side parts.

No text, no labels, no numbers, no guide lines, no extra objects.
Landscape 1536x1024.
```

### Старі версії (історія, не використовувати)

Версія v2 до фінального шаблону:

```
Keep the exact same HEAVY acrobat design from the model sheet. Draw him
as a cut-out animation parts sheet for 2D skeletal animation (like a
paper puppet).

Solid flat background, plain grey #808080. NO glow, NO halo, NO
vignette, NO gradient or light around the parts. Flat even lighting,
no shadows. Each part drawn separately with generous empty space
between parts, all parts at the same scale as the neutral pose:
- head in profile facing right, with the hair bun
- torso in three-quarter view with the round belly and belt (one piece)
- hips: only the pelvis and the top of the trousers, short, WITHOUT
  the thighs
- upper arm (near) and (far), forearm (near) and (far)
- hand open, hand closed fist
- thigh (near) and (far)
- shin (near) and (far): from knee to ankle, trousers tucked into the
  top of the boot
- foot (near) and (far): the boot from the ankle down, so the ankle
  can bend
Every limb part has rounded, slightly overlapping ends at the joints
(shoulder, elbow, wrist, hip, knee, ankle) so the parts can rotate
without gaps. The "far" side parts are slightly darker than the "near"
side parts. Landscape 1536x1024. No text, no labels, no numbers, no
guide lines.
```

Якщо аркуш частин уже згенеровано в чаті й треба лише виправити:

```
Keep the exact same HEAVY acrobat design and the same parts style.
Redraw the cut-out parts sheet with these fixes:
- Solid flat background, plain grey #808080. NO glow, NO halo, NO
  vignette, NO gradient or light around the parts.
- Hips piece: only the pelvis and the top of the trousers, short,
  WITHOUT the thighs.
- Add separate shins (near and far): from knee to ankle, trousers
  tucked into the top of the boot.
- Add separate feet (near and far): the boot from the ankle down, so
  the ankle can bend.
- Keep the torso as it is now (three-quarter view with the round
  belly and belt) and the head in profile facing right.
- Every limb part has rounded, slightly overlapping ends at the joints.
- All parts at the same scale as the neutral pose, generous empty
  space between parts, no text, no labels.
```

Легкий, частини, 4×5 за модельним аркушем (замінено версією 5×4, узгодженою з важким):

Прикріпити: (1) `light/model-sheet.png` (коли буде), (2) `heavy/parts.png` як зразок стилю частин. Порядок клітинок (ряд за ряд): ряд 1 — голова, тулуб, таз, кисть відкрита; ряд 2 — плече ближнє, передпліччя ближнє, плече дальнє, передпліччя дальнє; ряд 3 — стегно ближнє, гомілка ближня, стегно дальнє, гомілка дальня; ряд 4 — стопа ближня, стопа дальня, кулак ближній, кулак дальній; ряд 5 — 4 сегменти шарфа.

```
Attached: (1) the LIGHT acrobat model sheet, (2) a parts sheet of
another character, only as a reference for the drawing style of the
parts. Keep the exact character design from (1) and the drawing style
of the parts from (2).

Draw a NEW cut-out parts sheet of this acrobat for 2D skeletal
animation (paper-puppet rig), with these strict rules:

BACKGROUND AND LIGHT
- Perfectly flat, uniform background, solid grey #808080 everywhere,
  edge to edge.
- Matte flat stickers: NO glow, NO halo, NO rim light, NO outer light,
  NO vignette, NO gradient, NO shadow under or around any part.
- Flat even lighting on the parts themselves; keep the thin dark
  outline.

LAYOUT
- A tidy grid of 4 columns x 5 rows, one part per cell, each part
  centered in its cell with wide empty grey space around it. No part
  touches another or the image edge.
- All parts at exactly the same scale as the neutral standing pose on
  the model sheet. Side view, character facing right.

PARTS (20 cells, row by row)
Row 1: head in profile with short white-silver hair | torso in
       three-quarter view (same convention as the heavy acrobat) |
       hips: ONLY the pelvis, short, no thighs | hand open
Row 2: upper arm near | forearm near | upper arm far | forearm far
Row 3: thigh near | shin near (knee to ankle only, WITHOUT the foot) |
       thigh far | shin far (knee to ankle only, WITHOUT the foot)
Row 4: foot near (from the ankle down) | foot far | hand fist near |
       hand fist far
Row 5: the long teal scarf split into 4 segments from the neck knot to
       the tip, one segment per cell, each segment slightly
       overlapping the next one at its ends

JOINTS
- Every limb part has round, extended ends at its joints (shoulder,
  elbow, wrist, hip, knee, ankle), so neighbouring parts overlap when
  assembled and can rotate without gaps.
- Shins are knee-to-ankle only, without the foot: the foot is a
  separate part.
- Far-side parts are a little darker than near-side parts.

No text, no labels, no numbers, no guide lines, no extra objects.
Landscape 1536x1024.
```

Примітка: якщо 5 рядів не влазять або частини вийшли дрібними, варіант 1024x1280 портрет (замінити останній рядок на `Portrait 1024x1280.`); сітка тоді так само 4×5, нарізка `--grid 4x5`.


## 4. LIGHT, cut-out parts (5×4, узгоджено з важким)

Прикріпити: (1) `art/source/characters/light/model-sheet.png` (зовнішність легкого, прийнятий аркуш), (2) `docs/art/references/style-frames/frame2-throw.png` (як легкий виглядає в грі), (3) `art/source/characters/heavy/parts.png` (стиль, масштаб і розкладка). Рішення користувача: поли туніки прибрати (коротка туніка, рух передає шарф); стать — як намалювалось (андрогінно), у промпті нейтрально. Результат: `art/source/characters/light/parts.png`, нарізка `--grid 5x4`. Порядок клітинок (ряд за ряд): ряд 1 — голова, тулуб, таз, кисть відкрита, шарф 1 (вузол на шиї); ряд 2 — плече ближнє, передпліччя ближнє, плече дальнє, передпліччя дальнє, шарф 2; ряд 3 — стегно ближнє, гомілка ближня (без стопи), стегно дальнє, гомілка дальня (без стопи), шарф 3; ряд 4 — стопа ближня, стопа дальня, кулак ближній, кулак дальній, шарф 4 (кінчик).

```
Attached: (1) is the model sheet of the LIGHT acrobat, (2) is a game
frame showing the same LIGHT acrobat. (3) is the finished cut-out parts
sheet of the HEAVY acrobat from the same game.

Draw the cut-out parts sheet of the LIGHT acrobat for 2D skeletal
animation (paper-puppet rig). Keep the character design exactly as in
(1), and match (3) exactly in drawing style, outline weight, level of
detail, background and layout rules, so both sheets look like one set.

CHARACTER (keep as in the model sheet, with one change)
- Slim, agile aerialist, about three quarters of the heavy acrobat's
  height, narrow shoulders, no belly.
- Short white-silver hair with a swept tuft.
- Teal-cyan fitted top with darker teal accents, gold belt, dark teal
  leggings, gold-trimmed wristbands, soft teal slippers.
- CHANGE: the tunic is SHORT and ends just below the belt. NO long
  tails, NO flaps, NO skirt panels hanging from the waist.
- A long teal scarf (the only flowing cloth).

SCALE
- Draw the parts at the same pixel scale as the heavy parts in (3), so
  the light acrobat comes out visibly smaller and slimmer when both
  rigs stand side by side.

BACKGROUND AND LIGHT
- Perfectly flat, uniform background, solid grey #808080 everywhere,
  edge to edge.
- Matte flat stickers: NO glow, NO halo, NO rim light, NO outer light,
  NO vignette, NO gradient, NO shadow under or around any part.
- Flat even lighting on the parts; the same thin dark outline as (3).

LAYOUT
- A tidy grid of 5 columns x 4 rows, one part per cell, each part
  centered in its cell with wide empty grey space around it. No part
  touches another or the image edge. Side view, facing right.

PARTS (20 cells, row by row)
Row 1: head in profile with the hair | torso in three-quarter view (same
       convention as the heavy torso in (3)) | hips: ONLY the pelvis,
       short, no thighs | hand open | scarf segment 1 (knot at the neck)
Row 2: upper arm near | forearm near | upper arm far | forearm far |
       scarf segment 2
Row 3: thigh near | shin near (knee to ankle ONLY, WITHOUT the foot) |
       thigh far | shin far (knee to ankle ONLY, WITHOUT the foot) |
       scarf segment 3
Row 4: foot near (slipper from the ankle down) | foot far | hand fist
       near | hand fist far | scarf segment 4 (the tip)

JOINTS
- Every limb part has round, extended ends at its joints (shoulder,
  elbow, wrist, hip, knee, ankle), so neighbouring parts overlap when
  assembled and can rotate without gaps.
- Scarf segments have rounded ends that overlap the next segment, so
  the scarf can bend in a chain.
- Far-side parts are a little darker than near-side parts.

No text, no labels, no numbers, no guide lines, no extra objects.
Landscape 1536x1024.
```

Точкові виправлення до цього промпту:

- Легкий завеликий: `Keep everything, but scale all light acrobat parts down so the character is about three quarters of the heavy acrobat's height, matching the scale of sheet (3).`
- Гомілки зі стопою: `Redraw only the two shins: knee to ankle only, cut at the ankle, no foot.`
- Сяйво/градієнт: `Remove every glow and gradient, flat grey #808080 background everywhere. Change nothing else.`



## Спайк: цикл бігу (покадрово)

Файл результату: `heavy/run-test.png` (2026-11-25, ChatGPT). Референси: `heavy/model-sheet.png` і `docs/art/references/style-frames/frame1-teeterboard.png`.

```
Attached: (1) the model sheet of the HEAVY acrobat (the second pose is
his running pose), (2) a game frame showing the art style.

Draw a RUN CYCLE animation sprite sheet of this exact character for a
2D side-scrolling game: 8 frames of one seamless looping run.

CONSISTENCY (most important)
- The SAME character in every frame: identical face, hair bun,
  red-orange costume with cream accents, belt with gold buckle, dark
  boots, identical body proportions and size.
- Same scale in every frame. Strict side view, facing right.
- Run in place: the body stays at the same horizontal position in its
  cell; only the limbs and the body bob move. Feet touch one shared
  invisible ground line at the same height in every cell.
- Same hand-painted style and outline weight as the references.

LAYOUT
- A grid of 4 columns x 2 rows, one frame per cell, read left to right,
  top row then bottom row. Each cell the same size, the character
  centered horizontally in it, generous empty space around.

THE 8 FRAMES (classic run cycle, heavy and grounded, arms swing
opposite to legs)
1. Contact: right foot strikes the ground in front, left leg behind.
2. Down: body at its lowest, right knee bent taking the weight.
3. Passing: left leg swings forward past the right leg.
4. Up: body at its highest, pushing off the right foot, both feet
   almost off the ground.
5. Contact: left foot strikes the ground in front, right leg behind.
6. Down: body lowest, left knee bent.
7. Passing: right leg swings forward past the left leg.
8. Up: body highest, pushing off the left foot.
The round belly bounces slightly with each step.

BACKGROUND AND LIGHT
- Perfectly flat, uniform background, solid grey #808080 everywhere.
- Flat even lighting. NO glow, NO halo, NO shadows on the ground, NO
  motion blur, NO speed lines, NO dust.

No text, no labels, no numbers, no frame borders.
Landscape 1536x1024.
```

Точкове виправлення (не допомогло, результат той самий):

```
Keep the same character, style, layout and size. Fix the motion:
- Frames 5-8 must mirror frames 1-4 with the OTHER leg: in frames 1-4
  the RIGHT leg leads, in frames 5-8 the LEFT leg leads.
- Arms swing opposite to the legs: when the right leg is forward, the
  left arm is forward and the right arm is back, and vice versa.
  Clearly different arm positions in every frame.
- Keep the feet on the same ground line and the body centered in each
  cell.
```

Результат: зовнішність однакова в усіх кадрах (обличчя, пучок, пряжка, костюм, пропорції), стиль і фон правильні. Логіка руху хибна: ноги не чергуються (кадри 5–8 повторюють 1–4), руки майже не рухаються, позиція гуляє між клітинками. Висновок: покадрова анімація через AI зараз нежиттєздатна, лишаємо скелет. Повторити з новішими моделями тим самим промптом.

## Поради-виправлення (у той самий чат)

- Персонаж «поплив»: `Match the character in the attached reference images more closely: same face shape, hair, costume colors and proportions.`
- Різний масштаб поз: `Redraw with all figures exactly the same scale and standing on the same baseline.`
- Частини злиплися: `Separate all parts with more empty space, none of them touching.`
- Тіні/сяйво: `Remove all shadows and glow, flat even lighting only, change nothing else.`

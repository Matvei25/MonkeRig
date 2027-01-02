# MonkeRig

![The monke on the spawn floor](docs/screenshot.png)

VR-песочница с гориллой-локомоушеном на **Godot 4.7**: хватаешься руками за всё, что
попадётся, и летаешь. Форк проекта
[tehrealaju-svg/MonkeRig-GodotGorillaLocomotion-Port](https://github.com/tehrealaju-svg/MonkeRig-GodotGorillaLocomotion-Port)
(Banana Quest / Ambrose). В тестовой карте есть рэгдолл-мо́нки, которого можно таскать и
шлёпать, нейро-горилла, которая ходит сама, и покраска меха.

## ⚠️ Про вайбкод

База — монки-модель, локомоушен и простой игрок — написана **людьми** (Ambrose / Banana Quest,
порт от Another Axiom), это MIT/CC BY 4.0.

А вот **всё, что добавлено сверху, — вайбкод**: писалось в паре с ИИ-агентом (Hermes / Юсикс),
собиралось на живую, без ручной вычитки. Работает, но качество — как повезёт:

- `statue.gd` — рэгдолл-мо́нки на RigidBody3D, захват и лещи (целиком вайбкод; известный баг —
  джиттер суставов, если трясти)
- `player/monke_player.gd` — добавленные куски: `_hand_strikes()`, `_balance_jump()`,
  `loose_body_at()` — как игрок interacts с рэгдоллом (вайбкод)
- `player/fur_tint.gdshader`, `assets/models/monke_skin_mask.png` — покраска меха с маской
  (морда и живот остаются натуральными) — вайбкод
- `player/nn_monke.gd`, `player/nn_net.gd`, `assets/nn/*.json` — нейро-горилла (MLP 17→16→16→4,
  веса эволюционированы в отдельном проекте gorilla-nn) — вайбкод
- `build.sh`, `export_presets.cfg` (пресет Quest, пакет `com.ysix.monkerig`),
  правки `project.godot` и `main.tscn` — вайбкод
- `player/loose_body.tres`, `statue.tscn` — тоже вайбкод
- `assets/models/monke_banana.glb` — исходная модель-бэкап, не вайбкод

Оригинальные файлы (руками Ambrose): `player/gorilla_locomotion.gd`, `player/monke_avatar.gd`,
`player/desktop_controls.gd` (1 строчка изменена), остальная часть `monke_player.gd`,
`main.tscn` (базовая карта), `assets/models/monke.glb` (до перекраски).

## Открыть проект

1. Поставить [Godot 4.7.x](https://godotengine.org/download) (стандартную, не .NET).
2. Скачать репо (Code → Download ZIP) или склонировать:

   ```
   git clone https://github.com/Matvei25/MonkeRig.git
   ```

3. Godot → **Import** → выбрать `project.godot` → **Import & Edit**.
4. **F5**.

## Играть

### В шлеме (PCVR)

1. Подключить Quest через Quest Link / Air Link или SteamVR.
2. Сделать нужный рантайм активным OpenXR-рантаймом.
3. F5 в Godot. Правая палочка — поворот, клик левой палочки — удлинить руки.

### Без шлема (отладка на ПК)

Если шлема нет, игра сама запустится окном (принудительно: `--xr-mode off`).

| Клавиша | Что делает |
|---|---|
| Клик | захватить мышь (Esc отпустить) |
| Мышь | смотреть |
| W / S | шагать руками вперёд / назад |
| Space | прыжок |
| E | взять / отпустить рэгдолла (держать) |
| L | длинные руки |
| R | респавн |

## Собрать APK для Quest

Разово:

1. **Export templates** в Godot: Editor → Manage Export Templates → Download and Install.
2. Android SDK + JDK 17 (Editor Settings → Export → Android: пути к SDK и Java).
   [Гайд Godot](https://docs.godotengine.org/en/stable/tutorials/export/exporting_for_android.html).
3. Project → Install Android Build Template.
4. AssetLib → **Godot OpenXR Vendors** (уже лежит в `addons/godotopenxrvendors/`, 5.1.0).
5. Developer Mode на шлеме + разрешить USB-отладку.

Сборка:

```
./build.sh
```

Скрипт зовёт Godot headless с пресетом **Quest** и кладёт `build/MonkeRig.apk` (пакет
`com.ysix.monkerig`). Ставить: `adb install build/MonkeRig.apk` или через SideQuest
(появится в Unknown Sources).

Нужен свой keystore — `build/release.keystore` (алиас `gorillavr`) уже настроен в пресете,
но в git не попадает. **Никогда не лей keystore и пароль в GitHub.**

## Что в репозитории

| Файл | Что это | Чей |
|---|---|---|
| `main.tscn` | тестовая карта: пол, ящики, стена, лёд, дерево, Statue, NNGorilla | база Ambrose + вайбкод |
| `player/monke_player.tscn` | весь игрок, кидается в любую сцену | Ambrose |
| `player/gorilla_locomotion.gd` | математика локомоушена | Ambrose (порт Another Axiom) |
| `player/monke_player.gd` | VR-риг, коллизии, поворот + работа с рэгдоллом | Ambrose + вайбкод |
| `player/monke_avatar.gd` | тело монки: руки, пальцы, голова | Ambrose + вайбкод (покраска) |
| `player/desktop_controls.gd` | управление с клавиатуры | Ambrose |
| `player/fur_tint.gdshader` | шейдер покраски меха по маске | вайбкод |
| `player/nn_monke.gd` + `nn_net.gd` | нейро-горилла: мозг + ходьба на руках | вайбкод |
| `assets/nn/walk_net.json`, `best_net.json` | веса MLP (17→16→16→4) | вайбкод (gorilla-nn) |
| `statue.gd` / `statue.tscn` | рэгдолл-мо́нки: 5 RigidBody3D, суставы, захват | вайбкод |
| `item.gd` / `items.gd` | предметы (бананы, кубики, мячики): их можно брать и таскать | вайбкод |
| `player/loose_body.tres` | физический материал рэгдолла | вайбкод |
| `assets/models/` | monke.glb, текстуры, маска, monke_banana.glb (бэкап) | Ambrose, маска — вайбкод |
| `build.sh` | сборка APK | вайбкод |
| `addons/godotopenxrvendors/` | OpenXR-вендоры (Meta, Khronos, Pico...) | Godot |

## Сделать свою карту

Трогать можно только `StaticBody3D` с `CollisionShape3D` на слое физики 1 (дефолт). Меш без
коллизии — просто картинка. Копируй любой ящик из `main.tscn`.

- **Лёд:** metadata `surface` = `ice` (String) на StaticBody3D.
- **Скользкие стены:** metadata `slip` (float, 1.0 = очень скользко).

## Тюнинг движения

`player/monke_player.tscn` → **MonkePlayer** → инспектор:

| Параметр | Дефолт | Что делает |
|---|---|---|
| Jump Multiplier | 1.2 | больше = сильнее бросает |
| Max Jump Speed | 6.5 | потолок скорости броска, м/с |
| Velocity Limit | 0.4 | толчки медленнее не бросают |
| Max Arm Length | 1.5 | докуда рука достаёт от головы, м |
| Arm Length | 1.0 | множитель вытягивания |
| Slide Factor | 0.03 | насколько скользят упёртые руки |
| Gravity | 9.81 | ниже = более плавуче |
| Body Friction | 0.6 | как быстро тормозишь на земле |
| Turn Mode | SNAP | SNAP / SMOOTH / NONE |

Цвет меха: **MonkeAvatar** → Fur Color. Рэгдолл: `player/loose_body.tres` (friction 0.2,
bounce 0.15, масса частей 1.3 / 0.3 / 0.25 кг).

### Голова, прикосновения, предметы

- Голова (`_head_yaw`, `_head_pitch`) крутится отдельно от торса (до ±80° вбок, ±50°
  вверх-вниз) и смотрит на цель: предмет в руке, ближайший предмет, бота или игрока.
- Прикосновения (`_touch_update`): бот чувствует контакты тел с предметами (`item`),
  другими ботами (`bot`) и игроком (`player`). Восприятие — отдельные входы сети.
- Предметы (`item.gd`, спавнятся из `items.gd`, группа `item`): бананы, кубики, мячики.
  Сеть видит ближайший предмет (3 входа), ладонь в `PICK_RADIUS` (0.32 м) хватает его
  (`_pickup_check`), держит `CARRY_TIME` (5 с) и отпускает (`_hold_update`).
  Игрок берёт их тем же грипом / E, что и рэгдолла.
- Сеть — 26 → 32 → 32 → 5 (было 20 → 32 → 32 → 5): старые веса `walk_net.json`
  догружаются в те же 20 входов, новые 6 стартуют с мелким шумом.

### Задания

У каждого бота своя цель (`task` в `nn_monke.gd`), и сеть получает награду за шаги к ней:

| Тип | Что нужно | Награда |
|---|---|---|
| `fetch` | дойти до предмета, взять его и донести до одной из `DROP_ZONES` | +0.06 дойти, +0.1 взять, +0.25 донести |
| `visit` | подойти к ближайшему боту | +0.15 |
| `visit_player` | подойти к игроку | +0.15 |
| `roam` | гулять (если цели нет) | — |

Плюс shaping каждый тик: приблизился к точке задания — маленькая награда, удалился —
маленькое наказание. Задание живёт `TASK_TIME` = 25 с, потом выбирается новое.
Над головой висит `Label3D` с текстом задания. Предмет в задании-`fetch` бот держит до
`CARRY_TIME` = 10 с.

### Режим заражения (состязание)

`bots.gd` → `infection = true` (по умолчанию): один бот назначается «водой» — его мех
перекрашивается в лаву (`assets/models/lavasmall.png`, шейдер `fur_tint.gdshader`).
Вода заражает живых касанием (торс к торсу, `INFECT_DIST` = 0.85 м), награда воде +0.2.
Последний незаражённый побеждает (+0.5 и метка «ПОБЕДИТЕЛЬ!»), через 5 с — новый раунд.
Сразу после старта `ROUND_IMMUNE` = 1.5 с заразиться нельзя. Сеть учится: вода получает
награду за приближение к живым, живые — за уход от воды. Вода в сенсорах видит живых,
живые — воду (`_sense_foe`).

После раунда — отбор (`_evolve`): победитель и самая злая вода (больше всех заразила)
становятся элитой и передают мозг остальным — скрещивание + мутация (0.15 / 0.3).
Следующее поколение играет лучше. Задания в этом режиме выключены
(`infection = false` — вернуть их).

### Инерция нейро-монков

Боты (`player/nn_monke.gd`) не дёргаются: у всего есть разгон/торможение.

| Константа | Значение | Что ограничивает |
|---|---|---|
| `HAND_KP` / `HAND_KD` / `HAND_ACCEL` | 100 / 20 / 26 | рука — критически затухающий PD-контроллер: едет к цели без перелёта и звона туда-сюда (макс. 7 м/с) |
| `OUT_SMOOTH` | 12 /с | выходы сети сглаживаются, цель руки не прыгает каждый кадр |
| `YAW_ACCEL` / `TURN_SPEED` | 12 рад/с² / 4.5 рад/с | поворот головы плавный |
| `BODY_ACCEL_LERP` | 10 /с | тяга тела догоняет желаемое ускорение (≤ 28 м/с²) |
| `PUSH_ACCEL` / `PUSH_FULL` / `ARM_LEN` | 26 м/с² / 0.35 м / 0.9 м | прыжок — реальный толчок: рука упирается в пол, сеть «давит» целью ниже пола, плечо толкает тело от опоры; выпрямилась до `ARM_LEN` — отрыв, дальше баллистика. Своих импульсов вверх у бота нет |
| `BOUNCE_TIME` | 0.08 с | отскок от пола — ускорение, а не скачок |
| `SPIN_ACCEL` | 40 рад/с² | вращение в воздухе раскручивается |
| `WALL_DAMP` | 14 /с | стена/ящик гасит скорость за несколько кадров |

Скорость сверх `SPEED * 1.6` гасится мягко. Внешние удары (`be_hit`) остаются импульсом.

## Credits

- Модель монки и локомоушен — **Banana Quest** by Ambrose.
- Модель гориллы и риг сделаны на основе [Gorilla_IK_Rig](https://github.com/NachoEngine/gorilla_ik_rig)
  от **NachoEngine** (Gorilla Tag Player Model + текстуры, блендер-риг для анимаций).
- Локомоушен — GDScript-порт [GorillaLocomotion](https://github.com/Another-Axiom/GorillaLocomotion)
  от **Another Axiom** (MIT, см. [LICENSE](LICENSE)). Проект не связан с Another Axiom и Gorilla Tag.
- Вайбкод-добавления — Матвей + Hermes (Юсикс).

## Лицензия

- **Код:** MIT, см. [LICENSE](LICENSE).
- **Модель и текстуры монки:** [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), см.
  [LICENSE-MODEL.md](assets/models/LICENSE-MODEL.md). Можно использовать и менять, даже в
  продаваемых играх, с атрибуцией **"Monke model by Ambrose, Banana Quest"** и пометкой об изменениях.

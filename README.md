# Gnome Man's Land

Turn-based garden warfare for [Project MMO](https://brickwall.dev/mmo/). Two to four players, two gnomes each, or one player against the computer.

Walk to the war table and press **E** to sit down, then **F** to start. Anyone who sits down during a battle watches it and can play the next one.

| Key | Action |
| --- | --- |
| J, L | Walk left, right (16 steps a turn) |
| I, K | Aim up, down |
| U | Hop the way you face (costs 4 steps) |
| 1, 2, 3 | Pick a weapon |
| F | Start the power meter, then F again to fire |
| X | Leave |

- **Beetroot Bomb** bursts on contact. **Turnip Timer** bounces and bursts after three seconds, harder. **Leaf Blower** fires at once and shoves anyone close in front of you.
- Wind pushes shots. Long falls hurt. The pond is deadly.
- The garden grows back: when there are too many craters, the oldest one closes.

Turn length, health, weapons, movement and the computer's skill are at the top of `scripts/server/garden.luau`. Gravity, wind strength and pond height are in `scripts/shared/rules.luau`.

Run the checks with `node --test tests/garden.test.mjs`. They use a mock of the engine, so playtest after changes too.

<p align="center"><img src="images/logo.png" alt="PixBreak" width="420"></p>

**PixBreak** is a calm incremental game on Roblox: launch balls, break a wall of up to a million pixels, find the pictures hidden behind it and grow stronger.

▶️ **[Play it on Roblox](https://www.roblox.com/games/130113914153305)**

![Gameplay: directional balls carving tunnels through the wall](images/gameplay.png)

> The full source stays private because the game is live. This repository explains how it works and shows a few selected parts.

## The game

- 20 maps that repeat forever and keep getting harder, each with hidden pixel art to discover
- Up to 400 balls at once, six powers (lightning, poison, explosion, frost, beam, quake) and a hexagon upgrade tree
- Rebirths, boss monsters, daily quests, a 50-day login streak, chests and animated skins
- Solo or co-op for up to 3 players, with 3 save slots per player
- PC and phone layouts, 16 badges

![Characters, chests and wall colors](images/art.png)

![Badges](images/badges.png)

## Interesting problems

| Problem | Solution | Code |
|---|---|---|
| Hundreds of balls on a huge map | Own circle-against-grid physics instead of Roblox physics. A ball only checks the cells around it, so the cost follows the number of balls and not the map size. Fixed 60 Hz steps, interpolated drawing. | [`BallPhysics.excerpt.luau`](code-samples/BallPhysics.excerpt.luau) |
| Saving a map of up to a million cells | The map is rebuilt from its seed. Only changed cells are saved, as run-length encoded varints, and only the rows that changed are encoded again. | [`BoardCodec.luau`](code-samples/BoardCodec.luau) |
| Keeping friends in sync | The host's client owns the map. Changed cells are sent in small packets with the same run-length idea. | [`CellDelta.luau`](code-samples/CellDelta.luau) |
| The last few pixels are hard to hit | A breadth-first search over 16x16 regions tells every ball where the nearest remaining pixel is. | [`Leftovers.luau`](code-samples/Leftovers.luau) |

The samples are for reading: they depend on other modules of the game and do not run alone.

## Structure

About 110 scripts and 29,000 lines of Luau, art data included:

- **Client:** simulation, board and ball rendering, effects, input, all windows
- **Shared:** configuration, map generation, economy and upgrade rules
- **Server:** saving with session locks and checks on every save, lobbies and teleports, purchases, rewards, leaderboards, codes, admin tools

## How it was made

Game idea, design decisions, balance direction and play testing are mine. I wrote the code together with an AI assistant (Claude), working inside Roblox Studio.

© 2026 Kutlu Çağrı Kıraç. All rights reserved: the code and art here are for viewing only.

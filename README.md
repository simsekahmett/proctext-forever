# ProcText Forever

Proc text for WoW Forever. When a weapon enchant, trinket or talent procs, its name floats up the screen like Blizzard's own combat text. Blizzard's combat text itself is left alone.

## What it shows

| Kind | Example | How it is found |
| --- | --- | --- |
| Proc | `Fiery Weapon!` (orange) | A spell the game casts for you without a key press (`UNIT_SPELLCAST_SUCCEEDED` with no `UNIT_SPELLCAST_SENT` before it) |
| Trinket | `Earthstrike!` (purple, large) | The "Use:" spell of an equipped item, or the buff of an "Equip:" effect such as Force of Will |
| Weapon enchant | `Fiery Weapon!` (orange) | A hit of the enchant's school (fire, shadow) on your target, right with your swing |
| Extra attack | `Hand of Justice!` (purple, large) | More hits at once than your weapon speed, casts and bleed ticks explain |
| Buff proc | `+Clearcasting` (yellow) | A short buff on you that no cast of yours explains |
| Debuff proc | `Icy Chill!` (blue) | Your debuff on the target that no cast of yours explains |

## What works on Forever

WoW Forever uses the same interface family as Midnight. Addons cannot register the combat log (`COMBAT_LOG_EVENT_UNFILTERED`), so every proc is worked out from events that are still open to addons.

- In combat the client refuses aura reads to addons. Buff procs are then shown only when Blizzard's combat text names them, and only for buffs known as procs: the always-show list, equipped items, and buffs shown as procs before.
- Extra attacks are found from swing timing, which only holds solo and without a pet. In a group someone else's hit can land together with yours.
- The text is the addon's own. Calling Blizzard's combat text from an addon taints it on Forever, and it then stops showing its own heal and damage numbers.

## Install

1. Copy the `ProcTextForever` folder into the Forever addon directory:

   `World of Warcraft\_forever_\Interface\AddOns\ProcTextForever`

2. `ProcTextForever.toc` must sit inside that folder. New files do not load with `/reload`: restart the game.

## Use

| Command | What it does |
| --- | --- |
| `/ptf` | Help |
| `/ptf test` | Preview the messages |
| `/ptf procs`, `trinkets`, `buffs`, `debuffs`, `enchants`, `icons` | Turn one kind on or off |
| `/ptf watch Name` / `unwatch Name` / `watched` | Always show a buff (Clearcasting and Force of Will are on the list) |
| `/ptf ignore Name` / `unignore Name` / `ignored` | Hide a proc by name |
| `/ptf maxduration 60` | Longest buff still counted as a proc |
| `/ptf output own` / `parrot` / `blizzard` | Where the text goes (`blizzard` breaks Blizzard's own numbers) |
| `/ptf status` | Equipped trinkets, enchants and extra attack items the addon knows |
| `/ptf debug` | Print why each event was or was not shown, and keep the last lines in the saved file |

## Development

`deploy.ps1` copies the addon into the game folder.

```bash
pip install lupa
python tests/run.py
python tests/run.py "<WoWCombatLog file>" "<player name>" <main hand speed> [<off hand speed>]
```

The first command runs the addon against a small fake client. The second feeds one player's real hits from a combat log through the extra attack detector and compares them with the log's own extra attacks.

Pushing a tag such as `v1.0.0` runs the tests, then `.github/workflows/release.yml` builds the zip with the BigWigs packager and uploads it to CurseForge and GitHub Releases. A `-beta1` or `-alpha1` tag publishes a beta or alpha. The upload needs the `CF_API_TOKEN` repository secret and the project ID in `## X-Curse-Project-ID` of the TOC files.

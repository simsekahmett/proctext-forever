# CurseForge page text

## Summary

Floating proc text for WoW Forever: weapon enchants, trinkets, extra attacks and buff procs, without touching Blizzard's combat text.

## Description

**ProcText Forever** shows your procs as floating combat text. When Fiery Weapon fires, a trinket kicks in or Hand of Justice gives you an extra swing, its name floats up the screen in the style of Blizzard's own combat text.

It is not a combat text replacement. Blizzard's combat text stays exactly as it is; ProcText only adds the proc lines it does not show.

### What it shows

- **Weapon enchants** – Fiery Weapon, Lifestealing, Unholy Weapon
- **Trinkets** – on-use trinkets and items when you use them, and "Equip:" procs such as Force of Will
- **Extra attacks** – Hand of Justice, Ironfoe, Thrash Blade, Flurry Axe
- **Procs** – any spell the game casts for you without a key press
- **Buff procs** – Clearcasting and other short buffs you did not cast yourself
- **Debuff procs** – your debuffs on the target that no cast of yours explains, such as Icy Chill

Each kind has its own colour, and trinkets and extra attacks are shown larger.

### Made for Forever

WoW Forever does not let addons read the combat log, and hides most combat values from them. ProcText works out every proc from the events the client still hands to addons, so there are a few limits:

- In combat the client refuses buff reads to addons. Buff procs are then shown only for buffs known as procs: the always-show list (Clearcasting and Force of Will by default), your equipped items, and buffs ProcText has shown as procs before.
- Extra attacks are found from your swing timing. This works solo and without a pet; in a group another player's hit can land together with yours, so they are not shown there.
- Weapon enchants in a group are counted only when the hit lands right with your swing.

ProcText draws its own text on purpose. On Forever, an addon that writes into Blizzard's combat text taints it, and Blizzard then stops showing its own heal and damage numbers.

### Commands

- `/ptf test` – preview the messages
- `/ptf procs`, `trinkets`, `buffs`, `debuffs`, `enchants`, `icons` – turn one kind on or off
- `/ptf watch <name>` – always show a buff
- `/ptf ignore <name>` – hide a proc
- `/ptf output own | parrot` – show the text yourself or in Parrot's notification area
- `/ptf status` – the trinkets, enchants and extra attack items ProcText found on you
- `/ptf debug` – explains why each event was or was not shown

### Feedback

Is a proc you use missing? Turn on `/ptf debug`, trigger the proc and open an issue on GitHub with the lines it prints.

Source: https://github.com/simsekahmett/proctext-forever

# Changelog

## 1.0.0

- First release for WoW Forever (interface 16001).
- Procs: a spell the game casts for you without a key press is shown by name.
- Trinkets and other on-use items are shown when used; "Equip:" buffs such as Force of Will are shown when they proc.
- Weapon damage enchants (Fiery Weapon, Lifestealing, Unholy Weapon) are shown from the school of the hit that lands with your swing.
- Extra attacks (Hand of Justice, Ironfoe, Thrash Blade, Flurry Axe) are shown from a hit that your weapon speed, casts and bleed ticks do not explain. Solo only, unless the game reports the extra attack itself.
- Short buff procs on you and debuff procs on your target, with an always-show list (Clearcasting, Force of Will) and an ignore list.
- Own floating text. Blizzard's combat text is left untouched: calling it from an addon breaks its own heal and damage numbers on Forever.
- `/ptf` command, `/ptf test` preview, `/ptf debug` with a log kept in the saved file.

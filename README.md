<img src="icon.png" alt="Mhmm Rogue Poison Reminder icon" width="128">

# Mhmm Rogue Poison Reminder

For Rogues who forget to reapply poisons.

It shows nothing until you have learned the Poisons ability (level 20), and nothing while your weapons are poisoned. When a weapon has no poison, its icon appears with a pulsing green glow: main hand and off hand are separate icons. The off-hand icon never appears if you don't have an off-hand weapon.

While the icons are unlocked, dimmed placeholders are always visible so you can position them.

## Tooltip and applying poisons

Hover an icon to see the tooltip of the weapon in that slot. To apply a poison without opening your character sheet, right-click the poison in your bags as usual, then left-click the icon of the weapon you want it on. While the game is waiting for you to pick a weapon, hovering an icon turns its glow yellow. Clicking an icon does nothing unless the game is waiting for you to pick a weapon, and applying this way only works out of combat.

## Poison pop-out

Hover a weapon icon without having picked a poison first and a pop-out opens with the poisons in your bags: Instant, Deadly, Crippling, Mind-numbing, Wound and Anesthetic, one button per rank. Each button shows the poison's icon and how many you have, and its tooltip when hovered. Click one to apply it to that weapon. Choose which way the pop-out opens (top, bottom, left or right) in the options panel. It does not open in combat, while the icons are unlocked, or if you have no poisons in your bags.

## Install

Copy the `MhmmRoguePoisonReminder` folder into your `Interface/AddOns` directory.

## Options

Open the options panel from Esc > Options > AddOns > Mhmm Rogue Poison Reminder, or with `/mhmmpoison options`. You can set the icon scale from 0% to 200% (100% is the default, and 0% makes the icons effectively invisible), lock or unlock their positions, and reset everything. Changing the scale keeps the icons centred where they are.

Untick **Show weapon rarity on the icon borders** if you'd rather the weapon icons have the same plain border as the poisons, without the rarity colour (green, blue, purple, orange).

### Linking the icons

Tick **Link the two icons together** to attach the off-hand icon to the main-hand icon. Then choose which side of the main hand the off hand sits on (top, left, bottom or right) and the gap between them (0-10). While linked, dragging either icon moves the pair. The off-hand icon keeps its spot next to the main hand even when the main-hand icon is hidden.

## Positioning

The icons start unlocked. Drag each one where you want it, then click **Lock position**.

| Command | Effect |
| --- | --- |
| `/mhmmpoison unlock` | Unlock the icons so they can be dragged |
| `/mhmmpoison lock` | Lock them in place |
| `/mhmmpoison options` | Open the options panel |
| `/mhmmpoison scale <0-200>` | Set icon scale in percent (100 = default) |
| `/mhmmpoison link [on\|off]` | Link or unlink the two icons (no argument toggles) |
| `/mhmmpoison side top\|left\|bottom\|right` | Side of the main hand the off hand attaches to |
| `/mhmmpoison gap <0-10>` | Gap between linked icons |
| `/mhmmpoison popout top\|bottom\|left\|right` | Direction the poison pop-out opens |
| `/mhmmpoison rarity [on\|off]` | Show or hide the weapon rarity colour on the borders (no argument toggles) |
| `/mhmmpoison reset` | Reset positions |
| `/mhmmpoison test` | Force both icons visible and glowing (until reload) |
| `/mhmmpoison status` | Print what the addon sees (for bug reports) |
| `/mhmmpoison all` | Toggle between Rogue-only and all classes (for testing) |


A WoW Forever Addon created by and for the Mhmm Guild, developed using AI. These Addons are simple, lightweight and QOL.

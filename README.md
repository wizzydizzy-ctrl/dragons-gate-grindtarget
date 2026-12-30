# GrindTarget

Practice weapons and Disarming in a Dragon’s Gate Target Room with Mudlet.

## Install or upgrade

Paste this line into your Dragon’s Gate Mudlet command bar.

```lua
lua installPackage("https://github.com/wizzydizzy-ctrl/dragons-gate-grindtarget/releases/latest/download/GrindTargetInstaller.mpackage")
```

The installer can replace an older local copy. Stop that older copy first. The installer saves a backup before replacing it.

## Requirements

- Mudlet 5.0 or newer with GMCP enabled.
- A Target Room with practice targets.
- A blowgun and darts, throwing dagger, regular short dagger, short club, and short spear in your carried inventory or equipped. You can hold a dart quiver in your off hand.
- Stop any other practice loop before starting.

## Commands

After the script name, use a unique prefix of at least three letters or a singular or plural form. For example, try `grindtarget dis off` or `grindtarget start thr`. Ambiguous prefixes list the available choices.

```text
grindtarget
grindtarget start
grindtarget start thrown
grindtarget start psi
grindtarget train
grindtarget stop
grindtarget status
grindtarget help
grindtarget disarm
grindtarget disarm on
grindtarget disarm off
grindtarget psi
grindtarget psi on
grindtarget psi off
grindtarget check
grindtarget update
grindtarget rollback
```

Type `grindtarget` to start or stop. Use `grindtarget status` to see the version and current progress. Status lists the skill, fatigue, available psi, and what the routine is waiting for. During a healer trip it also shows the current room and next command. To start with a specific skill, use `missile`, `thrown`, `sharp`, `blunt`, `pierce`, or `psi`. After that skill is ready, the rotation returns to the lowest-level unfinished skill.

Disarming is on by default. Use `grindtarget disarm` to toggle it, or add `on` or `off` to set it explicitly. The setting is saved per Mudlet profile.

Psi Dart between weapon attacks is on by default for Psycians and Psions. Use `grindtarget psi` to toggle it, or add `on` or `off` to set it explicitly. The setting is saved per Mudlet profile and applies during weapon practice. The dedicated Psionics stage remains available with `grindtarget start psi`.

`grindtarget train` works from any Training Grounds Target Room. It finishes the current practice action and walks to the Academy Training Center. It runs DGHUD's `trainall` on arrival once 35 seconds have elapsed since the last practice combat action it saw. The walk counts toward the wait. Enable `trainall` in the HUD first. If combat blocks training, it retries every five seconds. Once the batch finishes, it returns to the same Target Room, refreshes skills, and starts practice. If the game sends your character to the menu for a training wait, re-enter on that character when training is over to continue the return trip. `grindtarget stop` cancels the trip and any training commands still queued locally.

This script sets Defensive on characters with verified stance eligibility. The status box shows whether the current character is eligible.

## What it does

GrindTarget checks your gear, skill levels, and remaining uses. It picks the lowest-level unfinished weapon skill and switches when that skill is ready to train. Ties use missile, thrown, sharp, blunt, then piercing. It tries the next action from your current position. If the game rejects the range, it moves when the reply gives a direction, or checks `tac` to work out how to reposition.

- **Missile.** Nocks a dart, waits for the game’s confirmation, then fires.
- **Thrown.** Readies the throwing dagger, uses `kill target` to throw it, then retrieves it for the next shot.
- **Melee.** Readies the dagger, club, or spear. While Disarming needs uses and is enabled, it keeps trying to disarm the first target. Once the game confirms that target is unarmed, it attacks the same target. This includes a disarm by another player.
- **Dedicated Psionics.** Psycians and Psions can run `grindtarget start psi` to focus on Psi Dart until Psionics is ready to train. Psi Dart requires at least 2 fatigue and keeps 1 psi in reserve. A cast that costs 4 psi requires at least 5 psi available. While waiting for psi, GrindTarget checks `health` to catch recovery even if the reported psi value in GMCP stays the same.
- **Psi Dart between weapon attacks.** With `grindtarget psi on` and Psionics uses left, Psycians and Psions cast one Psi Dart after each weapon attack. GrindTarget waits for roundtime, retrieves a thrown dagger first, and continues weapon practice if the follow-up cast is unavailable.
- **Disarm sweep.** After the attack skills are ready, it sweeps the current room if Disarming still has uses left and the toggle is on. It retries failures, skips unarmed targets, and stops when Disarming is ready or the sweep ends.
- **Weapon recovery.** GrindTarget throws a confirmed broken weapon and equips a carried spare. If it cannot retrieve a throwing dagger, it also checks for a spare. When no usable weapon of that type remains in the Training Grounds, it walks to the Academy Supply Depot, checks the current stock, and buys two replacements one at a time. It returns to the original Target Room and resumes. If the shop is out of stock, it returns and skips that skill if no usable copy is available.
- **Fatigue recovery.** At 4 fatigue or less in any practice stage, GrindTarget walks from its Training Grounds Target Room to the Academy Healer's Shack. It sends `shop heal all` on arrival once 35 seconds have elapsed since the last practice combat action it saw. Travel counts toward the wait. If combat still blocks healing, it retries every two seconds. It retries a blocked route step up to three attempts and reports the room and command if it still fails. When the healer confirms full vitality, it returns to the exact Target Room and resumes practice.

If Dragons Gate HUD is installed, GrindTarget reuses complete skill reports from its automatic refresh and uses a recent tactical report from the same room when it needs to recover from a range error. A report already in flight gets time to finish. GrindTarget can still request its own report when it needs one, so the HUD is optional.

After two skill reports show progress on the current skill, GrindTarget checks less often even as targets fall. It checks sooner near completion or when progress stalls. Attacks always use the first target. The dedicated Disarm sweep advances through numbered targets and can recount the room if the game can't find one. GrindTarget stops if you leave the room outside a planned trip, change characters, disconnect, or finish the rotation. Use `grindtarget train` when you want to train the ready skills.

You can change equipment when GrindTarget is between actions, such as while waiting for psi to recover. It checks your inventory again before weapon practice. If a practice command is awaiting a reply or a thrown weapon is on the ground, stop practice before changing equipment.

## Update

Use `grindtarget check` to check for a release and `grindtarget update` to install it. The updater verifies the download before replacing the package. If you update during practice, it resumes the session when the character and room still match. Stop practice before running `grindtarget rollback` to restore the previous verified release.

With [Dragon’s Gate Core](https://github.com/wizzydizzy-ctrl/dragons-gate-core) installed, `dgcore status` includes this package and `dgcore update` updates it along with the other installed automations.

## Build

```sh
python3 build.py 0.1.6 --output dist
```

Attach both Mudlet packages and the manifest to the matching GitHub Release.
